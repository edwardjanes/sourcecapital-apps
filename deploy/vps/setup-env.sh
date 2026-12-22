#!/usr/bin/env bash
# Writes .env.runtime for the app in the folder this script lives in (/opt/deck or
# /opt/valuation), one value at a time, with hidden input for secrets.
# Secrets never go through chat, a commit or a command line.
#
#   ./setup-env.sh            ask for every value (existing ones can be kept with Enter)
#   ./setup-env.sh NAME       ask for one value only, keep the rest
#   ./setup-env.sh --check    print each name and its length, never a value
#
# Public NEXT_PUBLIC_* values are not here: they are built into the image
# (.github/workflows/deploy-vps.yml). "[SENSITIVE]", an empty secret, spaces and quotes
# are refused. The file is written mode 600 with umask 077, atomically.
set -euo pipefail
umask 077

DIR=$(cd "$(dirname "$0")" && pwd)
RUNTIME="$DIR/.env.runtime"

# NAME|kind|pattern|default
#   kind: secret (hidden), gen (hidden; Enter makes 32 random bytes as hex),
#   plain, optional (may be left empty), optional-secret (hidden, may be left empty)
case "$(basename "$DIR")" in
  deck) SPEC=$(cat <<'SPEC'
SUPABASE_SERVICE_ROLE_KEY|secret|^(eyJ[A-Za-z0-9._-]{100,}|sb_secret_[A-Za-z0-9_-]{20,})$|
ANTHROPIC_API_KEY|secret|^sk-ant-[A-Za-z0-9_-]{40,}$|
LOOPS_API_KEY|secret|^[A-Za-z0-9_-]{20,}$|
LOOPS_TRANSACTIONAL_ID|plain|^[A-Za-z0-9]{10,}$|
LOOPS_PAYMENT_TRANSACTIONAL_ID|plain|^[A-Za-z0-9]{10,}$|
WHOP_WEBHOOK_SECRET|secret|^[A-Za-z0-9_+/=-]{16,}$|
GHL_API_TOKEN|optional-secret|^[A-Za-z0-9_-]{20,}$|
ADMIN_INGEST_TOKEN|optional-secret|^[A-Za-z0-9_-]{32,}$|
LOOPS_WEBHOOK_SECRET|optional-secret|^[A-Za-z0-9_+/=-]{16,}$|
POSTHOG_PERSONAL_API_KEY|optional-secret|^phx_[A-Za-z0-9]{20,}$|
POSTHOG_PROJECT_ID|optional|^[0-9]{3,}$|
SPEC
) ;;
  valuation) SPEC=$(cat <<'SPEC'
SUPABASE_SERVICE_ROLE_KEY|secret|^(eyJ[A-Za-z0-9._-]{100,}|sb_secret_[A-Za-z0-9_-]{20,})$|
VALUATION_SERVICE_KEY|gen|^[A-Za-z0-9_-]{32,}$|
PDFSHIFT_API_KEY|secret|^[A-Za-z0-9_-]{20,}$|
SPEC
) ;;
  *) echo "Run this from /opt/deck or /opt/valuation." >&2; exit 2 ;;
esac

[ "$(id -u)" -eq 0 ] || { echo "Run as root: the file is root's, mode 600." >&2; exit 1; }
touch "$RUNTIME"
chmod 600 "$RUNTIME"

current() { grep -E "^$1=" "$RUNTIME" | tail -1 | cut -d= -f2- || true; }

check_all() {
  while IFS='|' read -r name kind _ _; do
    local v; v=$(current "$name")
    if [ -n "$v" ]; then printf '%-32s set, %d characters\n' "$name" "${#v}"
    elif [ "${kind#optional}" != "$kind" ]; then printf '%-32s not set (optional)\n' "$name"
    else printf '%-32s MISSING\n' "$name"; fi
  done <<< "$SPEC"
}

set_value() {
  local name="$1" value="$2" tmp
  tmp=$(mktemp "$RUNTIME.XXXXXX")
  grep -vE "^$name=" "$RUNTIME" > "$tmp" || true
  [ -n "$value" ] && printf '%s=%s\n' "$name" "$value" >> "$tmp"
  chmod 600 "$tmp"
  mv "$tmp" "$RUNTIME"
}

ask() {
  local name="$1" kind="$2" pattern="$3" default="$4" have value
  have=$(current "$name")
  while true; do
    if [ "$kind" = secret ] || [ "$kind" = gen ] || [ "$kind" = optional-secret ]; then
      local hint=""
      [ "$kind" = gen ] && hint=" (Enter to generate)"
      [ "$kind" = optional-secret ] && hint=" (optional)"
      [ -n "$have" ] && hint="$hint (Enter keeps the current one, ${#have} characters)"
      read -rs -p "$name$hint: " value; echo
      if [ -z "$value" ] && [ -n "$have" ]; then value="$have"
      elif [ -z "$value" ] && [ "$kind" = gen ]; then value=$(openssl rand -hex 32); echo "  generated"; fi
    else
      local shown="${have:-$default}"
      read -r -p "$name${shown:+ [$shown]}: " value
      [ -z "$value" ] && value="$shown"
    fi
    if [ -z "$value" ] && [ "${kind#optional}" != "$kind" ]; then set_value "$name" ""; echo "  $name left unset"; return; fi
    case "$value" in
      *SENSITIVE*) echo "  That is a placeholder, not the value. Fetch the real one." >&2; continue ;;
    esac
    if [ -z "$value" ]; then echo "  A value is needed." >&2; continue; fi
    if [[ "$value" =~ [\"\'] ]]; then echo "  No quotes, please." >&2; continue; fi
    if [[ "$value" =~ [[:space:]] ]]; then echo "  No spaces, please." >&2; continue; fi
    if ! [[ "$value" =~ $pattern ]]; then echo "  That does not look like $name (${#value} characters). Try again." >&2; continue; fi
    break
  done
  set_value "$name" "$value"
  echo "  $name set, ${#value} characters"
}

case "${1:-}" in
  --check) check_all; exit 0 ;;
  "") only="" ;;
  *) only="$1"; grep -qE "^$only\|" <<< "$SPEC" || { echo "Unknown name: $only" >&2; exit 2; } ;;
esac

while IFS='|' read -r name kind pattern default; do
  [ -n "$only" ] && [ "$name" != "$only" ] && continue
  ask "$name" "$kind" "$pattern" "$default" < /dev/tty
done <<< "$SPEC"

echo
check_all
