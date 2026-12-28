package ir.tgmc.nexuscraft.bridge;

import com.google.gson.Gson;
import com.google.gson.JsonObject;
import net.luckperms.api.LuckPerms;
import net.luckperms.api.LuckPermsProvider;
import net.luckperms.api.node.NodeType;
import net.luckperms.api.node.Node;
import net.luckperms.api.node.types.InheritanceNode;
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
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.atomic.AtomicBoolean;

public final class NexusBridgePlugin extends JavaPlugin implements Listener, CommandExecutor {
    private static final Gson GSON = new Gson();
    private final HttpClient http = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(8)).build();
    private final Set<UUID> muted = ConcurrentHashMap.newKeySet();
    private final Set<String> processedCommandIds = ConcurrentHashMap.newKeySet();
    private final Map<UUID, Long> muteExpiry = new ConcurrentHashMap<>();
    private String endpoint;
    private String serverId;
    private String secret;
    private String serverDisplayName;
    private Set<String> allowedActions;
    private long maxMuteSeconds;
    private LuckPerms luckPerms;
    private final AtomicBoolean rankSyncRunning = new AtomicBoolean(false);
    private final AtomicBoolean adminPollRunning = new AtomicBoolean(false);
    private final AtomicBoolean advertiserPollRunning = new AtomicBoolean(false);
    private final AtomicBoolean appMessagePollRunning = new AtomicBoolean(false);
    private final Set<UUID> onlinePlayerUuids = ConcurrentHashMap.newKeySet();
    private ServerFileManager fileManager;

    @Override
    public void onEnable() {
        saveDefaultConfig();
        endpoint = getConfig().getString("endpoint", "").replaceAll("/+$", "");
        serverId = getConfig().getString("server-id", "");
        serverDisplayName = getConfig().getString("display-name", "§1Nexuscraft");
        try { fileManager = new ServerFileManager(getDataFolder().toPath().getParent().getParent()); }
        catch (Exception ex) { getLogger().severe("Server file manager unavailable: " + ex.getClass().getSimpleName()); }
        secret = loadEmbeddedSecret();
        if (secret.isBlank() || secret.startsWith("@NEXUS_BUILD_SECRET@") || secret.startsWith("CHANGE-ME")) {
            secret = getConfig().getString("shared-secret", "");
        }
        allowedActions = new HashSet<>(getConfig().getStringList("allowed-actions"));
        allowedActions.add("broadcast");
        // Console execution is high impact and must be explicitly opted into by the server owner.
        if (getConfig().getBoolean("allow-console-commands", false)) {
            allowedActions.add("console");
        }
        maxMuteSeconds = Math.max(60, getConfig().getLong("max-mute-seconds", 604800));

        if (endpoint.isBlank() || serverId.isBlank() || secret.length() < 32
                || endpoint.contains("YOUR-TRUSTED-BACKEND") || serverId.equals("CHANGE-ME")
                || secret.startsWith("CHANGE-ME")) {
            getLogger().warning("Bridge is NOT connected. Configure endpoint, server-id and a random shared-secret in config.yml.");
        } else {
            getLogger().info("Bridge configured. Waiting for trusted backend connection.");
            startNetworkLoops();
            startRankSync();
        }
        Bukkit.getPluginManager().registerEvents(this, this);
        for (Player online : Bukkit.getOnlinePlayers()) onlinePlayerUuids.add(online.getUniqueId());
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
        Bukkit.getScheduler().runTaskTimerAsynchronously(this, this::pollAdminCommands, 60L, pollTicks);
        Bukkit.getScheduler().runTaskTimerAsynchronously(this, this::pollAppMessages, 70L, pollTicks);
        Bukkit.getScheduler().runTaskTimerAsynchronously(this, this::pollAdvertiser, 80L, Math.max(100L, pollTicks * 3L));
    }


    private void startRankSync() {
        if (!Bukkit.getPluginManager().isPluginEnabled("LuckPerms")) {
            getLogger().warning("LuckPerms is not installed/enabled. Rank synchronization is disabled; other bridge features remain active.");
            return;
        }
        try {
            luckPerms = LuckPermsProvider.get();
        } catch (IllegalStateException ex) {
            getLogger().warning("LuckPerms API is unavailable. Rank synchronization is disabled.");
            return;
        }
        long syncTicks = Math.max(1200, getConfig().getLong("rank-sync-seconds", 60) * 20);
        Bukkit.getScheduler().runTaskTimerAsynchronously(this, this::pollRankSync, 100L, syncTicks);
        getLogger().info("LuckPerms detected. Secure rank synchronization enabled.");
    }

    private void pollRankSync() {
        if (!isConfigured() || luckPerms == null || !rankSyncRunning.compareAndSet(false, true)) return;
        JsonObject payload = new JsonObject();
        payload.addProperty("serverId", serverId);
        payload.addProperty("timestamp", System.currentTimeMillis() / 1000L);
        String body = GSON.toJson(payload);
        HttpRequest request = HttpRequest.newBuilder(URI.create(endpoint + "?action=rank-sync"))
                .timeout(Duration.ofSeconds(15))
                .header("Content-Type", "application/json")
                .header("X-Nexus-Server", serverId)
                .header("X-Nexus-Signature", hmac(body))
                .POST(HttpRequest.BodyPublishers.ofString(body, StandardCharsets.UTF_8))
                .build();

        http.sendAsync(request, HttpResponse.BodyHandlers.ofString())
                .thenCompose(response -> {
                    if (response.statusCode() != 200) {
                        throw new IllegalStateException("rank-sync HTTP " + response.statusCode());
                    }
                    String signature = response.headers().firstValue("X-Nexus-Signature").orElse("");
                    if (!constantTimeEquals(hmac(response.body()), signature)) {
                        throw new IllegalStateException("rank-sync signature invalid");
                    }
                    JsonObject root = JsonParser.parseString(response.body()).getAsJsonObject();
                    return applyRankSnapshot(root);
                })
                .whenComplete((ignored, error) -> {
                    rankSyncRunning.set(false);
                    if (error != null) {
                        getLogger().warning("LuckPerms rank sync failed: " + error.getClass().getSimpleName());
                    }
                });
    }

    private CompletableFuture<Void> applyRankSnapshot(JsonObject root) {
        if (!root.has("groups") || !root.get("groups").isJsonArray()
                || !root.has("players") || !root.get("players").isJsonArray()) {
            return CompletableFuture.failedFuture(new IllegalArgumentException("Invalid rank snapshot"));
        }

        Set<String> managedGroups = new HashSet<>();
        for (var item : root.getAsJsonArray("groups")) {
            if (!item.isJsonPrimitive()) continue;
            String group = item.getAsString().toLowerCase(Locale.ROOT);
            if (group.matches("nexus_[a-z0-9_]{2,40}")) managedGroups.add(group);
        }

        List<CompletableFuture<?>> groupTasks = new ArrayList<>();
        for (String groupName : managedGroups) {
            CompletableFuture<?> task = luckPerms.getGroupManager().loadGroup(groupName)
                    .thenCompose(existing -> existing.isPresent()
                            ? CompletableFuture.completedFuture(existing.get())
                            : luckPerms.getGroupManager().createAndLoadGroup(groupName))
                    .thenAccept(group -> { });
            groupTasks.add(task);
        }

        return CompletableFuture.allOf(groupTasks.toArray(CompletableFuture[]::new))
                .thenCompose(ignored -> {
                    List<CompletableFuture<Void>> userTasks = new ArrayList<>();
                    for (var playerElement : root.getAsJsonArray("players")) {
                        if (!playerElement.isJsonObject()) continue;
                        JsonObject player = playerElement.getAsJsonObject();
                        UUID uuid;
                        try {
                            uuid = UUID.fromString(string(player, "uuid"));
                        } catch (IllegalArgumentException ex) {
                            continue;
                        }

                        Set<String> desiredGroups = new HashSet<>();
                        if (player.has("groups") && player.get("groups").isJsonArray()) {
                            for (var groupElement : player.getAsJsonArray("groups")) {
                                if (!groupElement.isJsonPrimitive()) continue;
                                String group = groupElement.getAsString().toLowerCase(Locale.ROOT);
                                if (managedGroups.contains(group)) desiredGroups.add(group);
                            }
                        }

                        userTasks.add(luckPerms.getUserManager().modifyUser(uuid, user -> {
                            // Only the reserved nexus_* groups are managed by this bridge.
                            user.data().clear(NodeType.INHERITANCE.predicate(node ->
                                    managedGroups.contains(node.getGroupName())));
                            for (String group : desiredGroups) {
                                user.data().add(InheritanceNode.builder(group).build());
                            }
                        }));
                    }
                    return CompletableFuture.allOf(userTasks.toArray(CompletableFuture[]::new));
                })
                .thenRun(() -> getLogger().fine("LuckPerms rank snapshot applied."));
    }

    private JsonObject snapshot() {
        JsonObject root = new JsonObject();
        root.addProperty("serverId", serverId);
        root.addProperty("serverName", serverDisplayName);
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


    private void pollAdvertiser() {
        if (!isConfigured() || !advertiserPollRunning.compareAndSet(false, true)) return;
        JsonObject payload = new JsonObject();
        payload.addProperty("serverId", serverId);
        payload.addProperty("timestamp", System.currentTimeMillis() / 1000L);
        String body = GSON.toJson(payload);
        HttpRequest request = HttpRequest.newBuilder(URI.create(endpoint + "?action=advertiser-poll"))
                .timeout(Duration.ofSeconds(12)).header("Content-Type", "application/json")
                .header("X-Nexus-Server", serverId).header("X-Nexus-Signature", hmac(body))
                .POST(HttpRequest.BodyPublishers.ofString(body, StandardCharsets.UTF_8)).build();
        http.sendAsync(request, HttpResponse.BodyHandlers.ofString()).thenAccept(response -> {
            if (response.statusCode() != 200) return;
            String signature = response.headers().firstValue("X-Nexus-Signature").orElse("");
            if (!constantTimeEquals(hmac(response.body()), signature)) {
                getLogger().warning("Rejected unsigned advertiser response."); return;
            }
            JsonObject root = JsonParser.parseString(response.body()).getAsJsonObject();
            if (!root.has("advertisement") || root.get("advertisement").isJsonNull()) return;
            JsonObject ad = root.getAsJsonObject("advertisement");
            String messageId = string(ad, "message_id"), messageText = string(ad, "message_text");
            if (messageText.isBlank()) return;
            Bukkit.getScheduler().runTask(this, () -> {
                boolean success = false; String detail = "";
                try { Bukkit.broadcastMessage(ChatColor.translateAlternateColorCodes('&', messageText)); success = true; }
                catch (Exception ex) { detail = ex.getClass().getSimpleName(); getLogger().warning("Advertiser broadcast failed: " + detail); }
                JsonObject log = new JsonObject();
                log.addProperty("serverId", serverId); log.addProperty("timestamp", System.currentTimeMillis() / 1000L);
                log.addProperty("messageId", messageId); log.addProperty("messageText", messageText);
                log.addProperty("success", success); log.addProperty("detail", detail);
                postSigned("advertiser-log", log);
                if (success) getLogger().info("Scheduled server advertisement sent.");
            });
        }).exceptionally(ex -> { getLogger().warning("Advertiser poll failed: " + ex.getClass().getSimpleName()); return null; })
          .whenComplete((ignored, error) -> advertiserPollRunning.set(false));
    }

    private void pollAppMessages() {
        if (!isConfigured() || !appMessagePollRunning.compareAndSet(false, true)) return;
        if (onlinePlayerUuids.isEmpty()) { appMessagePollRunning.set(false); return; }
        JsonObject payload = new JsonObject();
        payload.addProperty("serverId", serverId);
        payload.addProperty("timestamp", System.currentTimeMillis() / 1000L);
        var onlineIds = new com.google.gson.JsonArray();
        for (UUID id : onlinePlayerUuids) onlineIds.add(id.toString());
        payload.add("onlineUuids", onlineIds);
        String body = GSON.toJson(payload);
        HttpRequest request = HttpRequest.newBuilder(URI.create(endpoint + "?action=app-message-poll"))
                .timeout(Duration.ofSeconds(12)).header("Content-Type", "application/json")
                .header("X-Nexus-Server", serverId).header("X-Nexus-Signature", hmac(body))
                .POST(HttpRequest.BodyPublishers.ofString(body, StandardCharsets.UTF_8)).build();
        http.sendAsync(request, HttpResponse.BodyHandlers.ofString()).thenAccept(response -> {
            if (response.statusCode() != 200) return;
            String signature = response.headers().firstValue("X-Nexus-Signature").orElse("");
            if (!constantTimeEquals(hmac(response.body()), signature)) {
                getLogger().warning("Rejected unsigned private-message queue response."); return;
            }
            JsonObject root = JsonParser.parseString(response.body()).getAsJsonObject();
            if (!root.has("messages") || !root.get("messages").isJsonArray()) return;
            for (var item : root.getAsJsonArray("messages")) {
                if (!item.isJsonObject()) continue;
                JsonObject message = item.getAsJsonObject();
                String queueId = string(message, "id"), senderName = string(message, "sender_name"), text = string(message, "body");
                UUID recipientId;
                try { recipientId = UUID.fromString(string(message, "recipient_uuid")); }
                catch (IllegalArgumentException ex) { continue; }
                if (queueId.isBlank() || text.isBlank()) continue;
                Bukkit.getScheduler().runTask(this, () -> {
                    Player recipient = Bukkit.getPlayer(recipientId);
                    boolean delivered = recipient != null && recipient.isOnline();
                    String error = "";
                    if (delivered) recipient.sendMessage(ChatColor.DARK_GRAY + "[" + ChatColor.AQUA + "Nexus" +
                        ChatColor.DARK_GRAY + "] " + ChatColor.GRAY + senderName + ChatColor.WHITE + ": " + text);
                    else error = "recipient_offline_before_delivery";
                    JsonObject completion = new JsonObject();
                    completion.addProperty("serverId", serverId);
                    completion.addProperty("timestamp", System.currentTimeMillis() / 1000L);
                    completion.addProperty("queueId", queueId);
                    completion.addProperty("success", delivered);
                    completion.addProperty("error", error);
                    postSigned("app-message-complete", completion);
                });
            }
        }).exceptionally(ex -> {
            getLogger().warning("Private-message poll failed: " + ex.getClass().getSimpleName()); return null;
        }).whenComplete((ignored, error) -> appMessagePollRunning.set(false));
    }

    private void pollAdminCommands() {
        if (!isConfigured() || !adminPollRunning.compareAndSet(false, true)) return;
        JsonObject payload = new JsonObject();
        payload.addProperty("serverId", serverId);
        payload.addProperty("timestamp", System.currentTimeMillis() / 1000L);
        String body = GSON.toJson(payload);
        HttpRequest request = HttpRequest.newBuilder(URI.create(endpoint + "?action=admin-poll"))
                .timeout(Duration.ofSeconds(12))
                .header("Content-Type", "application/json")
                .header("X-Nexus-Server", serverId)
                .header("X-Nexus-Signature", hmac(body))
                .POST(HttpRequest.BodyPublishers.ofString(body, StandardCharsets.UTF_8)).build();
        http.sendAsync(request, HttpResponse.BodyHandlers.ofString()).thenAccept(response -> {
            if (response.statusCode() != 200) return;
            String signature = response.headers().firstValue("X-Nexus-Signature").orElse("");
            if (!constantTimeEquals(hmac(response.body()), signature)) {
                getLogger().warning("Rejected unsigned owner-admin queue response.");
                return;
            }
            JsonObject root = JsonParser.parseString(response.body()).getAsJsonObject();
            if (!root.has("commands") || !root.get("commands").isJsonArray()) return;
            for (var item : root.getAsJsonArray("commands")) {
                if (!item.isJsonObject()) continue;
                JsonObject command = item.getAsJsonObject();
                String id = string(command, "id");
                if (id.isBlank() || !processedCommandIds.add("admin:" + id)) continue;
                Bukkit.getScheduler().runTask(this, () -> {
                    JsonObject result = new JsonObject();
                    boolean success = executeAdminCommand(command, result);
                    JsonObject completion = new JsonObject();
                    completion.addProperty("serverId", serverId);
                    completion.addProperty("timestamp", System.currentTimeMillis() / 1000L);
                    completion.addProperty("commandId", id);
                    completion.addProperty("success", success);
                    completion.add("result", result);
                    postSigned("admin-complete", completion);
                });
            }
        }).exceptionally(ex -> {
            getLogger().warning("Owner-admin poll failed: " + ex.getClass().getSimpleName());
            return null;
        }).whenComplete((ignored, error) -> adminPollRunning.set(false));
    }

    private boolean executeAdminCommand(JsonObject command, JsonObject result) {
        String operation = string(command, "operation");
        JsonObject payload = command.has("payload") && command.get("payload").isJsonObject()
                ? command.getAsJsonObject("payload") : new JsonObject();
        try {
            switch (operation) {
                case "file_list" -> {
                    if (fileManager == null) throw new IllegalStateException("file_manager_unavailable");
                    result.add("data", fileManager.list(string(payload, "path")));
                }
                case "file_read" -> {
                    if (fileManager == null) throw new IllegalStateException("file_manager_unavailable");
                    result.add("data", fileManager.read(string(payload, "path")));
                }
                case "file_write" -> {
                    if (fileManager == null) throw new IllegalStateException("file_manager_unavailable");
                    result.add("data", fileManager.write(string(payload, "path"), string(payload, "content")));
                }
                case "file_delete" -> {
                    if (fileManager == null) throw new IllegalStateException("file_manager_unavailable");
                    result.add("data", fileManager.delete(string(payload, "path")));
                }
                case "permission_toggle" -> {
                    if (luckPerms == null) throw new IllegalStateException("luckperms_unavailable");
                    String groupName = string(payload, "group").toLowerCase(Locale.ROOT);
                    String permission = string(payload, "permission").toLowerCase(Locale.ROOT);
                    if (!groupName.matches("nexus_[a-z0-9_]{2,40}")
                            || !permission.matches("[a-z0-9_.-]{1,120}") || !payload.has("enabled")) {
                        throw new IllegalArgumentException("invalid_permission_request");
                    }
                    boolean enabled = payload.get("enabled").getAsBoolean();
                    var optional = luckPerms.getGroupManager().loadGroup(groupName).join();
                    var group = optional.isPresent() ? optional.get()
                            : luckPerms.getGroupManager().createAndLoadGroup(groupName).join();
                    group.data().clear(NodeType.PERMISSION.predicate(node -> node.getKey().equals(permission)));
                    group.data().add(Node.builder(permission).value(enabled).build());
                    luckPerms.getGroupManager().saveGroup(group).join();
                    result.addProperty("group", groupName);
                    result.addProperty("permission", permission);
                    result.addProperty("enabled", enabled);
                }
                default -> throw new IllegalArgumentException("unsupported_admin_operation");
            }
            result.addProperty("ok", true);
            return true;
        } catch (Exception ex) {
            result.addProperty("ok", false);
            result.addProperty("error", ex.getMessage() == null ? ex.getClass().getSimpleName() : ex.getMessage());
            getLogger().warning("Owner admin operation failed: " + operation + " (" + ex.getClass().getSimpleName() + ")");
            return false;
        }
    }

    private boolean executeCommand(JsonObject cmd) {
        String action = string(cmd, "type").toLowerCase(Locale.ROOT);
        String playerName = string(cmd, "player");
        String reason = string(cmd, "reason");
        if (!allowedActions.contains(action) || playerName.isBlank() || playerName.length() > 16) return false;
        if (action.equals("console")) {
            if (reason.isBlank() || reason.length() > 200 || reason.contains("\\n") || reason.contains("\\r") || reason.contains(";")) return false;
            String commandLine = reason.startsWith("/") ? reason.substring(1) : reason;
            if (commandLine.isBlank()) return false;
            boolean dispatched = Bukkit.dispatchCommand(Bukkit.getConsoleSender(), commandLine);
            getLogger().warning("Owner console command dispatched through NexusBridge.");
            return dispatched;
        }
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
        onlinePlayerUuids.add(player.getUniqueId());
        event.setJoinMessage(ChatColor.GREEN + "+ " + ChatColor.WHITE + player.getName() + ChatColor.GRAY + " وارد سرور شد.");
        sendEvent("player_join", player);
    }

    @EventHandler
    public void onQuit(PlayerQuitEvent event) {
        Player player = event.getPlayer();
        onlinePlayerUuids.remove(player.getUniqueId());
        event.setQuitMessage(ChatColor.RED + "- " + ChatColor.WHITE + player.getName() + ChatColor.GRAY + " از سرور خارج شد.");
        sendEvent("player_quit", player);
    }

    @Override
    public boolean onCommand(CommandSender sender, Command command, String label, String[] args) {
        if (!(sender instanceof Player player)) {
            sender.sendMessage("This command is available to players in-game.");
            return true;
        }
        if (args.length == 2 && args[0].equalsIgnoreCase("link")
                && args[1].matches("[A-Za-z0-9]{8,12}")) {
            sendLinkCode(player, args[1].toUpperCase(Locale.ROOT));
            return true;
        }
        if (args.length == 3 && args[0].equalsIgnoreCase("friend")
                && args[1].equalsIgnoreCase("add")) {
            if (!args[2].matches("[A-Za-z0-9_]{3,16}")) {
                player.sendMessage(ChatColor.RED + "نام بازیکن معتبر نیست.");
                return true;
            }
            sendSocialAction(player, "friend-request", args[2], "");
            return true;
        }
        if (args.length >= 3 && args[0].equalsIgnoreCase("msg")) {
            if (!args[1].matches("[A-Za-z0-9_]{3,16}")) {
                player.sendMessage(ChatColor.RED + "نام بازیکن معتبر نیست.");
                return true;
            }
            String message = String.join(" ", java.util.Arrays.copyOfRange(args, 2, args.length));
            if (message.length() > 1000) {
                player.sendMessage(ChatColor.RED + "پیام بیش از حد طولانی است.");
                return true;
            }
            sendSocialAction(player, "player-message", args[1], message);
            return true;
        }
        player.sendMessage(ChatColor.YELLOW + "دستورها: /nexus link CODE | /nexus friend add PLAYER | /nexus msg PLAYER MESSAGE");
        return true;
    }

    private void sendSocialAction(Player player, String action, String target, String message) {
        if (!isConfigured()) {
            player.sendMessage(ChatColor.RED + "اتصال NexusBridge هنوز برقرار نیست.");
            return;
        }
        JsonObject payload = new JsonObject();
        payload.addProperty("serverId", serverId);
        payload.addProperty("timestamp", System.currentTimeMillis() / 1000L);
        payload.addProperty("uuid", player.getUniqueId().toString());
        payload.addProperty("player", player.getName());
        payload.addProperty("target", target);
        if (!message.isBlank()) payload.addProperty("message", message);
        String body = GSON.toJson(payload);
        HttpRequest request = HttpRequest.newBuilder(URI.create(endpoint + "?action=" + action))
                .timeout(Duration.ofSeconds(12))
                .header("Content-Type", "application/json")
                .header("X-Nexus-Server", serverId)
                .header("X-Nexus-Signature", hmac(body))
                .POST(HttpRequest.BodyPublishers.ofString(body, StandardCharsets.UTF_8))
                .build();
        http.sendAsync(request, HttpResponse.BodyHandlers.ofString())
                .thenAccept(response -> {
                    boolean success = false;
                    String error = "";
                    try {
                        JsonObject result = JsonParser.parseString(response.body()).getAsJsonObject();
                        success = response.statusCode() >= 200 && response.statusCode() < 300
                                && result.has("ok") && result.get("ok").getAsBoolean();
                        if (!success && result.has("error")) error = result.get("error").getAsString();
                    } catch (Exception ignored) { }
                    final boolean completed = success;
                    final String failure = error;
                    Bukkit.getScheduler().runTask(this, () -> {
                        if (completed) {
                            player.sendMessage(ChatColor.GREEN + (action.equals("friend-request")
                                    ? "درخواست دوستی ارسال شد." : "پیام خصوصی ارسال شد."));
                        } else {
                            String detail = switch (failure) {
                                case "target_not_linked" -> "این بازیکن هنوز حسابش را به برنامه وصل نکرده است.";
                                case "friend_request_exists" -> "درخواست دوستی قبلاً ثبت شده است.";
                                case "sender_not_linked" -> "ابتدا حساب خودت را از داخل برنامه لینک کن.";
                                default -> "عملیات انجام نشد؛ اتصال یا اطلاعات را بررسی کن.";
                            };
                            player.sendMessage(ChatColor.RED + detail);
                        }
                    });
                })
                .exceptionally(ex -> {
                    Bukkit.getScheduler().runTask(this, () -> player.sendMessage(ChatColor.RED + "ارتباط با Nexus Craft برقرار نشد."));
                    return null;
                });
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
