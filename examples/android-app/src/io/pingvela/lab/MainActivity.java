package io.pingvela.lab;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.SharedPreferences;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.net.Uri;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.media.MediaDataSource;
import android.media.MediaPlayer;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.text.InputType;
import android.text.TextUtils;
import android.util.Base64;
import android.view.Gravity;
import android.view.View;
import android.view.WindowManager;
import android.webkit.WebResourceRequest;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.Button;
import android.widget.EditText;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import io.pingvela.sdk.GoBridgeTransport;
import io.pingvela.sdk.Models;
import io.pingvela.sdk.PingVela;
import io.pingvela.secure.KeystoreMasterKey;

import org.json.JSONTokener;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.InputStream;
import java.io.IOException;
import java.net.URI;
import java.net.URISyntaxException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.text.DateFormat;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.Comparator;
import java.util.Date;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.stream.Collectors;
import java.util.stream.Stream;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

public final class MainActivity extends Activity {
    private static final int TEAL = 0xff087f73;
    private static final int BACKGROUND = 0xfff6f5f1;
    private static final int INK = 0xff182f2b;
    private static final int MUTED = 0xff4b635e;
    private static final int PALE = 0xffdcefeb;
    private static final int WHITE = Color.WHITE;
    private static final int ERROR = 0xffa52f36;

    private final Handler main = new Handler(Looper.getMainLooper());
    private static final String VERIFICATION_ORIGIN = "https://pingvela.invalid";
    private WebView verificationView;
    private Runnable verificationPoll;
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private final List<Profile> profiles = new ArrayList<>();
    private SharedPreferences registry;
    private LinearLayout root;
    private LinearLayout content;
    private ScrollView scroll;
    private Profile active;
    private String screen;
    private int generation;
    private String authDisplay;
    private GoBridgeTransport transport;
    private PingVela api;
    private static final int PICK_PHOTO = 141;
    private static final int RECORD_PERMISSION = 142;
    private Models.Chat pendingPhotoChat;
    private EditText pendingPhotoEditor;
    private int pendingPhotoGeneration;
    private Runnable pendingMicrophone;
    private VoiceCapture recording;
    private AlertDialog recordingDialog;
    private AlertDialog mediaPreview;
    private MediaPlayer player;
    private MemoryAudio audioSource;

    private static final class Profile {
        final UUID id;
        final String provider;
        final String name;

        Profile(UUID id, String provider, String name) {
            this.id = id;
            this.provider = provider;
            this.name = name;
        }
    }

