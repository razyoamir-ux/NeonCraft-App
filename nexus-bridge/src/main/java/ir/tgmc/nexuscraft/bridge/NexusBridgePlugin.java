package ir.tgmc.nexuscraft.bridge;

import com.google.gson.Gson;
import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import org.bukkit.BanList;
import org.bukkit.ChatColor;
import org.bukkit.command.Command;
import org.bukkit.command.CommandExecutor;
import org.bukkit.command.CommandSender;
import org.bukkit.Bukkit;
import org.bukkit.OfflinePlayer;
import org.bukkit.entity.Player;
import org.bukkit.event.EventHandler;
import org.bukkit.event.Listener;
import io.papermc.paper.event.player.AsyncChatEvent;
import org.bukkit.event.player.PlayerJoinEvent;
import org.bukkit.event.player.PlayerQuitEvent;
import org.bukkit.plugin.java.JavaPlugin;

import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.ArrayList;
import java.util.Base64;
import java.util.Date;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;

public final class NexusBridgePlugin extends JavaPlugin implements Listener, CommandExecutor {
    private static final Gson GSON = new Gson();
    private final HttpClient http = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(8)).build();
    private final Set<UUID> muted = ConcurrentHashMap.newKeySet();
    private final Set<String> processedCommandIds = ConcurrentHashMap.newKeySet();
    private final Map<UUID, Long> muteExpiry = new ConcurrentHashMap<>();
    private String endpoint;
    private String serverId;
    private String secret;
    private Set<String> allowedActions;
    private long maxMuteSeconds;

    @Override
    public void onEnable() {
        saveDefaultConfig();
        endpoint = getConfig().getString("endpoint", "").replaceAll("/+$", "");
        serverId = getConfig().getString("server-id", "");
        secret = loadEmbeddedSecret();
        if (secret.isBlank() || secret.startsWith("@NEXUS_BUILD_SECRET@") || secret.startsWith("CHANGE-ME")) {
            secret = getConfig().getString("shared-secret", "");
        }
        allowedActions = new HashSet<>(getConfig().getStringList("allowed-actions"));
        allowedActions.add("broadcast");
        maxMuteSeconds = Math.max(60, getConfig().getLong("max-mute-seconds", 604800));

        if (endpoint.isBlank() || serverId.isBlank() || secret.length() < 32
                || endpoint.contains("YOUR-TRUSTED-BACKEND") || serverId.equals("CHANGE-ME")
                || secret.startsWith("CHANGE-ME")) {
            getLogger().warning("Bridge is NOT connected. Configure endpoint, server-id and a random shared-secret in config.yml.");
        } else {
            getLogger().info("Bridge configured. Waiting for trusted backend connection.");
            startNetworkLoops();
        }
        Bukkit.getPluginManager().registerEvents(this, this);
        if (getCommand("nexus") != null) getCommand("nexus").setExecutor(this);
        getLogger().info("NexusBridge enabled.");
    }

    @Override
    public void onDisable() {
        muted.clear();
        muteExpiry.clear();
    }

    private void startNetworkLoops() {
        long heartbeatTicks = Math.max(20, getConfig().getLong("heartbeat-seconds", 30) * 20);
        long pollTicks = Math.max(20, getConfig().getLong("command-poll-seconds", 3) * 20);
        Bukkit.getScheduler().runTaskTimer(this, this::sendHeartbeat, 20L, heartbeatTicks);
        Bukkit.getScheduler().runTaskTimerAsynchronously(this, this::pollCommands, 40L, pollTicks);
    }

    private JsonObject snapshot() {
        JsonObject root = new JsonObject();
        root.addProperty("serverId", serverId);
        root.addProperty("online", true);
        root.addProperty("onlinePlayers", Bukkit.getOnlinePlayers().size());
        root.addProperty("maxPlayers", Bukkit.getMaxPlayers());
        root.addProperty("version", Bukkit.getMinecraftVersion());
        root.addProperty("motd", Bukkit.getMotd());
        var players = new com.google.gson.JsonArray();
        for (Player p : Bukkit.getOnlinePlayers()) {
            JsonObject item = new JsonObject();
            item.addProperty("uuid", p.getUniqueId().toString());
            item.addProperty("name", p.getName());
            item.addProperty("world", p.getWorld().getName());
            players.add(item);
        }
        root.add("players", players);
        root.addProperty("timestamp", System.currentTimeMillis() / 1000L);
        return root;
    }

    private void sendHeartbeat() {
        postSigned("heartbeat", snapshot());
    }

    private void sendEvent(String type, Player player) {
        JsonObject event = new JsonObject();
        event.addProperty("serverId", serverId);
        event.addProperty("event", type);
        event.addProperty("uuid", player.getUniqueId().toString());
        event.addProperty("player", player.getName());
        event.addProperty("timestamp", System.currentTimeMillis() / 1000L);
        postSigned("events", event);
    }

    private void postSigned(String action, JsonObject payload) {
        if (!isConfigured()) return;
        String body = GSON.toJson(payload);
        HttpRequest request = HttpRequest.newBuilder(URI.create(endpoint + "?action=" + action))
                .timeout(Duration.ofSeconds(12))
                .header("Content-Type", "application/json")
                .header("X-Nexus-Server", serverId)
                .header("X-Nexus-Signature", hmac(body))
                .POST(HttpRequest.BodyPublishers.ofString(body, StandardCharsets.UTF_8))
                .build();
        http.sendAsync(request, HttpResponse.BodyHandlers.ofString())
                .thenAccept(r -> { if (r.statusCode() < 200 || r.statusCode() >= 300) getLogger().warning("Backend returned HTTP " + r.statusCode() + " for action=" + action); })
                .exceptionally(ex -> { getLogger().warning("Backend request failed: " + ex.getClass().getSimpleName()); return null; });
    }

    private void pollCommands() {
        if (!isConfigured()) return;
        JsonObject payload = new JsonObject();
        payload.addProperty("serverId", serverId);
        payload.addProperty("timestamp", System.currentTimeMillis() / 1000L);
        String body = GSON.toJson(payload);
        HttpRequest request = HttpRequest.newBuilder(URI.create(endpoint + "?action=poll"))
                .timeout(Duration.ofSeconds(12))
                .header("Content-Type", "application/json")
                .header("X-Nexus-Server", serverId)
                .header("X-Nexus-Signature", hmac(body))
                .POST(HttpRequest.BodyPublishers.ofString(body, StandardCharsets.UTF_8))
                .build();
        http.sendAsync(request, HttpResponse.BodyHandlers.ofString())
                .thenAccept(response -> {
                    if (response.statusCode() != 200) return;
                    String signature = response.headers().firstValue("X-Nexus-Signature").orElse("");
                    if (!constantTimeEquals(hmac(response.body()), signature)) {
                        getLogger().warning("Rejected unsigned/invalid command response.");
                        return;
                    }
                    try {
                        JsonObject root = JsonParser.parseString(response.body()).getAsJsonObject();
                        if (!root.has("commands") || !root.get("commands").isJsonArray()) return;
                        for (var element : root.getAsJsonArray("commands")) {
                            if (element.isJsonObject()) {
                                JsonObject command = element.getAsJsonObject();
                                String commandId = string(command, "id");
                                if (commandId.isBlank() || !processedCommandIds.add(commandId)) continue;
                                Bukkit.getScheduler().runTask(this, () -> {
                                    boolean success = executeCommand(command);
                                    JsonObject completion = new JsonObject();
                                    completion.addProperty("serverId", serverId);
                                    completion.addProperty("timestamp", System.currentTimeMillis() / 1000L);
                                    completion.addProperty("commandId", commandId);
                                    completion.addProperty("success", success);
                                    postSigned("complete", completion);
                                });
                            }
                        }
                    } catch (Exception ex) {
                        getLogger().warning("Could not parse backend command response.");
                    }
                })
                .exceptionally(ex -> { getLogger().warning("Command poll failed: " + ex.getClass().getSimpleName()); return null; });
    }

    private boolean executeCommand(JsonObject cmd) {
        String action = string(cmd, "type").toLowerCase(Locale.ROOT);
        String playerName = string(cmd, "player");
        String reason = string(cmd, "reason");
        if (!allowedActions.contains(action) || playerName.isBlank() || playerName.length() > 16) return false;
        Player online = Bukkit.getPlayerExact(playerName);
        OfflinePlayer offline = Bukkit.getOfflinePlayer(playerName);
        boolean success;
        switch (action) {
            case "kick" -> {
                if (online == null) return false;
                online.kickPlayer(reason.isBlank() ? "Removed by server staff." : reason);
                success = true;
            }
            case "ban" -> {
                Bukkit.getBanList(BanList.Type.NAME).addBan(playerName,
                        reason.isBlank() ? "Banned by server staff." : reason, null, "NexusBridge");
                success = true;
            }
            case "pardon" -> {
                Bukkit.getBanList(BanList.Type.NAME).pardon(playerName);
                success = true;
            }
            case "mute" -> {
                if (online == null) return false;
                long seconds = Math.max(60, Math.min(maxMuteSeconds, number(cmd, "durationSeconds", 3600)));
                muted.add(online.getUniqueId());
                muteExpiry.put(online.getUniqueId(), System.currentTimeMillis() + seconds * 1000L);
                success = true;
            }
            case "unmute" -> {
                UUID id = online != null ? online.getUniqueId() : offline.getUniqueId();
                muted.remove(id);
                muteExpiry.remove(id);
                success = true;
            }
            case "broadcast" -> {
                if (reason.isBlank() || reason.length() > 200) return false;
                Bukkit.broadcastMessage(ChatColor.AQUA + "[Nexus] " + ChatColor.WHITE + reason);
                success = true;
            }
            default -> { return false; }
        }
        getLogger().info("Executed authorized backend action: " + action + " for " + playerName);
        return success;
    }

    @EventHandler
    public void onJoin(PlayerJoinEvent event) {
        Player player = event.getPlayer();
        event.setJoinMessage(ChatColor.GREEN + "+ " + ChatColor.WHITE + player.getName() + ChatColor.GRAY + " وارد سرور شد.");
        sendEvent("player_join", player);
    }

    @EventHandler
    public void onQuit(PlayerQuitEvent event) {
        Player player = event.getPlayer();
        event.setQuitMessage(ChatColor.RED + "- " + ChatColor.WHITE + player.getName() + ChatColor.GRAY + " از سرور خارج شد.");
        sendEvent("player_quit", player);
    }

    @Override
    public boolean onCommand(CommandSender sender, Command command, String label, String[] args) {
        if (!(sender instanceof Player player)) {
            sender.sendMessage("This command is available to players in-game.");
            return true;
        }
        if (args.length != 2 || !args[0].equalsIgnoreCase("link")
                || !args[1].matches("[A-Za-z0-9]{8,12}")) {
            player.sendMessage(ChatColor.YELLOW + "روش اتصال: /nexus link CODE");
            return true;
        }
        sendLinkCode(player, args[1].toUpperCase(Locale.ROOT));
        return true;
    }

    private void sendLinkCode(Player player, String code) {
        if (!isConfigured()) {
            player.sendMessage(ChatColor.RED + "اتصال NexusBridge هنوز برقرار نیست.");
            return;
        }
        JsonObject payload = new JsonObject();
        payload.addProperty("serverId", serverId);
        payload.addProperty("timestamp", System.currentTimeMillis() / 1000L);
        payload.addProperty("code", code);
        payload.addProperty("player", player.getName());
        payload.addProperty("uuid", player.getUniqueId().toString());
        String body = GSON.toJson(payload);
        HttpRequest request = HttpRequest.newBuilder(URI.create(endpoint + "?action=link"))
                .timeout(Duration.ofSeconds(12))
                .header("Content-Type", "application/json")
                .header("X-Nexus-Server", serverId)
                .header("X-Nexus-Signature", hmac(body))
                .POST(HttpRequest.BodyPublishers.ofString(body, StandardCharsets.UTF_8))
                .build();
        http.sendAsync(request, HttpResponse.BodyHandlers.ofString())
                .thenAccept(response -> {
                    boolean linked = false;
                    try {
                        JsonObject result = JsonParser.parseString(response.body()).getAsJsonObject();
                        linked = response.statusCode() == 200 && result.has("linked") && result.get("linked").getAsBoolean();
                    } catch (Exception ignored) { }
                    final boolean success = linked;
                    Bukkit.getScheduler().runTask(this, () -> player.sendMessage(success
                            ? ChatColor.GREEN + "حساب ماینکرفتت با موفقیت به Nexus Craft متصل شد!"
                            : ChatColor.RED + "کد نامعتبر یا منقضی شده است. از اپ کد تازه بگیر."));
                })
                .exceptionally(ex -> {
                    Bukkit.getScheduler().runTask(this, () -> player.sendMessage(ChatColor.RED + "ارتباط با Nexus Craft برقرار نشد."));
                    return null;
                });
    }

    @EventHandler
    public void onChat(AsyncChatEvent event) {
        UUID id = event.getPlayer().getUniqueId();
        if (!muted.contains(id)) return;
        Long until = muteExpiry.get(id);
        if (until == null || until <= System.currentTimeMillis()) {
            muted.remove(id);
            muteExpiry.remove(id);
            return;
        }
        event.setCancelled(true);
        event.getPlayer().sendMessage("§cYou are muted on this server.");
    }

    private String loadEmbeddedSecret() {
        try (var input = getResource("bridge-secret.txt")) {
            if (input == null) return "";
            return new String(input.readAllBytes(), StandardCharsets.UTF_8).trim();
        } catch (Exception ex) {
            getLogger().warning("Could not read the build-injected bridge secret.");
            return "";
        }
    }

    private boolean isConfigured() {
        return endpoint.startsWith("https://") && !serverId.isBlank() && secret.length() >= 32;
    }

    private String hmac(String value) {
        try {
            Mac mac = Mac.getInstance("HmacSHA256");
            mac.init(new SecretKeySpec(secret.getBytes(StandardCharsets.UTF_8), "HmacSHA256"));
            byte[] digest = mac.doFinal(value.getBytes(StandardCharsets.UTF_8));
            return Base64.getEncoder().encodeToString(digest);
        } catch (Exception ex) { throw new IllegalStateException("Could not sign bridge request", ex); }
    }

    private boolean constantTimeEquals(String a, String b) {
        return java.security.MessageDigest.isEqual(a.getBytes(StandardCharsets.UTF_8), b.getBytes(StandardCharsets.UTF_8));
    }

    private String string(JsonObject obj, String key) {
        return obj.has(key) && !obj.get(key).isJsonNull() ? obj.get(key).getAsString() : "";
    }

    private long number(JsonObject obj, String key, long fallback) {
        try { return obj.has(key) ? obj.get(key).getAsLong() : fallback; }
        catch (Exception ignored) { return fallback; }
    }
}
