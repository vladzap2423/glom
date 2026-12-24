package io.pingvela.sdk;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

public final class Json {
    private Json() {}
    public static Object parse(String text) {
        Reader reader = new Reader(text);
        Object result = reader.value(0);
        reader.space();
        if (reader.pos != text.length()) throw new IllegalArgumentException("Trailing JSON");
        return result;
    }

    public static String encode(Object value) {
        StringBuilder out = new StringBuilder();
        write(out, value);
        return out.toString();
    }

    private static void write(StringBuilder out, Object value) {
        if (value instanceof Double || value instanceof Float) {
            double number = ((Number) value).doubleValue();
            if (Double.isNaN(number) || Double.isInfinite(number))
                throw new IllegalArgumentException("Non-finite JSON number");
        }
        if (value == null || value instanceof Boolean || value instanceof Number) {
            out.append(value);
        } else if (value instanceof String) {
            out.append('"');
            for (char c : ((String) value).toCharArray()) {
                if (c == '"' || c == '\\') out.append('\\').append(c);
                else if (c < 32 || Character.isSurrogate(c)) out.append(String.format("\\u%04x", (int) c));
                else out.append(c);
            }
            out.append('"');
        } else if (value instanceof Map) {
            out.append('{');
            boolean comma = false;
            for (Map.Entry<?, ?> entry : ((Map<?, ?>) value).entrySet()) {
                if (comma) out.append(',');
                write(out, (String) entry.getKey());
                out.append(':');
                write(out, entry.getValue());
                comma = true;
            }
            out.append('}');
        } else if (value instanceof Iterable) {
            out.append('[');
            boolean comma = false;
            for (Object item : (Iterable<?>) value) {
                if (comma) out.append(',');
                write(out, item);
                comma = true;
            }
            out.append(']');
        } else {
            throw new IllegalArgumentException("Unsupported JSON value");
        }
    }

    private static final class Reader {
        final String text;
        int pos;

        Reader(String text) { this.text = text; }

        void space() {
            while (pos < text.length() && " \t\r\n".indexOf(text.charAt(pos)) >= 0) pos++;
        }

        boolean take(char c) {
            space();
            if (pos == text.length() || text.charAt(pos) != c) return false;
            pos++;
            return true;
        }

        void require(char c) {
            if (!take(c)) throw new IllegalArgumentException("Malformed JSON");
        }

        Object value(int depth) {
            if (depth > 128) throw new IllegalArgumentException("JSON too deeply nested");
            if (take('{')) {
                Map<String, Object> map = new LinkedHashMap<>();
                if (take('}')) return map;
                do {
                    require('"');
                    String key = string();
                    require(':');
                    map.put(key, value(depth + 1));
                } while (take(','));
                require('}');
                return map;
            }
            if (take('[')) {
                List<Object> list = new ArrayList<>();
                if (take(']')) return list;
                do { list.add(value(depth + 1)); } while (take(','));
                require(']');
                return list;
            }
            if (take('"')) return string();
            if (literal("true")) return true;
            if (literal("false")) return false;
            if (literal("null")) return null;
            int start = pos;
            while (pos < text.length() && "-+0123456789.eE".indexOf(text.charAt(pos)) >= 0) pos++;
            String number = text.substring(start, pos);
            if (!number.matches("-?(0|[1-9][0-9]*)(\\.[0-9]+)?([eE][+-]?[0-9]+)?"))
                throw new IllegalArgumentException("Malformed JSON number");
            if (number.indexOf('.') >= 0 || number.indexOf('e') >= 0 || number.indexOf('E') >= 0)
                return Double.valueOf(number);
            return Long.valueOf(number);
        }

        boolean literal(String value) {
            if (!text.startsWith(value, pos)) return false;
            pos += value.length();
            return true;
        }

        String string() {
            StringBuilder result = new StringBuilder();
            while (pos < text.length()) {
                char c = text.charAt(pos++);
                if (c == '"') return result.toString();
                if (c < 32) break;
                if (c == '\\') {
                    if (pos == text.length()) break;
                    c = text.charAt(pos++);
                    switch (c) {
                        case '"': case '/': case '\\': break;
                        case 'b': c = '\b'; break;
                        case 'f': c = '\f'; break;
                        case 'n': c = '\n'; break;
                        case 'r': c = '\r'; break;
                        case 't': c = '\t'; break;
                        case 'u':
                            if (pos + 4 > text.length()) throw new IllegalArgumentException("Incomplete JSON escape");
                            c = (char) Integer.parseInt(text.substring(pos, pos + 4), 16);
                            pos += 4;
                            break;
                        default: throw new IllegalArgumentException("Invalid JSON escape");
                    }
                }
                result.append(c);
            }
            throw new IllegalArgumentException("Unterminated JSON string");
        }
    }
}
