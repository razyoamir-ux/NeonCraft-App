package ir.tgmc.nexuscraft.bridge;

import com.google.gson.JsonArray;
import com.google.gson.JsonObject;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.time.Instant;
import java.time.format.DateTimeFormatter;
import java.util.Comparator;
import java.util.stream.Stream;

/**
 * Sandboxed server-root file operations for owner-approved requests.
 * Symlinks are never followed; writes create a timestamped backup first.
 */
final class ServerFileManager {
    private static final long MAX_READ_BYTES = 512 * 1024;
    private static final long MAX_WRITE_BYTES = 512 * 1024;
    private final Path root;
    private final Path backupRoot;

    ServerFileManager(Path serverRoot) throws IOException {
        this.root = serverRoot.toRealPath(LinkOption.NOFOLLOW_LINKS);
        Path plugins = root.resolve("plugins");
        if (Files.isSymbolicLink(plugins)) throw new IOException("plugins_directory_symlink_not_allowed");
        Path bridgeData = plugins.resolve("NexusBridge");
        if (Files.isSymbolicLink(bridgeData)) throw new IOException("bridge_data_symlink_not_allowed");
        this.backupRoot = bridgeData.resolve("backups").normalize();
        Files.createDirectories(backupRoot);
    }

    JsonObject list(String relative) throws IOException {
        Path dir = resolve(relative);
        if (!Files.isDirectory(dir, LinkOption.NOFOLLOW_LINKS)) throw new IOException("not_a_directory");
        JsonObject out = new JsonObject();
        out.addProperty("path", display(dir));
        JsonArray entries = new JsonArray();
        try (Stream<Path> stream = Files.list(dir)) {
            for (Path item : stream.sorted(Comparator.comparing(p -> p.getFileName().toString().toLowerCase())).limit(300).toList()) {
                if (Files.isSymbolicLink(item)) continue;
                JsonObject row = new JsonObject();
                row.addProperty("name", item.getFileName().toString());
                row.addProperty("directory", Files.isDirectory(item, LinkOption.NOFOLLOW_LINKS));
                row.addProperty("size", Files.isRegularFile(item, LinkOption.NOFOLLOW_LINKS) ? Files.size(item) : 0L);
                entries.add(row);
            }
        }
        out.add("entries", entries);
        return out;
    }

    JsonObject read(String relative) throws IOException {
        Path file = resolve(relative);
        if (!Files.isRegularFile(file, LinkOption.NOFOLLOW_LINKS)) throw new IOException("not_a_file");
        long size = Files.size(file);
        if (size > MAX_READ_BYTES) throw new IOException("file_too_large");
        String text = Files.readString(file, StandardCharsets.UTF_8);
        JsonObject out = new JsonObject();
        out.addProperty("path", display(file));
        out.addProperty("content", text);
        out.addProperty("size", size);
        return out;
    }

    JsonObject write(String relative, String content) throws IOException {
        if (content == null || content.getBytes(StandardCharsets.UTF_8).length > MAX_WRITE_BYTES) throw new IOException("content_too_large");
        Path file = resolve(relative);
        if (Files.exists(file, LinkOption.NOFOLLOW_LINKS)) {
            if (!Files.isRegularFile(file, LinkOption.NOFOLLOW_LINKS)) throw new IOException("not_a_file");
            if (Files.size(file) > MAX_READ_BYTES) throw new IOException("existing_file_too_large_to_backup");
            Path backup = backupPath(file);
            Files.createDirectories(backup.getParent());
            Files.copy(file, backup, StandardCopyOption.REPLACE_EXISTING, LinkOption.NOFOLLOW_LINKS);
        } else {
            Files.createDirectories(file.getParent());
        }
        Path temp = Files.createTempFile(file.getParent(), ".nexus-", ".tmp");
        try {
            Files.writeString(temp, content, StandardCharsets.UTF_8, StandardOpenOption.TRUNCATE_EXISTING);
            Files.move(temp, file, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
        } catch (IOException ex) {
            Files.deleteIfExists(temp);
            throw ex;
        }
        JsonObject out = new JsonObject();
        out.addProperty("path", display(file));
        out.addProperty("written", true);
        return out;
    }

    JsonObject delete(String relative) throws IOException {
        Path file = resolve(relative);
        if (file.equals(root) || file.startsWith(backupRoot) || Files.isDirectory(file, LinkOption.NOFOLLOW_LINKS)) {
            throw new IOException("delete_not_allowed");
        }
        if (!Files.isRegularFile(file, LinkOption.NOFOLLOW_LINKS)) throw new IOException("not_a_file");
        Path backup = backupPath(file);
        Files.createDirectories(backup.getParent());
        Files.copy(file, backup, StandardCopyOption.REPLACE_EXISTING, LinkOption.NOFOLLOW_LINKS);
        Files.delete(file);
        JsonObject out = new JsonObject();
        out.addProperty("path", display(file));
        out.addProperty("deleted", true);
        out.addProperty("backupCreated", true);
        return out;
    }

    private Path resolve(String relative) throws IOException {
        if (relative == null || relative.length() > 240
                || relative.indexOf('\\0') >= 0 || relative.indexOf((char) 92) >= 0) throw new IOException("invalid_path");
        Path candidate = root.resolve(relative.isBlank() ? "." : relative).normalize();
        if (!candidate.startsWith(root) || candidate.equals(backupRoot) || candidate.startsWith(backupRoot)) {
            throw new IOException("path_outside_server_root");
        }
        Path current = root;
        Path rel = root.relativize(candidate);
        for (Path part : rel) {
            current = current.resolve(part);
            if (Files.isSymbolicLink(current)) throw new IOException("symlink_not_allowed");
        }
        return candidate;
    }

    private Path backupPath(Path file) {
        String stamp = DateTimeFormatter.ofPattern("yyyyMMdd-HHmmss-SSS").withZone(java.time.ZoneOffset.UTC).format(Instant.now());
        return backupRoot.resolve(root.relativize(file).toString() + "." + stamp + ".bak").normalize();
    }

    private String display(Path path) { return root.relativize(path).toString().replace(java.io.File.separatorChar, '/'); }
}
