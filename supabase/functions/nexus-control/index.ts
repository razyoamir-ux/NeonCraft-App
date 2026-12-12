import { createClient } from "npm:@supabase/supabase-js@2";

const headers = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-nexus-server, x-nexus-signature",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
  "Content-Type": "application/json",
  "Cache-Control": "no-store",
};

const projectUrl = Deno.env.get("SUPABASE_URL") ?? "";
const secretMapRaw = Deno.env.get("SUPABASE_SECRET_KEYS");
let serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
if (secretMapRaw) {
  try {
    const parsed = JSON.parse(secretMapRaw);
    serviceKey = parsed.default ?? serviceKey;
  } catch {
    // Fall back to the legacy service-role environment variable.
  }
}
const db = projectUrl && serviceKey
  ? createClient(projectUrl, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } })
  : null;

const SERVER_ID = Deno.env.get("NEXUS_SERVER_ID") ?? "nexuscraft-main";
const BRIDGE_SECRET = Deno.env.get("NEXUS_BRIDGE_SHARED_KEY_V2") ?? Deno.env.get("NEXUS_BRIDGE_SECRET") ?? "";
// Public Minecraft server roster is enabled by default; set the secret to "false" to disable it.
const PUBLIC_PLAYER_LIST = Deno.env.get("NEXUS_PUBLIC_PLAYER_LIST") !== "false";

function json(data: unknown, status = 200, extraHeaders: Record<string, string> = {}) {
  return new Response(JSON.stringify(data), { status, headers: { ...headers, ...extraHeaders } });
}
function fail(status: number, error: string) {
  return json({ ok: false, error }, status);
}
function constantTimeEqual(a: string, b: string): boolean {
  const aa = new TextEncoder().encode(a);
  const bb = new TextEncoder().encode(b);
  if (aa.length !== bb.length) return false;
  let diff = 0;
  for (let i = 0; i < aa.length; i++) diff |= aa[i] ^ bb[i];
  return diff === 0;
}
function toBase64(bytes: Uint8Array): string {
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary);
}
async function hmac(raw: string): Promise<string> {
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(BRIDGE_SECRET),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  return toBase64(new Uint8Array(await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(raw))));
}
async function readJson(req: Request): Promise<{ raw: string; value: Record<string, unknown> }> {
  const raw = await req.text();
  if (raw.length > 32_000) throw new Error("too_large");
  const value = JSON.parse(raw);
  if (!value || typeof value !== "object" || Array.isArray(value)) throw new Error("invalid_json");
  return { raw, value: value as Record<string, unknown> };
}
async function verifyBridge(req: Request, raw: string, body: Record<string, unknown>): Promise<boolean> {
  if (BRIDGE_SECRET.length < 32) return false;
  const serverId = req.headers.get("X-Nexus-Server") ?? "";
  const signature = req.headers.get("X-Nexus-Signature") ?? "";
  const timestamp = Number(body.timestamp);
  if (serverId !== SERVER_ID || body.serverId !== SERVER_ID) return false;
  if (!Number.isFinite(timestamp) || Math.abs(Date.now() / 1000 - timestamp) > 120) return false;
  const expected = await hmac(raw);
  if (!constantTimeEqual(expected, signature)) return false;
  const { data, error } = await db!.rpc("nexus_consume_bridge_nonce", { p_signature: signature });
  return !error && data === true;
}
async function requireUser(req: Request) {
  if (!db) throw new Error("backend_not_configured");
  const authorization = req.headers.get("Authorization") ?? "";
  const match = authorization.match(/^Bearer\s+(.+)$/i);
  if (!match) return null;
  const { data, error } = await db.auth.getUser(match[1]);
  if (error || !data.user) return null;
  return data.user;
}

function fromBase64(value: string): Uint8Array {
  const binary = atob(value);
  return Uint8Array.from(binary, (char) => char.charCodeAt(0));
}
async function aiEncryptionKey(): Promise<CryptoKey> {
  if (BRIDGE_SECRET.length < 32) throw new Error("ai_encryption_not_configured");
  const material = new TextEncoder().encode(`nexus-ai-settings-v1:${SERVER_ID}:${BRIDGE_SECRET}`);
  const digest = await crypto.subtle.digest("SHA-256", material);
  return await crypto.subtle.importKey("raw", digest, { name: "AES-GCM" }, false, ["encrypt", "decrypt"]);
}
async function encryptAiKey(plain: string): Promise<{ ciphertext: string; iv: string }> {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const encrypted = await crypto.subtle.encrypt({ name: "AES-GCM", iv }, await aiEncryptionKey(), new TextEncoder().encode(plain));
  return { ciphertext: toBase64(new Uint8Array(encrypted)), iv: toBase64(iv) };
}
async function decryptAiKey(ciphertext: string, iv: string): Promise<string> {
  const decrypted = await crypto.subtle.decrypt({ name: "AES-GCM", iv: fromBase64(iv) }, await aiEncryptionKey(), fromBase64(ciphertext));
  return new TextDecoder().decode(decrypted);
}
async function ownerUser(req: Request) {
  const user = await requireUser(req);
  if (!user) return { user: null, error: fail(401, "authentication_required") };
  const { data: role, error } = await db!.rpc("nexus_get_user_role", { p_user_id: user.id });
  if (error) return { user: null, error: fail(503, "role_lookup_failed") };
  if (role !== "owner") return { user: null, error: fail(403, "owner_only") };
  return { user, error: null };
}

