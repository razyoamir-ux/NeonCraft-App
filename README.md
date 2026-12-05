# Nexus Craft Controller

Flutter companion app for the Minecraft Java server **Nexuscraft**.

## Included starter
- Deep-blue Premium Glass UI
- Supabase email/password sign-up and sign-in
- Persistent Supabase Auth session
- Dashboard shell with server address
- Friends, private messages, and profile navigation placeholders

## Supabase
Project URL: `https://vxnozrxuqghvhfhrwqlo.supabase.co`

Use only the public anon/publishable key in the mobile client. Never embed a Supabase secret/service_role key in the APK. Database access must be protected by RLS.

## Run
```bash
flutter pub get
flutter run --dart-define=SUPABASE_URL=https://vxnozrxuqghvhfhrwqlo.supabase.co --dart-define=SUPABASE_ANON_KEY=YOUR_PUBLIC_PUBLISHABLE_KEY
```

The live Minecraft server status and player count are not yet connected. Advanced in-game integration requires the server owner's cooperation and a server-side plugin/API. Friends and messaging screens are currently UI placeholders; the database tables and RLS are prepared separately in Supabase.
