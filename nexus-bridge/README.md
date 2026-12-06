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

The trusted Supabase Edge Function `nexus-control` is deployed at the endpoint configured in `config.yml`. It accepts these signed routes:

- `POST /functions/v1/nexus-control?action=heartbeat`
- `POST /functions/v1/nexus-control?action=events`
- `POST /functions/v1/nexus-control?action=poll`
- `POST /functions/v1/nexus-control?action=complete`

All requests include `X-Nexus-Server` and `X-Nexus-Signature`. The signature is Base64(HMAC-SHA256(raw UTF-8 request body, shared-secret)). The command-poll response must include `X-Nexus-Signature` calculated the same way over the exact raw response body. The backend must authenticate the server, verify signatures in constant time, enforce per-user rank permissions from trusted database records (never user-editable metadata), consume commands once, and audit every action.

Do not expose Supabase service-role/secret keys in the plugin or Android app. The shared secret belongs only in the server's private config and the trusted backend's secret store. Use a unique random secret per server and HTTPS only.

## Install (only after the server owner authorizes it)

1. Build the shaded JAR with the GitHub Actions workflow.
2. Set `server-id`, `endpoint` and a long random `shared-secret` in `plugins/NexusBridge/config.yml`.
3. Put `NexusBridge-0.1.0.jar` in the Paper server's `plugins` folder.
4. Restart Paper and inspect the console for `NexusBridge enabled`.
5. Before starting the server, set the exact same random secret as `NEXUS_BRIDGE_SECRET` in Supabase Edge Function Secrets and as `shared-secret` in the server config. Never send this secret to the Android app or commit it to GitHub.

## Current limitations

- The backend and schema are deployed. The Android app reads public server status and exposes the command panel only to users whose trusted database role permits it. The live Paper server is not connected until the server owner configures the shared secret and installs the plugin.
- Mute state is in-memory and resets on server restart.
- The plugin has not been installed or tested on the live Nexuscraft server.
- Public player names are hidden by default. Only set `NEXUS_PUBLIC_PLAYER_LIST=true` in Edge Function secrets after the server owner explicitly approves public player-list display.
- Signed bridge requests have a 120-second timestamp window and replay protection.
