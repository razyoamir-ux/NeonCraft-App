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
function cleanText(value: unknown, max: number): string {
  return typeof value === "string" ? value.trim().slice(0, max) : "";
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers });
  if (!db) return fail(503, "backend_environment_missing");

  const action = new URL(req.url).searchParams.get("action") ?? "";

  try {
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
          .select("id,title,description,is_done,due_at,created_at")
          .eq("user_id", user.id).order("created_at", { ascending: false }).limit(100);
        if (error) return fail(503, "tasks_lookup_failed");
        return json({ ok: true, tasks: data ?? [] });
      }
      const { data: inbox, error: inboxError } = await db.from("nexus_app_messages")
        .select("id,sender_id,recipient_id,body,created_at,read_at")
        .eq("recipient_id", user.id).order("created_at", { ascending: false }).limit(50);
      const { data: sent, error: sentError } = await db.from("nexus_app_messages")
        .select("id,sender_id,recipient_id,body,created_at,read_at")
        .eq("sender_id", user.id).order("created_at", { ascending: false }).limit(50);
      if (inboxError || sentError) return fail(503, "messages_lookup_failed");
      await db.from("nexus_app_messages").update({ read_at: new Date().toISOString() })
        .eq("recipient_id", user.id).is("read_at", null);
      const messages = [...(inbox ?? []), ...(sent ?? [])]
        .sort((a, b) => new Date(b.created_at).getTime() - new Date(a.created_at).getTime()).slice(0, 80);
      return json({ ok: true, messages });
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
          if (!title) return fail(400, "task_title_required");
          const { data, error } = await db.from("nexus_tasks")
            .insert({ user_id: user.id, title, description }).select("id,title,description,is_done,due_at,created_at").single();
          if (error) return fail(503, "task_create_failed");
          return json({ ok: true, task: data }, 201);
        }
        const id = cleanText(value.id, 36);
        if (!/^[0-9a-f-]{36}$/i.test(id)) return fail(400, "invalid_task_id");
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
        const { data: profile, error: profileError } = await db.from("nexus_profiles")
          .select("user_id").ilike("minecraft_name", recipientName).maybeSingle();
        if (profileError) return fail(503, "recipient_lookup_failed");
        if (!profile) return fail(404, "recipient_not_linked");
        if (profile.user_id === user.id) return fail(400, "cannot_message_self");
        const { error } = await db.from("nexus_app_messages").insert({
          sender_id: user.id, recipient_id: profile.user_id, body,
        });
        if (error) return fail(503, "message_send_failed");
        return json({ ok: true }, 201);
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
