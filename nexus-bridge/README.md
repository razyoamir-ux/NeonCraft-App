# NexusBridge 0.4.1 (Paper 26.2)

NexusBridge is the server-side connector for Nexus Craft Controller.

## Implemented features

- Sends signed server heartbeats (online count, max players, Minecraft version, MOTD and online player UUID/name/world).
- Sends player join/quit events to the trusted backend.
- Announces joins and quits in Persian in the Minecraft chat.
- Links a Minecraft UUID/name to an authenticated app account using a one-time five-minute code: create the code in the app, then run `/nexus link CODE` in-game.
- Polls a trusted backend for signed management actions.
- Synchronizes app-managed Minecraft ranks with LuckPerms, including offline players.
- Creates only reserved `nexus_*` LuckPerms groups; the server owner can configure their permission nodes in LuckPerms.
- Supports kick, ban, pardon, mute, unmute and staff announcements/broadcast.
- Provides in-game `/nexus friend add PLAYER` and `/nexus msg PLAYER MESSAGE` commands for linked players; these write to the same friend and private-message inbox used by the app.
- Provides owner-only audited console command dispatch from the app. Console commands are high impact; only the owner role may enqueue them.
- Runs Bukkit/Paper operations on the server thread; network requests run asynchronously.
- Rejects command responses without a valid HMAC-SHA256 signature.

Target: Paper 26.2, Java 25. The Paper API is a compile-only dependency and Gson is shaded into the plugin JAR.

The configured `display-name` value in `config.yml` supports Minecraft legacy color codes such as `§1` and is sent with each heartbeat for the app's Server Info title.

## Backend routes

The trusted Supabase Edge Function `nexus-control` is deployed at the endpoint configured in `config.yml`. It accepts:

- Signed server routes: `heartbeat`, `events`, `poll`, `complete`, `link`, `rank-sync`, `friend-request`, `player-message`.
- Authenticated app routes: `status`, `me`, `profile`, `link-code`, `friends`, `messages`, `tasks`, `command`.

All server requests include `X-Nexus-Server` and `X-Nexus-Signature`. The signature is Base64(HMAC-SHA256(raw UTF-8 request body, shared-secret)). The command-poll response must include `X-Nexus-Signature` calculated over the exact raw response body.

## Secret handling

The plugin build workflow injects `NEXUS_BUILD_SECRET` from GitHub Actions into the generated JAR. The backend uses the matching `NEXUS_BRIDGE_SHARED_KEY_V2` Edge Function secret. Never put the secret in the Android app or commit it to source control. A secret embedded in a JAR can be extracted by anyone who obtains that JAR, so keep distribution limited to the authorized server owner and rotate it if exposed.

## Install / update

1. Download the latest `NexusBridge-Paper-26.2` artifact from the successful GitHub Actions workflow.
2. Replace the old JAR in the server's `plugins` folder.
3. Restart Paper.
4. Check the console for `Bridge configured. Waiting for trusted backend connection.` and successful heartbeat/poll activity.
5. In the app, create a Minecraft link code, then join the server and run `/nexus link CODE`.

The plugin's embedded secret is loaded first. The legacy `shared-secret` config fallback remains for older/manual setups.

## Current limitations

- The app's friend list, private messaging, personal tasks and profile settings use the authenticated Edge Function.
- The server-side link, in-game friend/message commands, join/quit announcements, broadcasts, owner console dispatch and LuckPerms rank sync require the latest plugin JAR to be installed and the matching bridge secret to be configured.
- Rank synchronization reserves the `nexus_*` LuckPerms group namespace. Do not manually use these groups; configure their permissions in LuckPerms after the plugin creates them.
- LuckPerms is optional for the bridge. Without it, non-rank bridge features continue working.
- Mute state is in-memory and resets on server restart.
- The live Paper server has not been runtime-tested from this development session. A successful CI build is not proof of a successful connection to the live server.
- Public player names are hidden by default. Only set `NEXUS_PUBLIC_PLAYER_LIST=true` after the server owner explicitly approves public player-list display.
- Signed bridge requests have a 120-second timestamp window and replay protection.