function cleanText(value: unknown, max: number): string {
  return typeof value === "string" ? value.trim().slice(0, max) : "";
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers });
  if (!db) return fail(503, "backend_environment_missing");

  const action = new URL(req.url).searchParams.get("action") ?? "";

  try {
    if (req.method === "GET" && action === "social-links") {
      const { data, error } = await db.from("nexus_social_links").select("rubika_url,myket_url").eq("server_id", SERVER_ID).maybeSingle();
      if (error) return fail(503, "social_links_unavailable");
      return json({ ok: true, links: { rubika: data?.rubika_url ?? "", myket: data?.myket_url ?? "" } });
    }

    if (req.method === "GET" && action === "status") {
      const { data, error } = await db.from("nexus_server_status")
        .select("server_id,server_name,is_online,online_players,max_players,minecraft_version,motd,player_names,updated_at")
        .eq("server_id", SERVER_ID).maybeSingle();
      if (error) return fail(503, "status_unavailable");
      if (!data) return json({ ok: true, server: { server_id: SERVER_ID, is_online: false, online_players: 0, max_players: 0, player_names: [] } });
      const fresh = Date.now() - new Date(data.updated_at).getTime() <= 120_000;
      return json({ ok: true, server: { ...data, is_online: data.is_online && fresh } });
    }


    if (req.method === "GET" && action === "rank-catalog") {
      const { data, error } = await db.from("nexus_rank_catalog")
        .select("rank_key,display_name,category,description,color_hex,sort_order,luckperms_group,permissions,assignable")
        .order("sort_order", { ascending: true });
      if (error) return fail(503, "rank_catalog_unavailable");
      return json({ ok: true, ranks: data ?? [] });
    }

    if (req.method === "GET" && action === "rank-assignments") {
      const user = await requireUser(req);
      if (!user) return fail(401, "authentication_required");
      const { data: role, error: roleError } = await db.rpc("nexus_get_user_role", { p_user_id: user.id });
      if (roleError) return fail(503, "role_lookup_failed");
      if (!["admin", "owner"].includes(role ?? "")) return fail(403, "permission_denied");
      const { data, error } = await db.rpc("nexus_list_player_ranks", {
        p_actor_id: user.id, p_server_id: SERVER_ID,
      });
      if (error) {
        if (error.code === "42501" || String(error.message).includes("not_authorized")) return fail(403, "permission_denied");
        return fail(503, "rank_assignments_unavailable");
      }
      return json({ ok: true, assignments: data ?? [] });
    }

    if (req.method === "GET" && action === "friends") {
      const user = await requireUser(req);
      if (!user) return fail(401, "authentication_required");
      const { data, error } = await db.from("nexus_friendships")
        .select("id,requester_id,addressee_id,status,created_at")
        .or(`requester_id.eq.${user.id},addressee_id.eq.${user.id}`)
        .order("created_at", { ascending: false }).limit(100);
      if (error) return fail(503, "friends_lookup_failed");
      const rows = data ?? [];
      const otherIds = [...new Set(rows.map((row: Record<string, unknown>) =>
        row.requester_id === user.id ? String(row.addressee_id) : String(row.requester_id)))];
      const { data: profiles, error: profileError } = otherIds.length
        ? await db.from("nexus_profiles").select("user_id,minecraft_name,display_name").in("user_id", otherIds)
        : { data: [], error: null };
      if (profileError) return fail(503, "friend_profiles_failed");
      const byId = new Map((profiles ?? []).map((p: Record<string, unknown>) => [String(p.user_id), p]));
      const friends = rows.map((row: Record<string, unknown>) => {
        const incoming = row.addressee_id === user.id;
        const otherId = incoming ? String(row.requester_id) : String(row.addressee_id);
        const profile = byId.get(otherId) ?? {};
        return { ...row, other_user_id: otherId, minecraft_name: profile.minecraft_name ?? null,
          display_name: profile.display_name ?? profile.minecraft_name ?? "بازیکن",
          incoming };
      });
      return json({ ok: true, friends });
    }

    if (req.method === "GET" && (action === "profile" || action === "tasks" || action === "messages")) {
      const user = await requireUser(req);
      if (!user) return fail(401, "authentication_required");
      if (action === "profile") {
        const { data, error } = await db.from("nexus_profiles")
          .select("display_name,minecraft_uuid,minecraft_name,notifications_enabled,linked_at")
          .eq("user_id", user.id).maybeSingle();
        if (error) return fail(503, "profile_lookup_failed");
        return json({ ok: true, profile: data ?? { display_name: "", minecraft_uuid: null, minecraft_name: null, notifications_enabled: true, linked_at: null } });
      }
      if (action === "tasks") {
        const { data, error } = await db.from("nexus_tasks")
          .select("id,title,description,is_done,due_at,priority,created_at")
          .eq("user_id", user.id).order("created_at", { ascending: false }).limit(100);
        if (error) return fail(503, "tasks_lookup_failed");
        return json({ ok: true, tasks: data ?? [] });
      }
      const { data: inbox, error: inboxError } = await db.from("nexus_app_messages")
        .select("id,sender_id,recipient_id,body,created_at,read_at,delivery_status,delivered_at,delivery_error")
        .eq("recipient_id", user.id).order("created_at", { ascending: false }).limit(50);
      const { data: sent, error: sentError } = await db.from("nexus_app_messages")
        .select("id,sender_id,recipient_id,body,created_at,read_at,delivery_status,delivered_at,delivery_error")
        .eq("sender_id", user.id).order("created_at", { ascending: false }).limit(50);
      if (inboxError || sentError) return fail(503, "messages_lookup_failed");
      await db.from("nexus_app_messages").update({ read_at: new Date().toISOString() })
        .eq("recipient_id", user.id).is("read_at", null);
      const messages = [...(inbox ?? []), ...(sent ?? [])]
        .sort((a, b) => new Date(b.created_at).getTime() - new Date(a.created_at).getTime()).slice(0, 80);
      return json({ ok: true, messages });
    }



    if (req.method === "GET" && action === "advertiser-settings") {
      const auth = await ownerUser(req);
      if (auth.error) return auth.error;
      const { data, error } = await db.from("nexus_advertiser_settings").select("enabled,interval_minutes,messages,next_send_at,last_sent_at,rotation_index").eq("server_id", SERVER_ID).maybeSingle();
      if (error) return fail(503, "advertiser_settings_unavailable");
      const { data: logs, error: logError } = await db.from("nexus_advertiser_logs").select("message_text,status,detail,sent_at").eq("server_id", SERVER_ID).order("sent_at", { ascending: false }).limit(10);
      if (logError) return fail(503, "advertiser_logs_unavailable");
      return json({ ok: true, settings: { enabled: data?.enabled ?? false, interval_minutes: data?.interval_minutes ?? 30, messages: data?.messages ?? [], next_send_at: data?.next_send_at ?? null, last_sent_at: data?.last_sent_at ?? null, rotation_index: data?.rotation_index ?? 0, logs: logs ?? [] }});
    }

    if (req.method === "GET" && action === "ai-settings") {
      const auth = await ownerUser(req);
      if (auth.error) return auth.error;
      const { data, error } = await db.from("nexus_ai_settings")
        .select("enabled,model,temperature,max_tokens,api_key_ciphertext")
        .eq("server_id", SERVER_ID).maybeSingle();
      if (error) return fail(503, "ai_settings_unavailable");
      return json({ ok: true, settings: {
        enabled: data?.enabled ?? false,
        model: data?.model ?? "openrouter/free",
        temperature: data?.temperature ?? 0.30,
        max_tokens: data?.max_tokens ?? 700,
        api_key_configured: Boolean(data?.api_key_ciphertext),
      }});
    }

    if (req.method === "GET" && action === "owner-admin-status") {
      const user = await requireUser(req);
      if (!user) return fail(401, "authentication_required");
      const { data: role, error: roleError } = await db.rpc("nexus_get_user_role", { p_user_id: user.id });
      if (roleError) return fail(503, "role_lookup_failed");
      if (role !== "owner") return fail(403, "owner_only");
      const id = new URL(req.url).searchParams.get("id") ?? "";
      if (!/^[0-9a-f-]{36}$/i.test(id)) return fail(400, "invalid_command_id");
      const { data, error } = await db.from("nexus_admin_commands")
        .select("id,operation,status,result,created_at,completed_at")
        .eq("id", id).eq("created_by", user.id).maybeSingle();
      if (error) return fail(503, "admin_status_unavailable");
      if (!data) return fail(404, "admin_command_not_found");
      return json({ ok: true, command: data });
    }

    if (req.method === "GET" && action === "me") {
      const user = await requireUser(req);
      if (!user) return fail(401, "authentication_required");
      const { data, error } = await db.rpc("nexus_get_user_role", { p_user_id: user.id });
      if (error) return fail(503, "role_lookup_failed");
      return json({ ok: true, user_id: user.id, role: data ?? "member" });
    }

    if (req.method === "POST") {
      const { raw, value } = await readJson(req);





      if (action === "ai-chat") {
        const user = await requireUser(req);
        if (!user) return fail(401, "authentication_required");
        const incoming = Array.isArray(value.messages) ? value.messages.slice(-8) : [];
        if (incoming.length === 0 || incoming.length > 8) return fail(400, "messages_required");
        const chatMessages: { role: "user" | "assistant"; content: string }[] = [];
        for (const item of incoming) {
          if (!item || typeof item !== "object" || Array.isArray(item)) return fail(400, "invalid_message");
          const row = item as Record<string, unknown>;
          const role = row.role;
          const content = typeof row.content === "string" ? row.content.trim() : "";
          if ((role !== "user" && role !== "assistant") || !content || content.length > 1600) return fail(400, "invalid_message");
          chatMessages.push({ role, content });
        }
        if (chatMessages[chatMessages.length - 1].role !== "user") return fail(400, "last_message_must_be_user");
        const { data: settings, error: settingsError } = await db.from("nexus_ai_settings")
          .select("enabled,model,temperature,max_tokens,api_key_ciphertext,api_key_iv")
          .eq("server_id", SERVER_ID).maybeSingle();
        if (settingsError) return fail(503, "ai_settings_unavailable");
        if (!settings?.enabled) return fail(503, "ai_guide_disabled");
        if (!settings.api_key_ciphertext || !settings.api_key_iv) return fail(503, "ai_key_not_configured");
        let apiKey = "";
        try { apiKey = await decryptAiKey(settings.api_key_ciphertext, settings.api_key_iv); }
        catch { return fail(503, "ai_key_decryption_failed_reenter_key"); }
        const { data: quotaAllowed, error: quotaError } = await db.rpc("nexus_consume_ai_quota", { p_user_id: user.id, p_daily_limit: 30 });
        if (quotaError) return fail(503, "ai_quota_unavailable");
        if (quotaAllowed !== true) return fail(429, "ai_daily_limit_reached");

        const { data: server } = await db.from("nexus_server_status")
          .select("server_name,is_online,online_players,max_players,minecraft_version,motd,player_names,updated_at")
          .eq("server_id", SERVER_ID).maybeSingle();
        const { data: ranks } = await db.from("nexus_rank_catalog")
          .select("display_name,description,category").order("sort_order", { ascending: true }).limit(30);
        const fresh = server?.updated_at && Date.now() - new Date(server.updated_at).getTime() <= 120000;
        const serverContext = {
          name: server?.server_name ?? "Nexuscraft",
          online: Boolean(server?.is_online && fresh),
          online_players: server?.online_players ?? 0,
          max_players: server?.max_players ?? 0,
          minecraft_version: server?.minecraft_version ?? "نامشخص",
          motd: server?.motd ?? "",
          public_player_names: PUBLIC_PLAYER_LIST && fresh ? (server?.player_names ?? []).slice(0, 100) : [],
          configured_ranks: ranks ?? [],
          plugin_inventory: "فهرست کامل پلاگین‌های نصب‌شده هنوز از سرور دریافت نشده؛ درباره نصب بودن پلاگین‌ها حدس نزن.",
        };
        const systemPrompt = [
          "تو راهنمای هوشمند رسمی برنامه Nexus Craft Controller هستی. با فارسی روان، دقیق و دوستانه پاسخ بده؛ اگر کاربر زبان دیگری خواست همان زبان را به کار ببر.",
          "اطلاعات زنده و تأییدشده سرور در JSON زیر است و فقط همین داده‌ها را به عنوان وضعیت اختصاصی سرور قطعی بدان:",
          JSON.stringify(serverContext),
          "قوانین مهم:",
          "- اطلاعات سرور را از داده بالا بگیر؛ هرگز آنلاین بودن، بازیکنان، رنک‌ها یا پلاگین‌های تأییدنشده را حدس نزن.",
          "- در پرسش‌های Slimefun، ماشین‌ها، انرژی، کابل‌ها، Recipeها، فارم‌ها و عیب‌یابی را مرحله‌به‌مرحله توضیح بده. تفاوت نسخه‌ها و تنظیمات سرور را یادآوری کن؛ اگر Recipe دقیق یا نصب بودن دستگاه تأیید نشده، آن را قطعی اعلام نکن و از کاربر اسکرین‌شات راهنمای آیتم یا نسخه دقیق بخواه.",
          "- بین اطلاعات تأییدشده Nexuscraft و راهنمای عمومی Minecraft/Slimefun تفاوت روشن بگذار.",
          "- رمز، کلید API، توکن، secret، داده خصوصی کاربران یا دستورهای مدیریتی محرمانه را افشا نکن.",
          "- برای اقدام خطرناک یا تغییرات سرور، فقط راهنمایی کن که از پنل مجاز مالک استفاده شود؛ ادعا نکن خودت فرمان اجرا کرده‌ای.",
          "- اگر پاسخ را نمی‌دانی، صادقانه بگو و یک روش بررسی مشخص پیشنهاد بده؛ لینک یا منبع ساختگی نساز.",
          "- پاسخ‌ها را کاربردی، با مراحل کوتاه و در صورت لزوم دستورهای Minecraft داخل code بنویس."
        ].join("\\n");
        let providerResponse: Response;
        try {
          providerResponse = await fetch("https://openrouter.ai/api/v1/chat/completions", {
            method: "POST",
            headers: { "Authorization": "Bearer " + apiKey, "Content-Type": "application/json",
              "HTTP-Referer": "https://nexuscraft.tgmc.ir", "X-Title": "Nexus Craft Controller" },
            body: JSON.stringify({
              model: settings.model || "openrouter/free",
              messages: [{ role: "system", content: systemPrompt }, ...chatMessages],
              temperature: Number(settings.temperature ?? 0.3),
              max_tokens: Math.min(1200, Number(settings.max_tokens ?? 700)),
            }),
            signal: AbortSignal.timeout(25000),
          });
        } catch { return fail(502, "openrouter_unreachable"); }
        if (!providerResponse.ok) {
          const detail = (await providerResponse.text()).slice(0, 240);
          return json({ ok: false, error: "openrouter_rejected", provider_status: providerResponse.status, detail }, 502);
        }
        const result = await providerResponse.json();
        const answer = result?.choices?.[0]?.message?.content;
        if (typeof answer !== "string" || !answer.trim()) return fail(502, "empty_ai_response");
        return json({ ok: true, answer: answer.trim(), model: result.model ?? settings.model });
      }

      if (action === "social-links") {
        const auth = await ownerUser(req);
        if (auth.error) return auth.error;
        const rubika = cleanText(value.rubika, 500), myket = cleanText(value.myket, 500);
        for (const url of [rubika, myket]) if (url && (!/^https:\/\//i.test(url) || url.length > 500)) return fail(400, "invalid_social_url");
        const { error } = await db.from("nexus_social_links").upsert({
          server_id: SERVER_ID, rubika_url: rubika || null, myket_url: myket || null,
          updated_by: auth.user!.id, updated_at: new Date().toISOString(),
        }, { onConflict: "server_id" });
        if (error) return fail(503, "social_links_save_failed");
        return json({ ok: true });
      }

      if (action === "advertiser-save") {
        const auth = await ownerUser(req);
        if (auth.error) return auth.error;
        const enabled = value.enabled === true, interval = Number(value.interval_minutes);
        if (!Number.isInteger(interval) || interval < 1 || interval > 1440) return fail(400, "invalid_interval");
        if (!Array.isArray(value.messages) || value.messages.length > 50) return fail(400, "invalid_messages");
        const seen = new Set<string>();
        const messages: { id: string; text: string; enabled: boolean }[] = [];
        for (const item of value.messages) {
          if (!item || typeof item !== "object" || Array.isArray(item)) return fail(400, "invalid_message");
          const row = item as Record<string, unknown>, id = cleanText(row.id, 40);
          const text = typeof row.text === "string" ? row.text.trim() : "";
          if (!/^[A-Za-z0-9_-]{1,40}$/.test(id) || seen.has(id) || text.length < 1 || text.length > 2000) return fail(400, "invalid_message");
          seen.add(id); messages.push({ id, text, enabled: row.enabled !== false });
        }
        if (enabled && !messages.some((m) => m.enabled)) return fail(400, "no_active_messages");
        const { data: previous, error: previousError } = await db.from("nexus_advertiser_settings").select("enabled,next_send_at,rotation_index").eq("server_id", SERVER_ID).maybeSingle();
        if (previousError) return fail(503, "advertiser_settings_unavailable");
        const nextSend = enabled ? (previous?.enabled && previous?.next_send_at ? previous.next_send_at : new Date().toISOString()) : null;
        const { error } = await db.from("nexus_advertiser_settings").upsert({ server_id: SERVER_ID, enabled, interval_minutes: interval, messages, next_send_at: nextSend, rotation_index: previous?.rotation_index ?? 0, updated_by: auth.user!.id, updated_at: new Date().toISOString() }, { onConflict: "server_id" });
        if (error) return fail(503, "advertiser_save_failed");
        return json({ ok: true });
      }
      if (action === "advertiser-poll" || action === "advertiser-log") {
        if (!await verifyBridge(req, raw, value)) return fail(401, "bridge_signature_invalid");
        if (action === "advertiser-log") {
          const messageId = cleanText(value.messageId, 40);
          const messageText = typeof value.messageText === "string" ? value.messageText.slice(0, 2000) : "";
          const status = value.success === true ? "sent" : "failed";
          const detail = cleanText(value.detail, 240);
          if (!messageText) return fail(400, "invalid_advertisement_log");
          if (!messageId) return fail(400, "invalid_advertisement_log");
          const { data: completed, error } = await db.rpc("nexus_complete_advertisement", {
            p_server_id: SERVER_ID, p_message_id: messageId, p_message_text: messageText,
            p_success: status === "sent", p_detail: detail || null,
          });
          if (error) return fail(503, "advertiser_log_failed");
          if (completed !== true) return fail(409, "advertisement_claim_mismatch");
          return json({ ok: true });
        }
        const { data, error } = await db.rpc("nexus_claim_advertisement", { p_server_id: SERVER_ID });
        if (error) return fail(503, "advertiser_claim_failed");
        const responseBody = JSON.stringify({ advertisement: data ?? null });
        return new Response(responseBody, { status: 200, headers: { ...headers, "X-Nexus-Signature": await hmac(responseBody) } });
      }

      if (action === "app-message-poll" || action === "app-message-complete") {
        if (!await verifyBridge(req, raw, value)) return fail(401, "bridge_signature_invalid");
        if (action === "app-message-complete") {
          const queueId = cleanText(value.queueId, 36);
          if (!/^[0-9a-f-]{36}$/i.test(queueId)) return fail(400, "invalid_queue_id");
          const { data, error } = await db.rpc("nexus_complete_app_message", {
            p_queue_id: queueId, p_success: value.success === true,
            p_error: cleanText(value.error, 240) || null,
          });
          if (error) return fail(503, "app_message_completion_failed");
          return json({ ok: true, updated: data === true });
        }
        const onlineUuids = Array.isArray(value.onlineUuids)
          ? value.onlineUuids.filter((id) => typeof id === "string" && /^[0-9a-f-]{36}$/i.test(id)).slice(0, 500)
          : [];
        const { data, error } = await db.rpc("nexus_claim_app_messages", {
          p_server_id: SERVER_ID, p_online_uuids: onlineUuids,
        });
        if (error) return fail(503, "app_message_queue_unavailable");
        const responseBody = JSON.stringify({ messages: data ?? [] });
        return new Response(responseBody, { status: 200, headers: { ...headers, "X-Nexus-Signature": await hmac(responseBody) } });
      }

      if (action === "ai-settings-save" || action === "ai-test") {
        const auth = await ownerUser(req);
        if (auth.error) return auth.error;
        const { data: current, error: currentError } = await db.from("nexus_ai_settings")
          .select("enabled,model,temperature,max_tokens,api_key_ciphertext,api_key_iv")
          .eq("server_id", SERVER_ID).maybeSingle();
        if (currentError) return fail(503, "ai_settings_unavailable");

        if (action === "ai-settings-save") {
          const model = cleanText(value.model, 120);
          const temperature = Number(value.temperature);
          const maxTokens = Number(value.max_tokens);
          const enabled = value.enabled === true;
          const newApiKey = cleanText(value.api_key, 512);
          if (!/^[A-Za-z0-9._/-]{2,120}$/.test(model)) return fail(400, "invalid_model");
          if (!Number.isFinite(temperature) || temperature < 0 || temperature > 2) return fail(400, "invalid_temperature");
          if (!Number.isInteger(maxTokens) || maxTokens < 32 || maxTokens > 4096) return fail(400, "invalid_max_tokens");
          if (newApiKey && (!newApiKey.startsWith("sk-or-") || newApiKey.length < 20)) return fail(400, "invalid_openrouter_key");
          let encrypted = current?.api_key_ciphertext ?? null;
          let iv = current?.api_key_iv ?? null;
          if (newApiKey) {
            try {
              const result = await encryptAiKey(newApiKey);
              encrypted = result.ciphertext;
              iv = result.iv;
            } catch {
              return fail(503, "ai_encryption_not_configured");
            }
          }
          if (enabled && !encrypted) return fail(400, "api_key_required_before_enable");
          const { error } = await db.from("nexus_ai_settings").upsert({
            server_id: SERVER_ID, enabled, model, temperature, max_tokens: maxTokens,
            api_key_ciphertext: encrypted, api_key_iv: iv, updated_by: auth.user!.id,
            updated_at: new Date().toISOString(),
          }, { onConflict: "server_id" });
          if (error) return fail(503, "ai_settings_save_failed");
          return json({ ok: true, api_key_configured: Boolean(encrypted) });
        }

        if (!current?.api_key_ciphertext || !current?.api_key_iv) return fail(400, "api_key_not_configured");
        let apiKey = "";
        try { apiKey = await decryptAiKey(current.api_key_ciphertext, current.api_key_iv); }
        catch { return fail(503, "ai_key_decryption_failed_reenter_key"); }
        const model = current.model || "openrouter/free";
        let providerResponse: Response;
        try {
          providerResponse = await fetch("https://openrouter.ai/api/v1/chat/completions", {
            method: "POST",
            headers: { "Authorization": `Bearer ${apiKey}`, "Content-Type": "application/json",
              "HTTP-Referer": "https://nexuscraft.tgmc.ir", "X-Title": "Nexus Craft Controller" },
            body: JSON.stringify({ model, messages: [{ role: "user", content: "Reply with OK only." }],
              max_tokens: 8, temperature: 0 }),
          });
        } catch { return fail(502, "openrouter_unreachable"); }
        if (!providerResponse.ok) {
          const detail = await providerResponse.text();
          return json({ ok: false, error: "openrouter_rejected", provider_status: providerResponse.status,
            detail: detail.slice(0, 240) }, 502);
        }
        const result = await providerResponse.json();
        return json({ ok: true, model: result.model ?? model });
      }

      if (action === "owner-admin") {
        const user = await requireUser(req);
        if (!user) return fail(401, "authentication_required");
        const { data: role, error: roleError } = await db.rpc("nexus_get_user_role", { p_user_id: user.id });
        if (roleError) return fail(503, "role_lookup_failed");
        if (role !== "owner") return fail(403, "owner_only");
        const operation = cleanText(value.operation, 24);
        const payload = value.payload && typeof value.payload === "object" && !Array.isArray(value.payload)
          ? value.payload as Record<string, unknown> : {};
        if (!["file_list","file_read","file_write","file_delete","permission_toggle"].includes(operation)) {
          return fail(400, "invalid_admin_operation");
        }
        const path = cleanText(payload.path, 240);
        if (operation.startsWith("file_") && ((operation !== "file_list" && !path) || path.startsWith("/") || path.includes(String.fromCharCode(92)) || path.split("/").includes(".."))) {
          return fail(400, "invalid_file_path");
        }
        if (operation === "file_write" && (typeof payload.content !== "string" || new TextEncoder().encode(payload.content).length > 512 * 1024)) {
          return fail(400, "invalid_file_content");
        }
        if (operation === "permission_toggle") {
          const group = cleanText(payload.group, 40).toLowerCase();
          const permission = cleanText(payload.permission, 120).toLowerCase();
          if (!/^nexus_[a-z0-9_]{2,40}$/.test(group) || !/^[a-z0-9_.-]{1,120}$/.test(permission)
              || typeof payload.enabled !== "boolean") return fail(400, "invalid_permission_request");
        }
        const { data, error } = await db.rpc("nexus_create_admin_command", {
          p_actor_id: user.id, p_server_id: SERVER_ID, p_operation: operation, p_payload: payload,
        });
        if (error) {
          if (error.code === "42501" || String(error.message).includes("not_authorized")) return fail(403, "owner_only");
          return fail(400, "admin_command_rejected");
        }
        return json({ ok: true, command_id: data, status: "pending" }, 202);
      }

      if (action === "admin-poll" || action === "admin-complete") {
        if (!await verifyBridge(req, raw, value)) return fail(401, "bridge_signature_invalid");
        if (action === "admin-complete") {
          const commandId = cleanText(value.commandId, 36);
          if (!/^[0-9a-f-]{36}$/i.test(commandId)) return fail(400, "invalid_command_id");
          const { data, error } = await db.rpc("nexus_complete_admin_command", {
            p_command_id: commandId, p_success: value.success === true,
            p_result: value.result && typeof value.result === "object" ? value.result : {},
          });
          if (error) return fail(503, "admin_completion_failed");
          return json({ ok: true, updated: data === true });
        }
        const { data, error } = await db.rpc("nexus_claim_admin_commands", { p_server_id: SERVER_ID });
        if (error) return fail(503, "admin_queue_unavailable");
        const responseBody = JSON.stringify({ commands: (data ?? []).map((row: Record<string, unknown>) => ({
          id: row.id, operation: row.operation, payload: row.payload ?? {},
        })) });
        return new Response(responseBody, {
          status: 200, headers: { ...headers, "X-Nexus-Signature": await hmac(responseBody) },
        });
      }

      if (action === "rank-sync") {
        if (!await verifyBridge(req, raw, value)) return fail(401, "bridge_signature_invalid");
        const { data, error } = await db.rpc("nexus_get_server_rank_sync", { p_server_id: SERVER_ID });
        if (error) return fail(503, "rank_sync_unavailable");
        const responseBody = JSON.stringify(data ?? { groups: [], players: [] });
        return new Response(responseBody, {
          status: 200,
          headers: { ...headers, "X-Nexus-Signature": await hmac(responseBody) },
        });
      }

      if (action === "heartbeat" || action === "events" || action === "poll" || action === "complete") {
        if (!await verifyBridge(req, raw, value)) return fail(401, "bridge_signature_invalid");

        if (action === "heartbeat") {
          const players = Array.isArray(value.players) ? value.players : [];
          const names = players
            .filter((p) => p && typeof p === "object")
            .map((p) => cleanText((p as Record<string, unknown>).name, 16))
            .filter((name) => /^[A-Za-z0-9_]{1,16}$/.test(name))
            .slice(0, 500);
          const online = Math.max(0, Math.min(10000, Number(value.onlinePlayers) || 0));
          const max = Math.max(0, Math.min(10000, Number(value.maxPlayers) || 0));
          const { error } = await db.from("nexus_server_status").upsert({
            server_id: SERVER_ID,
            server_name: cleanText(value.serverName, 100) || "§1Nexuscraft",
            is_online: value.online === true,
            online_players: online,
            max_players: max,
            minecraft_version: cleanText(value.version, 40),
            motd: cleanText(value.motd, 300),
            player_names: PUBLIC_PLAYER_LIST ? names : [],
            updated_at: new Date().toISOString(),
          }, { onConflict: "server_id" });
          if (error) return fail(503, "heartbeat_store_failed");
          return json({ ok: true });
        }

        if (action === "events") {
          const eventType = value.event === "player_join" || value.event === "player_quit" ? value.event : "";
          const playerName = cleanText(value.player, 16);
          if (!eventType || !/^[A-Za-z0-9_]{1,16}$/.test(playerName)) return fail(400, "invalid_event");
          const uuid = cleanText(value.uuid, 36);
          const { error } = await db.from("nexus_server_events").insert({
            server_id: SERVER_ID,
            event_type: eventType,
            player_uuid: /^[0-9a-f-]{36}$/i.test(uuid) ? uuid : null,
            player_name: playerName,
            occurred_at: new Date(Number(value.timestamp) * 1000).toISOString(),
          });
          if (error) return fail(503, "event_store_failed");
          return json({ ok: true });
        }

        await db.rpc("nexus_expire_commands");
        if (action === "complete") {
          const commandId = cleanText(value.commandId, 36);
          const success = value.success === true;
          if (!/^[0-9a-f-]{36}$/i.test(commandId)) return fail(400, "invalid_command_id");
          const { data, error } = await db.rpc("nexus_complete_command", {
            p_command_id: commandId,
            p_success: success,
          });
          if (error) return fail(503, "command_completion_failed");
          return json({ ok: true, updated: data === true });
        }

        const { data, error } = await db.rpc("nexus_claim_commands", { p_server_id: SERVER_ID });
        if (error) return fail(503, "command_queue_unavailable");
        const commands = (data ?? []).map((row: Record<string, unknown>) => ({
          id: row.id,
          type: row.command_type,
          player: row.player_name,
          reason: row.reason ?? "",
          durationSeconds: row.duration_seconds ?? 3600,
        }));
        const responseBody = JSON.stringify({ commands });
        return new Response(responseBody, {
          status: 200,
          headers: { ...headers, "X-Nexus-Signature": await hmac(responseBody) },
        });
      }

      if (action === "friends") {
        const user = await requireUser(req);
        if (!user) return fail(401, "authentication_required");
        const operation = cleanText(value.operation, 12);
        if (operation === "request") {
          const playerName = cleanText(value.playerName, 16);
          if (!/^[A-Za-z0-9_]{3,16}$/.test(playerName)) return fail(400, "invalid_player_name");
          const { data: profile, error: lookupError } = await db.from("nexus_profiles")
            .select("user_id").ilike("minecraft_name", playerName).maybeSingle();
          if (lookupError) return fail(503, "friend_lookup_failed");
          if (!profile) return fail(404, "player_not_linked");
          if (profile.user_id === user.id) return fail(400, "cannot_add_self");
          const { data: existing, error: existingError } = await db.from("nexus_friendships")
            .select("id,status,requester_id,addressee_id")
            .or(`and(requester_id.eq.${user.id},addressee_id.eq.${profile.user_id}),and(requester_id.eq.${profile.user_id},addressee_id.eq.${user.id})`)
            .maybeSingle();
          if (existingError) return fail(503, "friend_check_failed");
          if (existing) return fail(409, existing.addressee_id === user.id && existing.status === "pending" ? "incoming_request_exists" : "friend_request_exists");
          const { error } = await db.from("nexus_friendships").insert({ requester_id: user.id, addressee_id: profile.user_id });
          if (error) return fail(503, "friend_request_failed");
          return json({ ok: true }, 201);
        }
        const id = cleanText(value.id, 36);
        if (!/^[0-9a-f-]{36}$/i.test(id)) return fail(400, "invalid_friend_request_id");
        if (operation === "accept") {
          const { error } = await db.from("nexus_friendships").update({ status: "accepted", updated_at: new Date().toISOString() })
            .eq("id", id).eq("addressee_id", user.id).eq("status", "pending");
          if (error) return fail(503, "friend_accept_failed");
          return json({ ok: true });
        }
        if (operation === "reject" || operation === "remove") {
          let query = db.from("nexus_friendships").delete().eq("id", id);
          query = operation === "reject" ? query.eq("addressee_id", user.id).eq("status", "pending")
            : query.or(`requester_id.eq.${user.id},addressee_id.eq.${user.id}`);
          const { error } = await query;
          if (error) return fail(503, "friend_remove_failed");
          return json({ ok: true });
        }
        return fail(400, "invalid_friend_operation");
      }

      if (action === "friend-request" || action === "player-message") {
        if (!await verifyBridge(req, raw, value)) return fail(401, "bridge_signature_invalid");
        const senderUuid = cleanText(value.uuid, 36);
        const senderName = cleanText(value.player, 16);
        const targetName = cleanText(value.target, 16);
        if (!/^[0-9a-f-]{36}$/i.test(senderUuid)
            || !/^[A-Za-z0-9_]{3,16}$/.test(senderName)
            || !/^[A-Za-z0-9_]{3,16}$/.test(targetName)) return fail(400, "invalid_player_link");
        const { data: sender, error: senderError } = await db.from("nexus_profiles")
          .select("user_id,minecraft_name").eq("minecraft_uuid", senderUuid).maybeSingle();
        if (senderError) return fail(503, "sender_lookup_failed");
        if (!sender || sender.minecraft_name?.toLowerCase() !== senderName.toLowerCase()) {
          return fail(403, "sender_not_linked");
        }
        const { data: target, error: targetError } = await db.from("nexus_profiles")
          .select("user_id,minecraft_name").ilike("minecraft_name", targetName).maybeSingle();
        if (targetError) return fail(503, "target_lookup_failed");
        if (!target) return fail(404, "target_not_linked");
        if (target.user_id === sender.user_id) return fail(400, "cannot_target_self");

        if (action === "friend-request") {
          const { data: existing, error: existingError } = await db.from("nexus_friendships")
            .select("id,status,requester_id,addressee_id")
            .or(`and(requester_id.eq.${sender.user_id},addressee_id.eq.${target.user_id}),and(requester_id.eq.${target.user_id},addressee_id.eq.${sender.user_id})`)
            .maybeSingle();
          if (existingError) return fail(503, "friend_check_failed");
          if (existing) return fail(409, "friend_request_exists");
          const { error } = await db.from("nexus_friendships").insert({
            requester_id: sender.user_id, addressee_id: target.user_id,
          });
          if (error) return fail(503, "friend_request_failed");
          return json({ ok: true, request_sent: true }, 201);
        }

        const message = cleanText(value.message, 1000);
        if (!message) return fail(400, "message_required");
        const { error } = await db.from("nexus_app_messages").insert({
          sender_id: sender.user_id, recipient_id: target.user_id, body: message,
        });
        if (error) return fail(503, "message_send_failed");
        return json({ ok: true, message_sent: true }, 201);
      }

      if (action === "link-code") {
        const user = await requireUser(req);
        if (!user) return fail(401, "authentication_required");
        const alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
        const random = new Uint8Array(10);
        crypto.getRandomValues(random);
        const code = Array.from(random, b => alphabet[b % alphabet.length]).join("");
        const { error } = await db.from("nexus_link_codes").insert({
          code, user_id: user.id, expires_at: new Date(Date.now() + 5 * 60_000).toISOString(),
        });
        if (error) return fail(503, "link_code_create_failed");
        return json({ ok: true, code, expires_in_seconds: 300 });
      }

      if (action === "link") {
        if (!await verifyBridge(req, raw, value)) return fail(401, "bridge_signature_invalid");
        const code = cleanText(value.code, 12).toUpperCase();
        const playerName = cleanText(value.player, 16);
        const uuid = cleanText(value.uuid, 36);
        if (!/^[A-Z0-9]{8,12}$/.test(code)
            || !/^[A-Za-z0-9_]{3,16}$/.test(playerName)
            || !/^[0-9a-f-]{36}$/i.test(uuid)) return fail(400, "invalid_link_payload");
        const { data, error } = await db.rpc("nexus_consume_link_code", {
          p_code: code, p_player_uuid: uuid, p_player_name: playerName,
        });
        if (error) return fail(503, "link_code_consume_failed");
        return json({ ok: data === true, linked: data === true }, data === true ? 200 : 400);
      }

      if (action === "profile") {
        const user = await requireUser(req);
        if (!user) return fail(401, "authentication_required");
        const displayName = cleanText(value.displayName, 32);
        const notificationsEnabled = value.notificationsEnabled !== false;
        const { error } = await db.from("nexus_profiles").upsert({
          user_id: user.id, display_name: displayName, notifications_enabled: notificationsEnabled,
          updated_at: new Date().toISOString(),
        }, { onConflict: "user_id" });
        if (error) return fail(503, "profile_update_failed");
        return json({ ok: true });
      }

      if (action === "tasks") {
        const user = await requireUser(req);
        if (!user) return fail(401, "authentication_required");
        const operation = cleanText(value.operation, 12);
        if (operation === "create") {
          const title = cleanText(value.title, 100);
          const description = cleanText(value.description, 1000);
          const priority = ["low", "normal", "high"].includes(value.priority) ? value.priority : "normal";
          const dueRaw = value.dueAt;
          if (!title) return fail(400, "task_title_required");
          if (typeof dueRaw === "string" && dueRaw.trim() && !Number.isFinite(Date.parse(dueRaw))) return fail(400, "invalid_due_date");
          const dueAt = typeof dueRaw === "string" && dueRaw.trim() ? new Date(dueRaw).toISOString() : null;
          const { data, error } = await db.from("nexus_tasks")
            .insert({ user_id: user.id, title, description, priority, due_at: dueAt })
            .select("id,title,description,is_done,due_at,priority,created_at").single();
          if (error) return fail(503, "task_create_failed");
          return json({ ok: true, task: data }, 201);
        }
        const id = cleanText(value.id, 36);
        if (!/^[0-9a-f-]{36}$/i.test(id)) return fail(400, "invalid_task_id");
        if (operation === "update") {
          if (!/^[0-9a-f-]{36}$/i.test(id)) return fail(400, "invalid_task_id");
          const title = cleanText(value.title, 100);
          const description = cleanText(value.description, 1000);
          const priority = value.priority;
          const dueRaw = value.dueAt;
          if (!title) return fail(400, "task_title_required");
          if (!["low", "normal", "high"].includes(priority)) return fail(400, "invalid_task_priority");
          if (dueRaw !== null && dueRaw !== undefined && (typeof dueRaw !== "string" || !Number.isFinite(Date.parse(dueRaw)))) return fail(400, "invalid_due_date");
          const { data, error } = await db.from("nexus_tasks")
            .update({ title, description, priority, due_at: dueRaw ? new Date(dueRaw).toISOString() : null, updated_at: new Date().toISOString() })
            .eq("id", id).eq("user_id", user.id)
            .select("id,title,description,is_done,due_at,priority,created_at").maybeSingle();
          if (error) return fail(503, "task_update_failed");
          if (!data) return fail(404, "task_not_found");
          return json({ ok: true, task: data });
        }
        if (operation === "toggle") {
          const { data: current, error: readError } = await db.from("nexus_tasks")
            .select("is_done").eq("id", id).eq("user_id", user.id).maybeSingle();
          if (readError || !current) return fail(404, "task_not_found");
          const { error } = await db.from("nexus_tasks")
            .update({ is_done: !current.is_done, updated_at: new Date().toISOString() })
            .eq("id", id).eq("user_id", user.id);
          if (error) return fail(503, "task_update_failed");
          return json({ ok: true });
        }
        if (operation === "delete") {
          const { error } = await db.from("nexus_tasks").delete().eq("id", id).eq("user_id", user.id);
          if (error) return fail(503, "task_delete_failed");
          return json({ ok: true });
        }
        return fail(400, "invalid_task_operation");
      }

      if (action === "messages") {
        const user = await requireUser(req);
        if (!user) return fail(401, "authentication_required");
        const recipientName = cleanText(value.recipientName, 16);
        const body = cleanText(value.body, 1000);
        if (!/^[A-Za-z0-9_]{3,16}$/.test(recipientName) || !body) return fail(400, "invalid_message");
        const { data: recipient, error: recipientError } = await db.from("nexus_profiles")
          .select("user_id,minecraft_uuid,minecraft_name").ilike("minecraft_name", recipientName).maybeSingle();
        if (recipientError) return fail(503, "recipient_lookup_failed");
        if (!recipient?.minecraft_uuid) return fail(404, "recipient_not_linked");
        if (recipient.user_id === user.id) return fail(400, "cannot_message_self");
        const { data: sender, error: senderError } = await db.from("nexus_profiles")
          .select("minecraft_uuid,minecraft_name").eq("user_id", user.id).maybeSingle();
        if (senderError) return fail(503, "sender_lookup_failed");
        if (!sender?.minecraft_uuid || !sender?.minecraft_name) return fail(409, "sender_minecraft_account_not_linked");
        const { data: messageId, error: enqueueError } = await db.rpc("nexus_enqueue_app_message", {
          p_server_id: SERVER_ID, p_sender_id: user.id, p_recipient_id: recipient.user_id, p_body: body,
        });
        if (enqueueError || !messageId) return fail(503, "message_queue_unavailable");
        return json({ ok: true, message_id: messageId, delivery_status: "queued" }, 202);
      }


      if (action === "rank-assign" || action === "rank-revoke") {
        const user = await requireUser(req);
        if (!user) return fail(401, "authentication_required");
        const { data: role, error: roleError } = await db.rpc("nexus_get_user_role", { p_user_id: user.id });
        if (roleError) return fail(503, "role_lookup_failed");
        if (!["admin", "owner"].includes(role ?? "")) return fail(403, "permission_denied");

        const playerName = cleanText(value.playerName, 16);
        const rankKey = cleanText(value.rankKey, 40).toLowerCase();
        if (!/^[A-Za-z0-9_]{3,16}$/.test(playerName) || !/^[a-z0-9_]{2,40}$/.test(rankKey)) {
          return fail(400, "invalid_rank_request");
        }
        const { data: profile, error: profileError } = await db.from("nexus_profiles")
          .select("minecraft_uuid,minecraft_name").ilike("minecraft_name", playerName).maybeSingle();
        if (profileError) return fail(503, "player_lookup_failed");
        if (!profile?.minecraft_uuid) return fail(404, "linked_player_not_found");

        if (action === "rank-assign") {
          const note = cleanText(value.note, 300);
          let expiresAt: string | null = null;
          if (value.expiresAt !== undefined && value.expiresAt !== null && value.expiresAt !== "") {
            const parsedExpiry = new Date(String(value.expiresAt));
            if (!Number.isFinite(parsedExpiry.getTime()) || parsedExpiry.getTime() <= Date.now()) {
              return fail(400, "invalid_expiry");
            }
            expiresAt = parsedExpiry.toISOString();
          }
          const { data, error } = await db.rpc("nexus_assign_player_rank", {
            p_actor_id: user.id,
            p_player_uuid: profile.minecraft_uuid,
            p_rank_key: rankKey,
            p_server_id: SERVER_ID,
            p_expires_at: expiresAt,
            p_note: note,
          });
          if (error) {
            if (error.code === "42501" || String(error.message).includes("not_authorized")) return fail(403, "permission_denied");
            return fail(400, "rank_assignment_rejected");
          }
          return json({ ok: true, assignment_id: data }, 201);
        }

        const reason = cleanText(value.reason, 300);
        const { data, error } = await db.rpc("nexus_revoke_player_rank", {
          p_actor_id: user.id,
          p_player_uuid: profile.minecraft_uuid,
          p_rank_key: rankKey,
          p_server_id: SERVER_ID,
          p_reason: reason,
        });
        if (error) {
          if (error.code === "42501" || String(error.message).includes("not_authorized")) return fail(403, "permission_denied");
          return fail(400, "rank_revoke_rejected");
        }
        return json({ ok: true, revoked: data === true });
      }

      if (action === "command") {
        const user = await requireUser(req);
        if (!user) return fail(401, "authentication_required");
        const commandType = cleanText(value.type, 16).toLowerCase();
        const player = ["broadcast", "console"].includes(commandType) ? "Server" : cleanText(value.player, 16);
        const reason = commandType === "broadcast"
          ? cleanText(value.message, 200)
          : commandType === "console" ? cleanText(value.command, 200) : cleanText(value.reason, 200);
        const duration = value.durationSeconds == null ? null : Number(value.durationSeconds);
        if (!["kick", "ban", "pardon", "mute", "unmute", "broadcast", "console"].includes(commandType)
            || !/^[A-Za-z0-9_]{3,16}$/.test(player)
            || (["broadcast", "console"].includes(commandType) && !reason)
            || (commandType === "console" && /[\\r\\n;]/.test(reason))
            || (duration !== null && (!Number.isInteger(duration) || duration < 60 || duration > 604800))) {
          return fail(400, "invalid_command");
        }
        const { data, error } = await db.rpc("nexus_create_command", {
          p_actor_id: user.id,
          p_server_id: SERVER_ID,
          p_command_type: commandType,
          p_player_name: player,
          p_reason: reason,
          p_duration_seconds: duration,
        });
        if (error) {
          if (error.code === "42501" || String(error.message).includes("not_authorized")) return fail(403, "permission_denied");
          return fail(400, "command_rejected");
        }
        return json({ ok: true, command_id: data }, 202);
      }
    }

    return fail(404, "unknown_action");
  } catch (error) {
    const message = error instanceof Error ? error.message : "request_failed";
    if (message === "too_large") return fail(413, "request_too_large");
    return fail(400, "invalid_request");
  }
});