    private interface Job<T> { T run() throws Exception; }
    private interface Result<T> { void accept(T value); }

    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        getWindow().setStatusBarColor(BACKGROUND);
        getWindow().setNavigationBarColor(BACKGROUND);
        getWindow().getDecorView().setSystemUiVisibility(
                View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR | View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR);
        registry = getSharedPreferences("laboratory_profiles", MODE_PRIVATE);
        for (Map.Entry<String, ?> entry : registry.getAll().entrySet()) {
            try {
                String[] fields = ((String) entry.getValue()).split("\n", 2);
                if (fields.length == 2 && ("MAX".equals(fields[0]) || "WhatsApp".equals(fields[0]))) {
                    profiles.add(new Profile(UUID.fromString(entry.getKey()), fields[0], fields[1]));
                }
            } catch (IllegalArgumentException | ClassCastException ignored) {
                // Leave malformed profile entries untouched.
            }
        }
        profiles.sort(Comparator.comparing(profile -> profile.name));
        showProfiles();
    }

    private <T> void job(Job<T> work, Result<T> success, Runnable fail) {
        int request = generation;
        worker.execute(() -> {
            try {
                T value = work.run();
                main.post(() -> {
                    if (generation == request && !isDestroyed()) success.accept(value);
                    else if (value instanceof byte[]) Arrays.fill((byte[]) value, (byte) 0);
                });
            } catch (Exception | LinkageError error) {
                main.post(() -> {
                    if (generation == request && !isDestroyed()) fail.run();
                });
            }
        });
    }

    private void closeBridge() {
        GoBridgeTransport old = transport;
        transport = null;
        api = null;
        if (old != null) {
            try { old.close(); }
            catch (IOException ignored) { }
        }
    }

    private void navigate(String next) {
        generation++;
        clearVerification();
        authDisplay = null;
        pendingPhotoChat = null;
        pendingPhotoEditor = null;
        pendingMicrophone = null;
        cancelRecording();
        if (mediaPreview != null) mediaPreview.dismiss();
        stopAudio();
        screen = next;
    }

    @Override protected void onStop() {
        cancelRecording();
        stopAudio();
        super.onStop();
    }

    @Override protected void onDestroy() {
        navigate("");
        worker.execute(this::closeBridge);
        worker.shutdown();
        super.onDestroy();
    }

    @Override public void onBackPressed() {
        if (verificationView != null) {
            cancelAuth();
            return;
        }
        if ("messages".equals(screen)) showChats();
        else if (active != null) showProfiles();
        else super.onBackPressed();
    }

    private void showProfiles() {
        navigate("profiles");
        active = null;
        worker.execute(this::closeBridge);
        page("Профили", "ЛАБОРАТОРИЯ СООБЩЕНИЙ", null);
        body("Подключайте аккаунты MAX и WhatsApp отдельно. Каждый профиль хранится на этом устройстве.");
        if (profiles.isEmpty()) {
            LinearLayout empty = card(content);
            empty.addView(label("Здесь будут ваши профили", 19, INK, true));
            empty.addView(label("Добавьте аккаунт, чтобы открыть его чаты.", 15, MUTED, false));
        }
        for (Profile profile : profiles) {
            LinearLayout row = card(content);
            badge(row, profile.provider);
            TextView title = label(profile.name, 20, INK, true);
            title.setPadding(0, dp(8), 0, 0);
            row.addView(title);
            LinearLayout actions = new LinearLayout(this);
            row.addView(actions);
            actions.addView(action("Открыть профиль", false, view -> open(profile)));
            actions.addView(action("Удалить", false, view -> confirmRemoval(profile)));
        }
        content.addView(action("＋  Добавить профиль", true, view -> addProfile()));
    }

    private void confirmRemoval(Profile profile) {
        new AlertDialog.Builder(this).setTitle("Удалить профиль?")
                .setMessage("С этого устройства будут удалены сессия и локальная история профиля «"
                        + profile.name + "». Чтобы отвязать устройство от аккаунта, откройте список устройств в приложении "
                        + profile.provider + ".")
                .setNegativeButton("Отмена", null)
                .setPositiveButton("Удалить профиль", (dialog, which) -> removeProfile(profile))
                .show();
    }

    private void removeProfile(Profile profile) {
        navigate("removing");
        page("Удаление профиля", profile.provider, null);
        body("Удаляем локальные данные…");
        job(() -> {
            closeBridge();
            Path directory = profileDirectory(profile).toPath();
            if (Files.exists(directory, java.nio.file.LinkOption.NOFOLLOW_LINKS)) {
                List<Path> paths;
                try (Stream<Path> entries = Files.walk(directory)) {
                    paths = entries.sorted(Comparator.reverseOrder()).collect(Collectors.toList());
                }
                for (Path path : paths) Files.deleteIfExists(path);
            }
            new KeystoreMasterKey(this).delete(profile.id);
            if (!registry.edit().remove(profile.id.toString()).commit()) {
                throw new IOException("Registry unavailable");
            }
            return null;
        }, ignored -> {
            profiles.remove(profile);
            showProfiles();
        }, () -> panelError("Не удалось полностью удалить профиль.", () -> removeProfile(profile)));
    }

    private File profileDirectory(Profile profile) {
        return new File(new File(getNoBackupFilesDir(), "local-accounts"), profile.id.toString());
    }

    private void addProfile() {
        String[] providers = {"MAX", "WhatsApp"};
        new AlertDialog.Builder(this).setTitle("Добавить профиль")
                .setItems(providers, (dialog, index) -> nameProfile(providers[index]))
                .setNegativeButton("Отмена", null).show();
    }

    private void nameProfile(String provider) {
        EditText name = field("Название профиля", InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_CAP_SENTENCES);
        long number = profiles.stream().filter(profile -> profile.provider.equals(provider)).count() + 1;
        name.setText(provider + " " + number);
        name.selectAll();
        LinearLayout form = column();
        form.setPadding(dp(20), dp(12), dp(20), 0);
        form.addView(name);
        AlertDialog dialog = new AlertDialog.Builder(this).setTitle("Новый профиль " + provider)
                .setView(form).setNegativeButton("Отмена", null)
                .setPositiveButton("Создать", null).create();
        dialog.setOnShowListener(ignored -> dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(view -> {
            String title = name.getText().toString().trim();
            if (title.isEmpty() || title.length() > 60) {
                name.setError("Введите от 1 до 60 символов");
                return;
            }
            Profile profile = new Profile(UUID.randomUUID(), provider, title);
            if (!registry.edit().putString(profile.id.toString(), provider + "\n" + title).commit()) {
                name.setError("Не удалось сохранить профиль");
                return;
            }
            profiles.add(profile);
            dialog.dismiss();
            open(profile);
        }));
        dialog.show();
    }

    private void open(Profile profile) {
        navigate("auth");
        active = profile;
        authDisplay = null;
        page(profile.name, profile.provider, this::showProfiles);
        body("Открываем защищённый профиль…");
        job(() -> {
            closeBridge();
            File location = new File(getNoBackupFilesDir(), "local-accounts");
            if (!location.isDirectory() && !location.mkdirs() && !location.isDirectory()) {
                throw new IOException("Storage unavailable");
            }
            KeystoreMasterKey keys = new KeystoreMasterKey(this);
            byte[] key = profileDirectory(profile).exists()
                    ? keys.load(profile.id) : keys.loadOrCreate(profile.id);
            if (key == null) throw new IOException("Profile key unavailable");
            try {
                transport = GoBridgeTransport.open(profile.provider, location, profile.id, key);
                api = new PingVela(transport).account(profile.id);
            } finally {
                Arrays.fill(key, (byte) 0);
            }
            return api.auth(profile.id, PingVela.AuthOp.BEGIN, Collections.singletonMap("method", "phone"));
        }, state -> handleAuth(state, profile, 0), () -> panelError("Не удалось открыть профиль.", () -> open(profile)));
    }

    private void beginAuth(String method, String phone, Runnable failure) {
        Map<String, String> fields = new LinkedHashMap<>();
        fields.put("method", method);
        if (phone != null) fields.put("phone", phone);
        submitAuth(PingVela.AuthOp.BEGIN, fields, failure);
    }

    private void submitAuth(PingVela.AuthOp operation, Map<String, String> fields, Runnable failure) {
        generation++;
        authDisplay = null;
        page(active.name, active.provider, this::showProfiles);
        body("Подключаемся к сервису…");
        Profile profile = active;
        job(() -> api.auth(profile.id, operation, fields),
                state -> handleAuth(state, profile, 0), failure);
    }

    private void handleAuth(Models.AuthState state, Profile profile, int attempts) {
        if ("ready".equals(state.step)) {
            showChats();
            return;
        }
        if ("phone".equals(state.step)) {
            showPhone(state.error == null ? null :
                    (state.error.startsWith("MAX_") || state.error.startsWith("WA_") || "PAIRING_EXPIRED".equals(state.error)) && state.note != null ? state.note + " (" + state.error + ")" :
                    "Не удалось запросить код. Проверьте номер и подключение.");
            return;
        }
        if ("max-code".equals(state.step)) {
            showAuthAnswer(false, state.error == null ? null : state.note != null ? state.note : "Не удалось подтвердить код. Проверьте его и повторите.");
            return;
        }
        if ("max-verify".equals(state.step)) {
            showVerification(state.verificationUrl, state.error != null);
            return;
        }
        if ("max-password".equals(state.step)) {
            showAuthAnswer(true, state.error == null ? null : state.note != null ? state.note : "Не удалось подтвердить вход. Проверьте пароль и подключение.");
            return;
        }
        if (state.error != null || attempts >= 155) {
            authError("Подключение не завершилось. Попробуйте снова.");
            return;
        }
        String pairing = state.pairingCode;
        boolean linkCode = "wa-link".equals(state.step) && pairing != null
                && pairing.replace("-", "").matches("[A-Za-z0-9]{8}");
        String display = linkCode ? "link:" + pairing : state.qr == null ? "" : state.qr;
        if (!display.equals(authDisplay)) {
            authDisplay = display;
            page(profile.name, profile.provider, this::showProfiles);
            if (linkCode) {
                body("Откройте WhatsApp на основном телефоне и перейдите в раздел «Связанные устройства».");
                body("Нажмите «Привязка устройства», выберите привязку по номеру телефона и введите этот код.");
                String compact = pairing.replace("-", "");
                TextView code = label(compact.substring(0, 4) + "-" + compact.substring(4), 35, INK, true);
                code.setTypeface(Typeface.MONOSPACE, Typeface.BOLD);
                code.setTextIsSelectable(true);
                code.setGravity(Gravity.CENTER_HORIZONTAL);
                code.setPadding(dp(12), dp(14), dp(12), dp(14));
                code.setBackground(round(WHITE, 18));
                content.addView(code);
                body("Ожидаем подтверждения на телефоне.");
                content.addView(action("Войти по QR-коду", false, view -> startQr()));
            } else if (state.qr == null) {
                body("Подключение…");
            } else {
                body("Отсканируйте QR-код в приложении " + profile.provider + " на основном телефоне.");
                String instructions = "WhatsApp".equals(profile.provider)
                        ? "Связанные устройства → Привязка устройства"
                        : "Профиль → Устройства → Подключить устройство";
                content.addView(label(instructions, 15, TEAL, true));
                Bitmap code = decodeQr(state.qr);
                if (code == null) {
                    authError("Не удалось отобразить QR-код.");
                    return;
                }
                ImageView image = new ImageView(this);
                image.setImageBitmap(code);
                image.setContentDescription("QR-код для входа в " + profile.provider);
                image.setScaleType(ImageView.ScaleType.FIT_CENTER);
                image.setBackground(round(WHITE, 18));
                LinearLayout.LayoutParams qrSize = new LinearLayout.LayoutParams(dp(256), dp(256));
                qrSize.gravity = Gravity.CENTER_HORIZONTAL;
                qrSize.topMargin = dp(16);
                content.addView(image, qrSize);
                body("Ожидаем подтверждения на телефоне.");
            }
            content.addView(action("Вернуться ко входу по номеру", false, view -> cancelAuth()));
        }
        int request = generation;
        main.postDelayed(() -> {
            if (generation == request && !isDestroyed() && !isFinishing()) {
                job(() -> api.auth(profile.id, PingVela.AuthOp.POLL, Collections.emptyMap()),
                        next -> handleAuth(next, profile, attempts + 1),
                        () -> authError("Не удалось проверить подключение."));
            }
        }, 800);
    }

    private void startQr() {
        beginAuth("qr", null, () -> authError("Не удалось запросить QR-код."));
    }

    private void cancelAuth() {
        beginAuth("cancel", null, () -> authError("Не удалось отменить текущий вход."));
    }

    private static Uri verificationUri(String value) {
        if (value == null) return null;
        URI parsed;
        try {
            parsed = new URI(value);
        } catch (URISyntaxException error) {
            return null;
        }
        if (!"https".equals(parsed.getScheme())
                || !("id.vk.ru".equals(parsed.getRawAuthority()) || "id.vk.com".equals(parsed.getRawAuthority()))
                || !"/not_robot_captcha".equals(parsed.getRawPath())) return null;
        Uri uri = Uri.parse(value);
        Uri.Builder builder = uri.buildUpon().clearQuery();
        for (String name : uri.getQueryParameterNames()) {
            if (Arrays.asList("origin", "variant", "autofocus", "scheme").contains(name)) continue;
            for (String parameter : uri.getQueryParameters(name)) builder.appendQueryParameter(name, parameter);
        }
        return builder.appendQueryParameter("origin", VERIFICATION_ORIGIN)
                .appendQueryParameter("variant", "block")
                .appendQueryParameter("autofocus", "1")
                .appendQueryParameter("scheme", "light")
                .build();
    }

    private void showVerification(String url, boolean failed) {
        Uri uri = verificationUri(url);
        if (uri == null) {
            authError("Не удалось открыть проверку MAX.");
            return;
        }
        page(active.name, active.provider, this::cancelAuth);
        body("Пройдите проверку MAX, чтобы продолжить вход.");
        if (failed) content.addView(label("Повторите проверку MAX.", 15, ERROR, true));

        WebView view = new WebView(this);
        verificationView = view;
        view.getSettings().setJavaScriptEnabled(true);
        view.getSettings().setDomStorageEnabled(false);
        view.getSettings().setCacheMode(android.webkit.WebSettings.LOAD_NO_CACHE);
        view.getSettings().setAllowFileAccess(false);
        view.getSettings().setAllowContentAccess(false);
        view.getSettings().setMixedContentMode(android.webkit.WebSettings.MIXED_CONTENT_NEVER_ALLOW);
        view.setWebViewClient(new WebViewClient() {
            @Override public boolean shouldOverrideUrlLoading(WebView webView, WebResourceRequest request) {
                return request.isForMainFrame() || !"https".equals(request.getUrl().getScheme());
            }
        });
        content.addView(view, new LinearLayout.LayoutParams(-1, dp(440)));
        content.addView(action("Отменить проверку", false, button -> cancelAuth()));

        String origin = "https://" + uri.getAuthority();
        String source = JSONObject.quote(uri.toString()).replace("<", "\\u003c");
        String html = "<!doctype html><meta name='viewport' content='width=device-width, initial-scale=1'>"
                + "<meta http-equiv='Content-Security-Policy' content=\"default-src 'none'; "
                + "script-src 'unsafe-inline'; style-src 'unsafe-inline'; frame-src " + origin + "\">"
                + "<style>html,body,iframe{width:100%;height:100%;margin:0;border:0}</style>"
                + "<iframe title='Проверка MAX' sandbox='allow-scripts allow-same-origin allow-forms'></iframe>"
                + "<script>(()=>{const frame=document.querySelector('iframe'); let token=null; let received=false;"
                + "window.takeVerificationToken=()=>{const result=token;token=null;return result;};"
                + "window.addEventListener('message',event=>{"
                + "if(received || event.source!==frame.contentWindow || event.origin!==" + JSONObject.quote(origin) + ")return;"
                + "const data=event.data;"
                + "if(data && data.type==='vk-sak-sdk' && data.handler==='VKCaptchaGetResult'"
                + " && data.params && typeof data.params.token==='string' && data.params.token.length){"
                + "received=true;token=data.params.token;}});"
                + "frame.src=" + source + ";})();</script>";
        view.loadDataWithBaseURL(VERIFICATION_ORIGIN + "/", html, "text/html", "UTF-8", null);

        verificationPoll = () -> view.evaluateJavascript(
                "window.takeVerificationToken ? window.takeVerificationToken() : null", result -> {
                    if (verificationView != view || isDestroyed()) return;
                    Object token = null;
                    if (result != null) {
                        try {
                            token = new JSONTokener(result).nextValue();
                        } catch (JSONException ignored) { }
                    }
                    if (token instanceof String && !((String) token).isEmpty()) {
                        clearVerification();
                        submitAuth(PingVela.AuthOp.ANSWER, Collections.singletonMap("captchaToken", (String) token),
                                () -> authError("Не удалось подтвердить проверку MAX."));
                    } else {
                        main.postDelayed(verificationPoll, 350);
                    }
                });
        main.postDelayed(verificationPoll, 350);
    }

    private void clearVerification() {
        if (verificationPoll != null) {
            main.removeCallbacks(verificationPoll);
            verificationPoll = null;
        }
        WebView view = verificationView;
        verificationView = null;
        if (view == null) return;
        view.stopLoading();
        if (view.getParent() instanceof LinearLayout) ((LinearLayout) view.getParent()).removeView(view);
        view.destroy();
    }

    private void showPhone(String error) {
        page(active.name, active.provider, this::showProfiles);
        body("Введите номер аккаунта " + active.provider + " в международном формате.");
        if (error != null) content.addView(label(error, 15, ERROR, true));
        EditText phone = field("Номер телефона с кодом страны", InputType.TYPE_CLASS_PHONE);
        phone.setSingleLine(true);
        content.addView(phone);
        content.addView(action("Получить код", true, view -> {
            String number = phone.getText().toString().replaceAll("[\\s().-]", "");
            if (!number.matches("\\+[1-9][0-9]{6,14}") || (number.startsWith("+7") && number.length() != 12)) {
                phone.setError("Введите номер с + и кодом страны");
                return;
            }
            phone.getText().clear();
            beginAuth("phone", number, () -> showPhone("Не удалось запросить код. Проверьте номер и подключение."));
        }));
        content.addView(action("Войти по QR-коду", false, view -> {
            phone.getText().clear();
            startQr();
        }));
    }

    private Bitmap decodeQr(String value) {
        String prefix = "data:image/png;base64,";
        if (!value.startsWith(prefix) || value.length() > 150_000) return null;
        try {
            byte[] bytes = Base64.decode(value.substring(prefix.length()), Base64.DEFAULT);
            return decodeImage(bytes, 512);
        } catch (IllegalArgumentException error) {
            return null;
        }
    }

    private void authError(String message) {
        generation++;
        authDisplay = null;
        page(active.name, active.provider, this::showProfiles);
        panelError(message, this::cancelAuth);
        content.addView(action("Войти по QR-коду", false, view -> startQr()));
    }

    private void showAuthAnswer(boolean password, String error) {
        page(active.name, active.provider, this::showProfiles);
        body(password ? "Для завершения входа введите пароль MAX."
                : "Введите код подтверждения, который прислал MAX.");
        if (error != null) content.addView(label(error, 15, ERROR, true));
        EditText input = field(password ? "Пароль MAX" : "Код подтверждения",
                password ? InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_PASSWORD
                        : InputType.TYPE_CLASS_NUMBER | InputType.TYPE_NUMBER_VARIATION_PASSWORD);
        input.setSingleLine(true);
        content.addView(input);
        content.addView(action("Подтвердить", true, view -> {
            String answer = input.getText().toString();
            if (answer.isEmpty()) {
                input.setError(password ? "Введите пароль" : "Введите код");
                return;
            }
            input.getText().clear();
            submitAuth(PingVela.AuthOp.ANSWER, Collections.singletonMap(password ? "password" : "code", answer),
                    () -> showAuthAnswer(password, password ? "Не удалось подтвердить вход. Проверьте пароль и подключение."
                            : "Не удалось подтвердить код. Проверьте его и подключение."));
        }));
        content.addView(action("Вернуться ко входу по номеру", false, view -> {
            input.getText().clear();
            cancelAuth();
        }));
        content.addView(action("Войти по QR-коду", false, view -> {
            input.getText().clear();
            startQr();
        }));
    }

    // A non-blocking change check keeps the worker available for explicit user actions.
    private void watch(String cursor, Runnable update) {
        final int request = generation;
        main.postDelayed(() -> {
            if (generation != request || isDestroyed() || isFinishing()) return;
            if (!hasWindowFocus()) { watch(cursor, update); return; }
            job(() -> api.changes(cursor, 0), event -> {
                if (event.changed) update.run();
                watch(event.cursor, update);
            }, () -> watch(cursor, update));
        }, 1200);
    }

    private void showChats() {
        navigate("chats");
        page("Чаты", active.provider + "  ·  " + active.name, this::showProfiles);
        body("Загружаем чаты…");
        job(() -> api.chats(null, null, null, 100, null), initial -> {
                    renderChats(initial);
                    watch(null, () -> job(() -> api.chats(null, null, null, 100, null), rows -> {
                        int offset = scroll.getScrollY();
                        renderChats(rows);
                        ScrollView list = scroll;
                        list.post(() -> list.scrollTo(0, offset));
                    }, () -> {}));
                },
                () -> panelError("Не удалось загрузить чаты.", this::showChats));
    }

    private void renderChats(List<Models.Chat> chats) {
        page("Чаты", active.provider + "  ·  " + active.name, this::showProfiles);
        if (chats.isEmpty()) body("Чаты пока не появились. После подключения синхронизация может занять время.");
        content.addView(action("Обновить чаты", false, view -> showChats()));
        for (Models.Chat item : chats) {
            LinearLayout row = card(content);
            TextView title = label(item.title, 19, INK, true);
            row.addView(title);
            if (item.preview != null && !item.preview.isEmpty()) {
                TextView preview = label(item.preview, 15, MUTED, false);
                preview.setMaxLines(2);
                preview.setEllipsize(TextUtils.TruncateAt.END);
                row.addView(preview);
            }
            if (item.unread != null && item.unread > 0) badge(row, "Непрочитанные  " + item.unread);
            row.setContentDescription("Открыть чат " + item.title);
            row.setFocusable(true);
            row.setOnClickListener(view -> showMessages(item, "", null));
        }
    }

    private void showMessages(Models.Chat item, String draft, String notice) {
        navigate("messages");
        page(item.title, active.provider + "  ·  " + active.name, this::showChats);
        body("Загружаем сообщения…");
        job(() -> api.messages(item.key, null, null, 60), messages -> renderMessages(item, messages, draft, notice),
                () -> panelError("Не удалось загрузить сообщения.", () -> showMessages(item, draft, notice)));
    }

    private void renderMessages(Models.Chat item, List<Models.Message> items, String draft, String notice) {
        page(item.title, active.provider + "  ·  " + active.name, this::showChats);
        List<Models.Message> messages = new ArrayList<>(items);
        messages.sort(Comparator.comparingLong((Models.Message message) -> message.cursor.t)
                .thenComparingLong(message -> message.cursor.row));
        EditText editor = field("Сообщение", InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_CAP_SENTENCES
                | InputType.TYPE_TEXT_FLAG_MULTI_LINE);
        editor.setMaxLines(4);
        editor.setText(draft);
        LinearLayout tools = new LinearLayout(this);
        content.addView(tools);
        tools.addView(action("Обновить", false, view -> showMessages(item, editor.getText().toString(), null)));
        tools.addView(action("Отметить прочитанным", false, view -> {
            String lastId = messages.isEmpty() ? item.lastId : messages.get(messages.size() - 1).id;
            view.setEnabled(false);
            job(() -> {
                api.markRead(item.key, lastId, true);
                return null;
            }, ignored -> {
                toast("Чат отмечен прочитанным");
                view.setEnabled(true);
            }, () -> {
                toast("Не удалось отметить чат прочитанным.");
                view.setEnabled(true);
            });
        }));
        if (notice != null) body(notice);
        LinearLayout rows = column();
        content.addView(rows);
        fillMessages(rows, messages);
        watch(null, () -> job(() -> api.messages(item.key, null, null, 60), latest -> {
            boolean atBottom = !scroll.canScrollVertically(1);
            messages.clear();
            messages.addAll(latest);
            messages.sort(Comparator.comparingLong((Models.Message message) -> message.cursor.t)
                    .thenComparingLong(message -> message.cursor.row));
            rows.removeAllViews();
            fillMessages(rows, messages);
            ScrollView list = scroll;
            if (atBottom) list.post(() -> list.fullScroll(View.FOCUS_DOWN));
        }, () -> {}));
        LinearLayout composer = column();
        composer.setPadding(dp(20), dp(8), dp(20), dp(10));
        composer.setBackgroundColor(WHITE);
        root.addView(composer);
        composer.addView(editor);
        Button send = action("Отправить", true, view -> {
            String value = editor.getText().toString();
            if (value.trim().isEmpty()) {
                editor.setError("Введите сообщение");
                return;
            }
            view.setEnabled(false);
            editor.setEnabled(false);
            job(() -> api.sendWithReceipt(item.key, value, null), receipt -> {
                editor.getText().clear();
                showMessages(item, "", "Сообщение передано сервису.");
            }, () -> {
                toast("Не удалось подтвердить отправку. Обновите чат перед повтором.");
                view.setEnabled(true);
                editor.setEnabled(true);
            });
        });
        LinearLayout composerActions = new LinearLayout(this);
        composer.addView(composerActions);
        composerActions.addView(action("Фото", false, view -> choosePhoto(item, editor)));
        composerActions.addView(action("Голос", false, view -> requestVoice(item, editor)));
        composerActions.addView(send, new LinearLayout.LayoutParams(0, -2, 1));
        ScrollView messagesScroll = scroll;
        messagesScroll.post(() -> messagesScroll.fullScroll(View.FOCUS_DOWN));
    }

    private void choosePhoto(Models.Chat item, EditText editor) {
        Intent picker = new Intent(Intent.ACTION_OPEN_DOCUMENT);
        picker.addCategory(Intent.CATEGORY_OPENABLE);
        picker.setType("image/*");
        pendingPhotoChat = item;
        pendingPhotoEditor = editor;
        pendingPhotoGeneration = generation;
        try {
            startActivityForResult(picker, PICK_PHOTO);
        } catch (android.content.ActivityNotFoundException error) {
            pendingPhotoChat = null;
            pendingPhotoEditor = null;
            toast("Выбор фото недоступен.");
        }
    }

    @Override protected void onActivityResult(int requestCode, int resultCode, Intent data) {
        super.onActivityResult(requestCode, resultCode, data);
        if (requestCode != PICK_PHOTO) return;
        Models.Chat item = pendingPhotoChat;
        EditText editor = pendingPhotoEditor;
        pendingPhotoChat = null;
        pendingPhotoEditor = null;
        if (resultCode != RESULT_OK || item == null || data == null || data.getData() == null
                || pendingPhotoGeneration != generation) return;
        Uri uri = data.getData();
        job(() -> preparePhoto(uri), jpeg -> previewAttachment(item, editor, jpeg, null),
                () -> toast("Не удалось подготовить фото. Выберите изображение до 24 МБ."));
    }

    private byte[] preparePhoto(Uri uri) throws IOException {
        byte[] source;
        try (InputStream stream = getContentResolver().openInputStream(uri);
             ByteArrayOutputStream collected = new ByteArrayOutputStream()) {
            if (stream == null) throw new IOException("Photo unavailable");
            byte[] chunk = new byte[8192];
            int count;
            while ((count = stream.read(chunk)) != -1) {
                if (count > PingVela.MAX_MEDIA_BYTES - collected.size()) {
                    throw new IOException("Photo source too large");
                }
                collected.write(chunk, 0, count);
            }
            source = collected.toByteArray();
        }
        Bitmap photo;
        int orientation = android.media.ExifInterface.ORIENTATION_NORMAL;
        try {
            try {
                android.media.ExifInterface exif = new android.media.ExifInterface(
                        new java.io.ByteArrayInputStream(source));
                orientation = exif.getAttributeInt(android.media.ExifInterface.TAG_ORIENTATION, orientation);
            } catch (IOException ignored) {
                // Some supported image formats have no readable EXIF metadata.
            }
            photo = decodeImage(source, 2048);
        } finally {
            Arrays.fill(source, (byte) 0);
        }
        if (photo == null) throw new IOException("Invalid photo");
        Bitmap upright = photo;
        try (ByteArrayOutputStream jpeg = new ByteArrayOutputStream()) {
            android.graphics.Matrix transform = photoOrientation(orientation);
            if (!transform.isIdentity()) {
                upright = Bitmap.createBitmap(photo, 0, 0, photo.getWidth(), photo.getHeight(), transform, true);
            }
            if (!upright.compress(Bitmap.CompressFormat.JPEG, 88, jpeg)) {
                throw new IOException("JPEG conversion failed");
            }
            return jpeg.toByteArray();
        } finally {
            if (upright != photo) upright.recycle();
            photo.recycle();
        }
    }

    private static android.graphics.Matrix photoOrientation(int orientation) {
        android.graphics.Matrix transform = new android.graphics.Matrix();
        switch (orientation) {
            case android.media.ExifInterface.ORIENTATION_FLIP_HORIZONTAL:
                transform.setScale(-1, 1);
                break;
            case android.media.ExifInterface.ORIENTATION_ROTATE_180:
                transform.setRotate(180);
                break;
            case android.media.ExifInterface.ORIENTATION_FLIP_VERTICAL:
                transform.setScale(1, -1);
                break;
            case android.media.ExifInterface.ORIENTATION_TRANSPOSE:
                transform.setRotate(90);
                transform.postScale(-1, 1);
                break;
            case android.media.ExifInterface.ORIENTATION_ROTATE_90:
                transform.setRotate(90);
                break;
            case android.media.ExifInterface.ORIENTATION_TRANSVERSE:
                transform.setRotate(270);
                transform.postScale(-1, 1);
                break;
            case android.media.ExifInterface.ORIENTATION_ROTATE_270:
                transform.setRotate(270);
                break;
            default:
                break;
        }
        return transform;
    }

    private void requestVoice(Models.Chat item, EditText editor) {
        if (checkSelfPermission(android.Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
            recordVoice(item, editor);
        } else {
            pendingMicrophone = () -> recordVoice(item, editor);
            requestPermissions(new String[]{android.Manifest.permission.RECORD_AUDIO}, RECORD_PERMISSION);
        }
    }

    @Override public void onRequestPermissionsResult(int requestCode, String[] permissions, int[] results) {
        super.onRequestPermissionsResult(requestCode, permissions, results);
        if (requestCode != RECORD_PERMISSION) return;
        Runnable start = pendingMicrophone;
        pendingMicrophone = null;
        if (start == null) return;
        if (results.length == 1 && results[0] == PackageManager.PERMISSION_GRANTED) start.run();
        else toast("Для записи голосового сообщения нужен доступ к микрофону.");
    }

    private void recordVoice(Models.Chat item, EditText editor) {
        stopAudio();
        VoiceCapture capture = new VoiceCapture();
        recording = capture;
        AlertDialog dialog = new AlertDialog.Builder(this).setTitle("Запись голоса")
                .setMessage("Идёт запись. Максимальная длительность — 1 минута 30 секунд.")
                .setPositiveButton("Остановить", null)
                .setNegativeButton("Отменить", (ignored, which) -> capture.cancel()).create();
        recordingDialog = dialog;
        dialog.setOnCancelListener(ignored -> capture.cancel());
        dialog.show();
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(view -> {
            capture.stopped = true;
            view.setEnabled(false);
            dialog.setMessage("Подготавливаем запись…");
        });
        int request = generation;
        new Thread(() -> {
            byte[] encoded = null;
            int seconds = 0;
            try {
                byte[] pcm = capture.record();
                try {
                    if (!capture.cancelled && pcm.length > 0) {
                        seconds = Math.max(1, (pcm.length + VoiceCapture.RATE * 2 - 1) / (VoiceCapture.RATE * 2));
                        encoded = VoiceCodec.encode(pcm);
                    }
                } finally {
                    Arrays.fill(pcm, (byte) 0);
                }
            } catch (IOException | RuntimeException | LinkageError error) {
                // UI reports the failure without storing or logging audio.
            }
            byte[] result = encoded;
            int duration = seconds;
            main.post(() -> {
                if (recording == capture) {
                    recording = null;
                    recordingDialog = null;
                    dialog.dismiss();
                }
                if (capture.cancelled || generation != request || isDestroyed()) {
                    if (result != null) Arrays.fill(result, (byte) 0);
                } else if (result == null || result.length == 0) {
                    toast("Не удалось подготовить голосовое сообщение.");
                } else {
                    previewAttachment(item, editor, result, duration);
                }
            });
        }, "PingVela voice capture").start();
    }

    private void cancelRecording() {
        if (recording != null) recording.cancel();
        if (recordingDialog != null) recordingDialog.dismiss();
        recordingDialog = null;
        recording = null;
    }

    private void previewAttachment(Models.Chat item, EditText editor, byte[] bytes, Integer duration) {
        boolean photo = duration == null;
        LinearLayout panel = column();
        panel.setPadding(dp(20), dp(8), dp(20), dp(8));
        if (photo) {
            Bitmap bitmap = decodeImage(bytes.clone(), 1024);
            if (bitmap == null) {
                Arrays.fill(bytes, (byte) 0);
                toast("Не удалось открыть фото.");
                return;
            }
            ImageView image = new ImageView(this);
            image.setImageBitmap(bitmap);
            image.setScaleType(ImageView.ScaleType.FIT_CENTER);
            image.setContentDescription("Фото перед отправкой");
            panel.addView(image, new LinearLayout.LayoutParams(-1, dp(248)));
        } else {
            panel.addView(label("Длительность  " + duration + " сек.", 16, MUTED, false));
            panel.addView(action("Прослушать", false, view -> playAudio(bytes.clone())));
            panel.addView(action("Остановить", false, view -> stopAudio()));
        }
        AlertDialog dialog = new AlertDialog.Builder(this).setTitle(photo ? "Отправить фото?" : "Отправить голосовое?")
                .setView(panel).setNegativeButton("Отмена", null).setPositiveButton("Отправить", null).create();
        mediaPreview = dialog;
        dialog.setOnDismissListener(ignored -> {
            Arrays.fill(bytes, (byte) 0);
            stopAudio();
            if (mediaPreview == dialog) mediaPreview = null;
        });
        dialog.getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        dialog.show();
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(view -> {
            view.setEnabled(false);
            dialog.getButton(AlertDialog.BUTTON_NEGATIVE).setEnabled(false);
            dialog.setCancelable(false);
            stopAudio();
            byte[] upload = bytes.clone();
            job(() -> {
                try {
                    return api.uploadBytes(item.key, photo ? "photo.jpg" : "voice.ogg", upload, null, null,
                            photo ? "photo" : "voice", duration);
                } finally {
                    Arrays.fill(upload, (byte) 0);
                }
            }, note -> {
                dialog.dismiss();
                showMessages(item, editor.getText().toString(), "Вложение передано сервису.");
            }, () -> {
                dialog.dismiss();
                toast("Не удалось подтвердить отправку. Обновите чат перед повтором.");
            });
        });
    }

    private void fillMessages(LinearLayout rows, List<Models.Message> messages) {
        if (messages.isEmpty()) rows.addView(label("В этом чате пока нет доступных сообщений.", 16, MUTED, false));
        for (Models.Message message : messages) {
            LinearLayout row = card(rows);
            String date = message.time > 0 ? DateFormat.getDateTimeInstance(DateFormat.SHORT, DateFormat.SHORT)
                    .format(new Date(message.time > 100_000_000_000L ? message.time : message.time * 1000)) : "";
            TextView meta = label(message.author + (date.isEmpty() ? "" : "  ·  " + date), 13, TEAL, true);
            row.addView(meta);
            if (!message.body.isEmpty()) row.addView(label(message.body, 16, INK, false));
            for (Models.Attachment file : message.files) addMedia(row, message, file);
        }
    }

    private void addMedia(LinearLayout row, Models.Message message, Models.Attachment file) {
        String kind = file.kind.toLowerCase(java.util.Locale.ROOT);
        boolean photo = "photo".equals(kind) || "image".equals(kind);
        boolean audio = "audio".equals(kind) || "voice".equals(kind);
        if (!photo && !audio) {
            row.addView(label(file.name.isEmpty() ? "Вложение" : file.name, 14, MUTED, false));
            return;
        }
        row.addView(action(photo ? "Открыть фото" : "Воспроизвести аудио", false, view -> {
            view.setEnabled(false);
            job(() -> api.downloadBytes(message.key, message.id, file.index), bytes -> {
                view.setEnabled(true);
                if (!hasWindowFocus()) { Arrays.fill(bytes, (byte) 0); return; }
                if (photo) showPhoto(bytes);
                else playAudio(bytes);
            }, () -> {
                view.setEnabled(true);
                toast("Вложение недоступно.");
            });
        }));
    }

    private static Bitmap decodeImage(byte[] bytes, int limit) {
        try {
            BitmapFactory.Options options = new BitmapFactory.Options();
            options.inJustDecodeBounds = true;
            BitmapFactory.decodeByteArray(bytes, 0, bytes.length, options);
            if (options.outWidth < 1 || options.outHeight < 1) return null;
            options.inSampleSize = 1;
            while (Math.max(options.outWidth, options.outHeight) / options.inSampleSize > limit) {
                options.inSampleSize *= 2;
            }
            options.inJustDecodeBounds = false;
            return BitmapFactory.decodeByteArray(bytes, 0, bytes.length, options);
        } finally {
            Arrays.fill(bytes, (byte) 0);
        }
    }

    private void showPhoto(byte[] bytes) {
        Bitmap bitmap = decodeImage(bytes, 2048);
        if (bitmap == null) {
            toast("Не удалось открыть фото.");
            return;
        }
        ImageView image = new ImageView(this);
        image.setImageBitmap(bitmap);
        image.setAdjustViewBounds(true);
        image.setContentDescription("Фото из сообщения");
        AlertDialog dialog = new AlertDialog.Builder(this).setTitle("Фото")
                .setView(image).setPositiveButton("Закрыть", null).create();
        dialog.getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        dialog.setOnDismissListener(ignored -> image.setImageDrawable(null));
        dialog.show();
    }

    private void playAudio(byte[] bytes) {
        stopAudio();
        MediaPlayer next = new MediaPlayer();
        player = next;
        audioSource = new MemoryAudio(bytes);
        try {
            next.setAudioAttributes(new android.media.AudioAttributes.Builder()
                    .setUsage(android.media.AudioAttributes.USAGE_MEDIA)
                    .setContentType(android.media.AudioAttributes.CONTENT_TYPE_SPEECH).build());
            next.setDataSource(audioSource);
            next.setOnPreparedListener(ready -> {
                if (player == ready) ready.start();
            });
            next.setOnCompletionListener(ready -> {
                if (player == ready) stopAudio();
            });
            next.setOnErrorListener((ready, what, extra) -> {
                if (player == ready) {
                    stopAudio();
                    toast("Не удалось воспроизвести аудио.");
                }
                return true;
            });
            next.prepareAsync();
        } catch (RuntimeException error) {
            stopAudio();
            toast("Не удалось воспроизвести аудио.");
        }
    }

    private void stopAudio() {
        if (player != null) {
            player.release();
            player = null;
        }
        if (audioSource != null) {
            audioSource.close();
            audioSource = null;
        }
    }

    private static final class MemoryAudio extends MediaDataSource {
        private byte[] bytes;

        MemoryAudio(byte[] bytes) { this.bytes = bytes; }

        @Override public synchronized int readAt(long position, byte[] buffer, int offset, int size) {
            if (bytes == null || position < 0 || position >= bytes.length) return -1;
            int count = Math.min(size, bytes.length - (int) position);
            System.arraycopy(bytes, (int) position, buffer, offset, count);
            return count;
        }

        @Override public synchronized long getSize() { return bytes == null ? 0 : bytes.length; }

        @Override public synchronized void close() {
            if (bytes != null) {
                Arrays.fill(bytes, (byte) 0);
                bytes = null;
            }
        }
    }

    private void page(String title, String subtitle, Runnable back) {
        clearVerification();
        root = column();
        root.setBackgroundColor(BACKGROUND);
        LinearLayout header = column();
        header.setPadding(dp(20), dp(12), dp(20), dp(12));
        root.addView(header);
        LinearLayout toolbar = new LinearLayout(this);
        toolbar.setGravity(Gravity.CENTER_VERTICAL);
        header.addView(toolbar);
        if (back != null) {
            Button button = action("‹", false, view -> back.run());
            button.setTextSize(24);
            button.setContentDescription("Назад");
            toolbar.addView(button, new LinearLayout.LayoutParams(dp(48), dp(48)));
        }
        TextView wordmark = label("PingVela", 23, TEAL, true);
        toolbar.addView(wordmark, new LinearLayout.LayoutParams(0, -2, 1));
        if ("messages".equals(screen)) {
            Button stop = action("Стоп аудио", false, view -> stopAudio());
            toolbar.addView(stop);
        }
        TextView heading = label(title, 30, INK, true);
        heading.setPadding(0, dp(8), 0, dp(6));
        heading.setMaxLines(2);
        heading.setEllipsize(TextUtils.TruncateAt.END);
        header.addView(heading);
        badge(header, subtitle);

        scroll = new ScrollView(this);
        scroll.setFillViewport(true);
        scroll.setClipToPadding(false);
        root.addView(scroll, new LinearLayout.LayoutParams(-1, 0, 1));
        content = column();
        content.setPadding(dp(20), dp(2), dp(20), dp(16));
        scroll.addView(content);
        root.setOnApplyWindowInsetsListener((view, insets) -> {
            view.setPadding(insets.getSystemWindowInsetLeft(), insets.getSystemWindowInsetTop(),
                    insets.getSystemWindowInsetRight(), insets.getSystemWindowInsetBottom());
            return insets.consumeSystemWindowInsets();
        });
        setContentView(root);
        root.requestApplyInsets();
    }

    private void panelError(String message, Runnable retry) {
        content.removeAllViews();
        LinearLayout panel = card(content);
        panel.addView(label(message, 17, ERROR, true));
        panel.addView(action("Повторить", true, view -> retry.run()));
    }

    private void toast(String message) {
        android.widget.Toast.makeText(this, message, android.widget.Toast.LENGTH_LONG).show();
    }

    private void body(String text) {
        TextView view = label(text, 16, MUTED, false);
        view.setPadding(0, dp(8), 0, dp(12));
        content.addView(view);
    }

    private LinearLayout card(LinearLayout parent) {
        LinearLayout card = column();
        card.setBackground(round(WHITE, 18));
        card.setPadding(dp(14), dp(12), dp(14), dp(12));
        LinearLayout.LayoutParams size = new LinearLayout.LayoutParams(-1, -2);
        size.bottomMargin = dp(8);
        parent.addView(card, size);
        return card;
    }

    private void badge(LinearLayout parent, String text) {
        TextView badge = label(text, 13, TEAL, true);
        badge.setMaxLines(1);
        badge.setEllipsize(TextUtils.TruncateAt.END);
        badge.setPadding(dp(10), dp(5), dp(10), dp(5));
        badge.setBackground(round(PALE, 12));
        parent.addView(badge, new LinearLayout.LayoutParams(-2, -2));
    }

    private Button action(String title, boolean primary, View.OnClickListener click) {
        Button button = new Button(this);
        button.setText(title);
        button.setAllCaps(false);
        button.setTypeface(Typeface.DEFAULT, Typeface.BOLD);
        button.setTextSize(14);
        button.setMinimumHeight(dp(48));
        button.setMinHeight(dp(48));
        button.setTextColor(primary ? WHITE : TEAL);
        button.setPadding(dp(9), 0, dp(9), 0);
        button.setBackground(new android.graphics.drawable.RippleDrawable(
                android.content.res.ColorStateList.valueOf(0x22087f73),
                round(primary ? TEAL : Color.TRANSPARENT, 14), round(WHITE, 14)));
        button.setOnClickListener(click);
        return button;
    }

    private EditText field(String hint, int type) {
        EditText field = new EditText(this);
        field.setHint(hint);
        field.setTextColor(INK);
        field.setHintTextColor(MUTED);
        field.setTextSize(16);
        field.setInputType(type | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
        field.setSaveEnabled(false);
        field.setImeOptions(android.view.inputmethod.EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING);
        return field;
    }

    private TextView label(String text, int sp, int color, boolean bold) {
        TextView view = new TextView(this);
        view.setText(text);
        view.setTextSize(sp);
        view.setTextColor(color);
        view.setLineSpacing(dp(2), 1f);
        if (bold) view.setTypeface(Typeface.DEFAULT, Typeface.BOLD);
        return view;
    }

    private LinearLayout column() {
        LinearLayout layout = new LinearLayout(this);
        layout.setOrientation(LinearLayout.VERTICAL);
        return layout;
    }

    private GradientDrawable round(int color, int radius) {
        GradientDrawable background = new GradientDrawable();
        background.setColor(color);
        background.setCornerRadius(dp(radius));
        return background;
    }

    private int dp(int value) {
        return Math.round(value * getResources().getDisplayMetrics().density);
    }
}
