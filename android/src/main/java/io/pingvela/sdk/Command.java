package io.pingvela.sdk;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/** A provider command. Check capabilities before invoking it. */
public final class Command {
    private final Map<String, Object> fields;
    private Command(String op, Object... pairs) {
        fields = new LinkedHashMap<>();
        fields.put("op", op);
        for (int i = 0; i < pairs.length; i += 2) fields.put((String) pairs[i], pairs[i + 1]);
    }
    Map<String, Object> fields() { return new LinkedHashMap<>(fields); }
    public static Command edit(String id, String text) { return new Command("edit", "id", id, "text", text); }
    public static Command pin(String id) { return new Command("pin", "id", id); }
    public static Command deleteMessage(String id) { return new Command("deleteMessage", "id", id); }
    public static Command forward(String id, String to) { return new Command("forward", "id", id, "to", to); }
    public static Command typing() { return new Command("typing"); }
    public static Command sendLocation(double latitude, double longitude) {
        return new Command("sendLocation", "latitude", latitude, "longitude", longitude);
    }
    public static Command sendContact(String name, String phone) {
        return new Command("sendContact", "name", name, "phone", phone);
    }
    public static final class AlbumFile {
        public final String name, base64;
        public AlbumFile(String name, String base64) { this.name = name; this.base64 = base64; }
    }
    public static Command sendAlbum(List<AlbumFile> files) {
        List<Map<String, Object>> values = new ArrayList<>();
        for (AlbumFile file : files) {
            Map<String, Object> entry = new LinkedHashMap<>();
            entry.put("name", file.name);
            entry.put("base64", file.base64);
            values.add(entry);
        }
        return new Command("sendAlbum", "files", values);
    }
}
