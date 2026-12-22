#!/usr/bin/env bash
# Deploys one image tag of an app on the VPS and rolls back if it is not healthy.
# The same script serves /opt/deck (the deck analysis app) and /opt/valuation (the
# valuation engine): it works on the compose project in the folder it lives in.
#
#   ./deploy.sh <tag>            deploy that tag (a full commit sha)
#   ./deploy.sh --rollback       go back to the tag before the current one
#
# It touches only its own compose project. n8n, Traefik and every other stack on the
# server are never named here.
set -euo pipefail

DIR=$(cd "$(dirname "$0")" && pwd)
cd "$DIR"
if [ ! -s "$DIR/.env.runtime" ]; then
  echo "No $DIR/.env.runtime yet: run $DIR/setup-env.sh first, then deploy again." >&2
  exit 1
fi
COMPOSE=(docker compose -f "$DIR/compose.yml" --env-file "$DIR/.env")
HEALTH_WAIT_SECONDS=${HEALTH_WAIT_SECONDS:-120}

current_tag() { [ -f "$DIR/.env" ] || return 0; sed -n 's/^APP_TAG=//p' "$DIR/.env" | tail -1; }

write_tags() {
  # .env holds image tags only, never a secret.
  local app="$1" previous="$2"
  umask 022
  printf 'APP_TAG=%s\nPREVIOUS_TAG=%s\n' "$app" "$previous" > "$DIR/.env.next"
  mv "$DIR/.env.next" "$DIR/.env"
}

wait_healthy() {
  local id status waited=0
  id=$("${COMPOSE[@]}" ps -q app)
  while [ "$waited" -lt "$HEALTH_WAIT_SECONDS" ]; do
    status=$(docker inspect --format '{{.State.Health.Status}}' "$id" 2>/dev/null || echo missing)
    if [ "$status" = healthy ]; then return 0; fi
    sleep 5
    waited=$((waited + 5))
  done
  echo "app is $status after ${HEALTH_WAIT_SECONDS}s" >&2
  return 1
}

serving_commit() {
  "${COMPOSE[@]}" exec -T app node -e \
    "fetch('http://127.0.0.1:3000/api/health').then(r=>r.json()).then(j=>console.log(j.commit||''))"
}

up() {
  "${COMPOSE[@]}" pull --quiet app
  "${COMPOSE[@]}" up -d
}

if [ "${1:-}" = "--rollback" ]; then
  previous=$(sed -n 's/^PREVIOUS_TAG=//p' "$DIR/.env" | tail -1)
  if [ -z "$previous" ]; then echo "No previous tag recorded" >&2; exit 1; fi
  echo "Rolling back $(current_tag) -> $previous"
  write_tags "$previous" ""
  up
  wait_healthy
  echo "Rolled back. Serving $(serving_commit)"
  exit 0
fi

tag="${1:?usage: deploy.sh <tag> | --rollback}"
if ! [[ "$tag" =~ ^[0-9a-f]{40}$ ]]; then echo "Tag must be a full commit sha" >&2; exit 2; fi

before=$(current_tag)
if [ "$before" = "$tag" ]; then echo "Already on $tag"; fi
write_tags "$tag" "$before"
up

if wait_healthy && [ "$(serving_commit)" = "$tag" ]; then
  echo "Deployed $tag (was ${before:-none})"
  exit 0
fi

echo "Deploy of $tag failed its health check" >&2
"${COMPOSE[@]}" logs --tail 80 app >&2 || true
if [ -n "$before" ]; then
  echo "Rolling back to $before" >&2
  write_tags "$before" ""
  up
  wait_healthy || echo "Rollback is not healthy either: look now" >&2
fi
exit 1
