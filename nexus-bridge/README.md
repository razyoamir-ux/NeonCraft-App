# NexusBridge (Paper 26.2)

NexusBridge is the server-side connector for Nexus Craft Controller.

## What this first build does

- Sends signed server heartbeats (online count, max players, Minecraft version, MOTD and online player UUID/name/world).
- Sends player join/quit events.
- Polls a trusted backend for signed management actions.
- Supports kick, ban, pardon, mute and unmute actions.
- Runs Bukkit/Paper operations on the server thread; network requests run asynchronously.
- Rejects command responses without a valid HMAC-SHA256 signature.

Target: Paper 26.2, Java 25. The Paper API is a compile-only dependency and Gson is shaded into the plugin JAR.

## Important: backend is a required companion

This plugin is not connected to the existing Supabase project yet. It expects a trusted HTTPS backend implementing these routes:

- `POST /functions/v1/nexus-control?action=heartbeat`
- `POST /functions/v1/nexus-control?action=events`
- `POST /functions/v1/nexus-control?action=poll`

All requests include `X-Nexus-Server` and `X-Nexus-Signature`. The signature is Base64(HMAC-SHA256(raw UTF-8 request body, shared-secret)). The command-poll response must include `X-Nexus-Signature` calculated the same way over the exact raw response body. The backend must authenticate the server, verify signatures in constant time, enforce per-user rank permissions from trusted database records (never user-editable metadata), consume commands once, and audit every action.

Do not expose Supabase service-role/secret keys in the plugin or Android app. The shared secret belongs only in the server's private config and the trusted backend's secret store. Use a unique random secret per server and HTTPS only.

## Install (only after the server owner authorizes it)

1. Build the shaded JAR with the GitHub Actions workflow.
2. Set `server-id`, `endpoint` and a long random `shared-secret` in `plugins/NexusBridge/config.yml`.
3. Put `NexusBridge-0.1.0.jar` in the Paper server's `plugins` folder.
4. Restart Paper and inspect the console for `NexusBridge enabled`.
5. Do not install while the endpoint is still a placeholder.

## Current limitations

- The Supabase Edge Function `nexus-control` and database schema are deployed. Configure the same random shared secret in the Supabase Edge Function secrets as `NEXUS_BRIDGE_SECRET` and in the server config before connecting.
- Mute state is in-memory and resets on server restart.
- The plugin has not been installed or tested on the live Nexuscraft server.
- Player data should only be displayed in the app according to the server owner's privacy settings.
