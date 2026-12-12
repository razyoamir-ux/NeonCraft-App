# Nexus Craft Controller

Flutter companion app for the Minecraft Java server **Nexuscraft**.

## Included starter
- White-and-blue interface with animated in-app brand mark
- Supabase email/password sign-up and sign-in
- Persistent Supabase Auth session
- Dashboard shell with server address
- Authenticated friends, private messages, tasks and profile flows backed by the Nexus Control Edge Function

## Supabase
Project URL: `https://vxnozrxuqghvhfhrwqlo.supabase.co`

Use only the public anon/publishable key in the mobile client. Never embed a Supabase secret/service_role key in the APK. Database access must be protected by RLS.

## Run
```bash
flutter pub get
flutter run --dart-define=SUPABASE_URL=https://vxnozrxuqghvhfhrwqlo.supabase.co --dart-define=SUPABASE_ANON_KEY=YOUR_PUBLIC_PUBLISHABLE_KEY
```

Live server status and player counts are read from the Nexus Control Edge Function and require a connected NexusBridge instance on the Paper server. Friends and private messages require both accounts to be linked in-game. In-game commands: `/nexus link CODE`, `/nexus friend add PLAYER`, and `/nexus msg PLAYER MESSAGE`. The app management console command is restricted to the owner role and audited. A new plugin JAR is required for changes to plugin-side command handling; Edge Function and app-only changes do not require reinstalling the plugin.

## Android release identity
The Myket workflow generates the Android project with `--org ir.tgmc --project-name nexuscraft`, so the launcher class package, Gradle namespace, and application ID all resolve to `ir.tgmc.nexuscraft`. The release workflow checks these values before building the APK.
Both Android build workflows run a pre-build check that the Kotlin `MainActivity` package, Gradle namespace, and application ID all match.
