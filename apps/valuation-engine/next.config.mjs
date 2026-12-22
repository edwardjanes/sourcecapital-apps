import { withSentryConfig } from '@sentry/nextjs';

/** @type {import('next').NextConfig} */
/** A self-contained server for the Docker image on the VPS (deploy/vps). */
const nextConfig = { output: 'standalone' };

export default withSentryConfig(nextConfig, {
  org: "source-capital",
  project: "javascript-nextjs",
  silent: !process.env.CI,
  widenClientFileUpload: true,
  tunnelRoute: "/monitoring",
  webpack: {
    automaticVercelMonitors: true,
    treeshake: {
      removeDebugLogging: true,
    },
  },
});
