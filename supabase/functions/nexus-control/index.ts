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
const PUBLIC_PLAYER_LIST = Deno.env.get("NEXUS_PUBLIC_PLAYER_LIST") === "true";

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
        .select("server_id,is_online,online_players,max_players,minecraft_version,motd,player_names,updated_at")
        .eq("server_id", SERVER_ID).maybeSingle();
      if (error) return fail(503, "status_unavailable");
      if (!data) return json({ ok: true, server: { server_id: SERVER_ID, is_online: false, online_players: 0, max_players: 0, player_names: [] } });
      const fresh = Date.now() - new Date(data.updated_at).getTime() <= 120_000;
      return json({ ok: true, server: { ...data, is_online: data.is_online && fresh } });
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

      if (action === "command") {
        const user = await requireUser(req);
        if (!user) return fail(401, "authentication_required");
        const commandType = cleanText(value.type, 16).toLowerCase();
        const player = cleanText(value.player, 16);
        const reason = cleanText(value.reason, 200);
        const duration = value.durationSeconds == null ? null : Number(value.durationSeconds);
        if (!["kick", "ban", "pardon", "mute", "unmute"].includes(commandType)
            || !/^[A-Za-z0-9_]{3,16}$/.test(player)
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
