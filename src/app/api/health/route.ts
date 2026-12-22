// Health check for the server's container healthcheck and deploy.sh. Says which commit is
// running; reads nothing and touches no service, so it stays up when Supabase is slow.
export const dynamic = "force-dynamic";

export function GET() {
  return Response.json({ ok: true, commit: process.env.APP_COMMIT_SHA || "" });
}
