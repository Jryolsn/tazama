package com.jryolsn.tazama.camera;

import android.Manifest;
import android.app.Activity;
import android.app.AlertDialog;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.content.res.TypedArray;
import android.graphics.drawable.GradientDrawable;
import android.media.projection.MediaProjectionManager;
import android.graphics.Typeface;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.PowerManager;
import android.provider.Settings;
import android.text.InputType;
import android.view.Gravity;
import android.view.View;
import android.view.WindowInsets;
import android.widget.Button;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.Switch;
import android.widget.TextView;
import android.widget.Toast;

import com.google.mlkit.vision.barcode.common.Barcode;
import com.google.mlkit.vision.codescanner.GmsBarcodeScannerOptions;
import com.google.mlkit.vision.codescanner.GmsBarcodeScanning;

import java.util.ArrayList;
import java.util.List;

public class MainActivity extends Activity {
    private static final int REQ_PERMISSIONS = 1;
    private static final int REQ_CAST = 2;

    private PairingStore store;
    private SharedPreferences prefs;
    private TextView headline;
    private TextView detail;
    private TextView problemLine;
    private LinearLayout actions;
    private LinearLayout setupSection;
    private View battery;
    private View overlay;
    private LinearLayout tvSection;
    private LinearLayout paired;
    private LinearLayout settingsSection;
    private Switch keepScreen;
    private Switch castFullScreen;
    private View power;
    private String pendingTv;
    private boolean waking;
    /** A problem from the last thing the user did here, such as a wake that failed. */
    private String uiProblem = "";
    /** The user typed a pairing code and no TV has answered yet. */
    private boolean codeEntered;
    /** Android no longer shows the camera permission dialog, so the button opens the app's settings. */
    private boolean cameraDenied;
    private final Runnable tick = this::refresh;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        store = new PairingStore(this);

        prefs = getSharedPreferences(CameraService.PREFS, MODE_PRIVATE);

        LinearLayout col = new LinearLayout(this);
        col.setOrientation(LinearLayout.VERTICAL);
        int pad = dp(20);
        col.setPadding(pad, pad, pad, pad);

        TextView title = new TextView(this);
        title.setText("Tazama Link");
        title.setTextSize(24);
        title.setTypeface(Typeface.DEFAULT_BOLD);
        col.addView(title);

        // Status card: what is happening now and the actions that fit it.
        LinearLayout card = new LinearLayout(this);
        card.setOrientation(LinearLayout.VERTICAL);
        int cardPad = dp(16);
        card.setPadding(cardPad, dp(14), cardPad, dp(10));
        GradientDrawable bg = new GradientDrawable();
        bg.setCornerRadius(dp(12));
        bg.setColor(attrColor(android.R.attr.colorBackgroundFloating, 0x14808080));
        card.setBackground(bg);
        LinearLayout.LayoutParams cardLp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        cardLp.topMargin = dp(16);
        col.addView(card, cardLp);

        headline = new TextView(this);
        headline.setTextSize(20);
        headline.setTypeface(Typeface.DEFAULT_BOLD);
        card.addView(headline);
        detail = muted("");
        card.addView(detail);
        problemLine = text("");
        problemLine.setTextColor(0xFFE5484D);
        card.addView(problemLine);

        // Rebuilt on every refresh so only the actions that fit the current state are shown.
        actions = new LinearLayout(this);
        actions.setOrientation(LinearLayout.VERTICAL);
        actions.setPadding(0, dp(8), 0, 0);
        card.addView(actions);

        // Only shown while something that keeps the app working is still missing.
        setupSection = new LinearLayout(this);
        setupSection.setOrientation(LinearLayout.VERTICAL);
        setupSection.addView(section("Recommended"));
        battery = setupRow("Run in the background",
                "Lets the TV reach the phone while the app is closed.", "Allow", v -> askBattery());
        setupSection.addView(battery);
        overlay = setupRow("Continue casting after unlocking",
                "Asks to cast again as soon as you unlock, so it is one tap.", "Allow", v -> askOverlay());
        setupSection.addView(overlay);
        col.addView(setupSection);

        tvSection = new LinearLayout(this);
        tvSection.setOrientation(LinearLayout.VERTICAL);
        tvSection.addView(section("TVs"));
        paired = new LinearLayout(this);
        paired.setOrientation(LinearLayout.VERTICAL);
        tvSection.addView(paired);
        Button pairMore = flatButton("Pair another TV", v -> pairDialog());
        tvSection.addView(pairMore, wrap());
        col.addView(tvSection);

        settingsSection = new LinearLayout(this);
        settingsSection.setOrientation(LinearLayout.VERTICAL);
        settingsSection.addView(section("Casting"));
        keepScreen = toggle("Keep the screen on while casting");
        keepScreen.setOnCheckedChangeListener((b, on) -> prefs.edit()
                .putBoolean(CameraService.PREF_KEEP_SCREEN_ON, on).apply());
        settingsSection.addView(keepScreen);
        settingsSection.addView(hint("Dimmed. Android stops a cast when the phone locks."));
        castFullScreen = toggle("Open casts in full screen");
        castFullScreen.setOnCheckedChangeListener((b, on) -> prefs.edit()
                .putBoolean(CameraService.PREF_CAST_FULL_SCREEN, on).apply());
        settingsSection.addView(castFullScreen);
        settingsSection.addView(hint("Off: the cast shows in the Phone widget on the Tazama home screen."));
        power = setupRow("Turn off Tazama Link",
                "The TV can't reach the phone until you turn it on again.", "Turn off", v -> togglePower());
        settingsSection.addView(power);
        col.addView(settingsSection);

        ScrollView scroll = new ScrollView(this);
        scroll.addView(col);
        scroll.setOnApplyWindowInsetsListener((v, insets) -> {
            android.graphics.Insets bars = insets.getInsets(WindowInsets.Type.systemBars());
            v.setPadding(bars.left, bars.top, bars.right, bars.bottom);
            return insets;
        });
        setContentView(scroll);

        if (hasPermissions()) startCameraService();
        else requestPermissions(permissions(), REQ_PERMISSIONS);
    }

    @Override
    protected void onResume() {
        super.onResume();
        CameraService.uiListener = this::refresh;
        if (cameraDenied && hasPermissions()) {
            cameraDenied = false;
            startCameraService();
        }
        refresh();
    }

    @Override
    protected void onPause() {
        super.onPause();
        CameraService.uiListener = null;
        headline.removeCallbacks(tick);
    }

    private String[] permissions() {
        List<String> p = new ArrayList<>();
        p.add(Manifest.permission.CAMERA);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) p.add(Manifest.permission.POST_NOTIFICATIONS);
        return p.toArray(new String[0]);
    }

    private boolean hasPermissions() {
        return checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED;
    }

    @Override
    public void onRequestPermissionsResult(int requestCode, String[] perms, int[] results) {
        if (hasPermissions()) startCameraService();
        else cameraDenied = !shouldShowRequestPermissionRationale(Manifest.permission.CAMERA);
        refresh();
    }

    private void startCameraService() {
        startForegroundService(new Intent(this, CameraService.class));
        headline.postDelayed(this::refresh, 300);
    }

    private interface TvChoice {
        void chosen(String tvId);
    }

    private void pickTv(TvChoice choice) {
        uiProblem = "";
        if (!hasPermissions()) {
            requestPermissions(permissions(), REQ_PERMISSIONS);
            return;
        }
        if (!CameraService.running) startCameraService();
        List<String[]> tvs = store.list();
        if (tvs.isEmpty()) {
            uiProblem = "Pair with a TV first.";
            refresh();
        } else if (tvs.size() == 1) {
            choice.chosen(tvs.get(0)[0]);
        } else {
            String[] names = new String[tvs.size()];
            for (int i = 0; i < names.length; i++) names[i] = tvs.get(i)[1];
            new AlertDialog.Builder(this).setTitle("Which TV?")
                    .setItems(names, (d, i) -> choice.chosen(tvs.get(i)[0])).show();
        }
    }

    /** Picks the source on the phone and, unless the TV is already showing it, wakes the TV to open it. */
    private void showOnTv(String tvId, boolean cast) {
        if (!cast) {
            startService(new Intent(this, CameraService.class).setAction(CameraService.ACTION_SHOW_CAMERA));
        }
        boolean connected = CameraService.tvConnected;
        if (connected && !cast) {
            headline.postDelayed(this::refresh, 300);
            return;
        }
        // A cast always wakes the TV: a TV that went to sleep can still look connected for a few seconds,
        // and waking a TV that is already on only brings the picture to the front.
        waking = !connected;
        refresh();
        boolean full = !cast || getSharedPreferences(CameraService.PREFS, MODE_PRIVATE)
                .getBoolean(CameraService.PREF_CAST_FULL_SCREEN, false);
        TvWaker.wake(this, store, tvId, full, (ok, msg) -> {
            if (connected) {
                refresh();
            } else if (ok) {
                // The TV connects back in a moment; keep saying so until it does.
                headline.postDelayed(() -> {
                    waking = false;
                    refresh();
                }, 10_000);
            } else {
                waking = false;
                uiProblem = msg;
            }
            refresh();
        });
    }

    @Override
    protected void onActivityResult(int requestCode, int resultCode, Intent data) {
        super.onActivityResult(requestCode, resultCode, data);
        if (requestCode == REQ_CAST && resultCode == RESULT_OK && data != null) {
            startService(new Intent(this, CameraService.class).setAction(CameraService.ACTION_CAST)
                    .putExtra("code", resultCode).putExtra("data", data).putExtra("tv", pendingTv));
            headline.postDelayed(this::refresh, 500);
            if (pendingTv != null) showOnTv(pendingTv, true);
        }
        pendingTv = null;
    }

    private void togglePower() {
        if (CameraService.running) {
            startService(new Intent(this, CameraService.class).setAction(CameraService.ACTION_STOP));
        } else if (hasPermissions()) {
            startCameraService();
        } else {
            requestPermissions(permissions(), REQ_PERMISSIONS);
        }
        headline.postDelayed(this::refresh, 300);
    }

    private void refresh() {
        String notice = CameraService.pairingNotice;
        if (!notice.isEmpty()) {
            CameraService.pairingNotice = "";
            codeEntered = false;
            if (notice.startsWith("Paired with")) Toast.makeText(this, notice, Toast.LENGTH_LONG).show();
            else uiProblem = notice;
        }
        boolean pairing = store.pendingCode() != null;
        if (codeEntered && !pairing) {
            codeEntered = false;
            uiProblem = "No TV answered the code. Check that the TV still shows it and try again.";
        }
        headline.removeCallbacks(tick);
        if (pairing) headline.postDelayed(tick, 2000);

        actions.removeAllViews();
        List<String[]> tvs = store.list();
        boolean running = CameraService.running;
        boolean connected = CameraService.tvConnected;
        String source = CameraService.source;

        if (!hasPermissions()) {
            if (cameraDenied) {
                show("Camera access is off", "Turn on Camera for Tazama Link in the app's settings.");
                primary("Open app settings", v -> openAppSettings());
            } else {
                show("Camera access needed", "Tazama Link shows the phone's camera or screen on your TV.");
                primary("Allow camera", v -> requestPermissions(permissions(), REQ_PERMISSIONS));
            }
        } else if (pairing && running) {
            show("Pairing…", "Keep the code on the TV screen. It connects within a few seconds.");
            secondary("Cancel", v -> {
                codeEntered = false;
                store.clearPendingCode();
                send(CameraService.ACTION_PAIRING);
            });
        } else if (tvs.isEmpty()) {
            show("Pair with your TV", PAIR_HINT);
            primary("Scan TV code", v -> scan());
            secondary("Enter code instead", v -> enterCode());
        } else if (!running) {
            show("Off", "The TV can't reach the phone. After a phone restart, open this app once.");
            primary("Turn on", v -> togglePower());
        } else if (waking && !connected) {
            show("Waking the TV…", "The TV turns on and opens the picture by itself.");
        } else if (CameraService.resumeCastPending) {
            show("Casting paused", "Android stops a cast when the phone locks. The TV is waiting.");
            primary("Continue casting", v -> startActivity(new Intent(this, CastPromptActivity.class)));
            secondary("Stop casting", v -> send(CameraService.ACTION_RESUME_DECLINED));
        } else if (CameraService.casting) {
            show(connected ? "Casting your screen" : "Waking the TV…", tvLine(tvs, CameraService.castTvId));
            primary("Stop casting", v -> send(CameraService.ACTION_STOP_CAST));
            if (!prefs.getBoolean(CameraService.PREF_CAST_FULL_SCREEN, false)) {
                secondary("Show full screen on the TV", v -> castTarget(this::fullScreenOnTv));
            }
            secondary("Show the camera instead", v -> pickTv(tv -> showOnTv(tv, false)));
        } else if (connected && "camera".equals(source)) {
            show("Camera on the TV", tvLine(tvs, null));
            primary("Stop camera", v -> send(CameraService.ACTION_PAUSE));
            secondary("Cast the screen instead", v -> pickTv(this::askCast));
        } else if (connected && "paused".equals(source)) {
            show("Paused", "The TV is still open but shows no picture.");
            primary("Show camera", v -> pickTv(tv -> showOnTv(tv, false)));
            secondary("Cast screen", v -> pickTv(this::askCast));
        } else {
            show("Ready", tvLine(tvs, null));
            primary("Show camera on TV", v -> pickTv(tv -> showOnTv(tv, false)));
            secondary("Cast screen to TV", v -> pickTv(this::askCast));
        }

        // A service error wins over an older one from this screen; both clear once things work again.
        String trouble = !CameraService.problem.isEmpty() ? CameraService.problem : uiProblem;
        problemLine.setText(trouble);
        problemLine.setVisibility(trouble.isEmpty() ? View.GONE : View.VISIBLE);

        boolean setUp = hasPermissions() && !tvs.isEmpty();
        PowerManager pm = getSystemService(PowerManager.class);
        boolean needBattery = setUp && !pm.isIgnoringBatteryOptimizations(getPackageName());
        boolean needOverlay = setUp && !Settings.canDrawOverlays(this);
        battery.setVisibility(needBattery ? View.VISIBLE : View.GONE);
        overlay.setVisibility(needOverlay ? View.VISIBLE : View.GONE);
        setupSection.setVisibility(needBattery || needOverlay ? View.VISIBLE : View.GONE);
        tvSection.setVisibility(setUp ? View.VISIBLE : View.GONE);
        settingsSection.setVisibility(setUp ? View.VISIBLE : View.GONE);
        power.setVisibility(running ? View.VISIBLE : View.GONE);
        keepScreen.setChecked(prefs.getBoolean(CameraService.PREF_KEEP_SCREEN_ON, true));
        castFullScreen.setChecked(prefs.getBoolean(CameraService.PREF_CAST_FULL_SCREEN, false));

        paired.removeAllViews();
        for (String[] tv : tvs) {
            LinearLayout row = new LinearLayout(this);
            row.setGravity(Gravity.CENTER_VERTICAL);
            TextView name = text(tv[1]);
            row.addView(name, new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1));
            row.addView(flatButton("Remove", v -> new AlertDialog.Builder(this)
                    .setTitle("Remove " + tv[1] + "?")
                    .setMessage("You need to pair again to use it.")
                    .setPositiveButton("Remove", (d, w) -> {
                        store.remove(tv[0]);
                        refresh();
                    })
                    .setNegativeButton("Cancel", null)
                    .show()));
            paired.addView(row);
        }
    }

    private void show(String head, String sub) {
        headline.setText(head);
        detail.setText(sub);
        detail.setVisibility(sub.isEmpty() ? View.GONE : View.VISIBLE);
    }

    private static final String PAIR_HINT =
            "On the TV, open Settings › Tazama Link › Open camera view. It shows a QR code.";

    /** The TV's name when it is clear which one; otherwise how many are paired. */
    private String tvLine(List<String[]> tvs, String tvId) {
        for (String[] tv : tvs) {
            if (tv[0].equals(tvId)) return "To " + tv[1];
        }
        if (tvs.size() == 1) return tvs.get(0)[1];
        return tvs.size() + " TVs paired";
    }

    /** The TV the cast goes to, or a choice when that is not known. */
    private void castTarget(TvChoice choice) {
        String tv = CameraService.castTvId;
        if (tv != null && store.keyFor(tv) != null) choice.chosen(tv);
        else pickTv(choice);
    }

    private void send(String action) {
        uiProblem = "";
        startService(new Intent(this, CameraService.class).setAction(action));
        headline.postDelayed(this::refresh, 300);
    }

    /** Opens the cast full screen on the TV, whatever the setting says. */
    private void fullScreenOnTv(String tvId) {
        TvWaker.wake(this, store, tvId, true, (ok, msg) -> {
            uiProblem = ok ? "" : msg;
            refresh();
        });
    }

    private void askCast(String tvId) {
        pendingTv = tvId;
        startActivityForResult(getSystemService(MediaProjectionManager.class).createScreenCaptureIntent(), REQ_CAST);
    }

    private void pairDialog() {
        new AlertDialog.Builder(this)
                .setTitle("Pair a TV")
                .setMessage(PAIR_HINT)
                .setPositiveButton("Scan TV code", (d, w) -> scan())
                .setNeutralButton("Enter code", (d, w) -> enterCode())
                .setNegativeButton("Cancel", null)
                .show();
    }

    private void scan() {
        GmsBarcodeScannerOptions options = new GmsBarcodeScannerOptions.Builder()
                .setBarcodeFormats(Barcode.FORMAT_QR_CODE)
                .build();
        GmsBarcodeScanning.getClient(this, options).startScan()
                .addOnSuccessListener(barcode -> onScanned(barcode.getRawValue()))
                .addOnFailureListener(e -> {
                    uiProblem = "The scanner could not start (" + e.getMessage() + "). Enter the code instead.";
                    refresh();
                });
    }

    private void onScanned(String text) {
        if (text == null) return;
        String tv = store.pairFromQr(text);
        uiProblem = tv == null ? "That is not a Tazama TV code. Scan the QR code in the TV's camera view." : "";
        if (tv != null) Toast.makeText(this, "Paired with " + tv, Toast.LENGTH_LONG).show();
        if (tv != null && !CameraService.running && hasPermissions()) startCameraService();
        refresh();
    }

    private void enterCode() {
        EditText input = new EditText(this);
        input.setInputType(InputType.TYPE_CLASS_NUMBER);
        input.setHint("6-digit code from the TV");
        input.setFilters(new android.text.InputFilter[]{new android.text.InputFilter.LengthFilter(6)});
        AlertDialog dialog = new AlertDialog.Builder(this)
                .setTitle("Enter the code shown on the TV")
                .setView(wrapInput(input))
                .setPositiveButton("Pair", null)
                .setNegativeButton("Cancel", null)
                .create();
        dialog.setOnShowListener(d -> {
            Button pair = dialog.getButton(AlertDialog.BUTTON_POSITIVE);
            pair.setEnabled(false);
            input.addTextChangedListener(new android.text.TextWatcher() {
                @Override public void beforeTextChanged(CharSequence c, int a, int b, int n) {}
                @Override public void onTextChanged(CharSequence c, int a, int b, int n) {}
                @Override public void afterTextChanged(android.text.Editable e) {
                    pair.setEnabled(e.length() == 6);
                }
            });
            pair.setOnClickListener(v -> {
                store.setPendingCode(input.getText().toString());
                codeEntered = true;
                uiProblem = "";
                if (CameraService.running) {
                    startService(new Intent(this, CameraService.class).setAction(CameraService.ACTION_PAIRING));
                } else if (hasPermissions()) {
                    startCameraService();
                }
                dialog.dismiss();
                refresh();
            });
        });
        dialog.getWindow().setSoftInputMode(android.view.WindowManager.LayoutParams.SOFT_INPUT_STATE_VISIBLE);
        dialog.show();
        input.requestFocus();
    }

    /** "Display over other apps" lets the service open the cast dialog by itself once the phone is unlocked. */
    private void askOverlay() {
        new AlertDialog.Builder(this)
                .setTitle("Continue casting after unlocking")
                .setMessage("Android stops a cast when the phone locks. With \"Display over other apps\" allowed, "
                        + "Tazama Link asks to cast again as soon as you unlock, so it is one tap. Without it you "
                        + "get a notification to tap instead.")
                .setPositiveButton("Allow", (d, w) -> {
                    try {
                        startActivity(new Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                                Uri.parse("package:" + getPackageName())));
                    } catch (Exception e) {
                        startActivity(new Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION));
                    }
                })
                .setNegativeButton("Not now", null)
                .show();
    }

    private void askBattery() {
        try {
            startActivity(new Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                    Uri.parse("package:" + getPackageName())));
        } catch (Exception e) {
            startActivity(new Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS));
        }
    }

    private void openAppSettings() {
        startActivity(new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.parse("package:" + getPackageName())));
    }

    private TextView section(String s) {
        TextView t = new TextView(this);
        t.setText(s);
        t.setTextSize(13);
        t.setAllCaps(true);
        t.setLetterSpacing(0.06f);
        t.setTypeface(Typeface.DEFAULT_BOLD);
        t.setTextColor(attrColor(android.R.attr.textColorSecondary, 0xFF888888));
        t.setPadding(0, dp(28), 0, dp(4));
        return t;
    }

    private TextView text(String s) {
        TextView t = new TextView(this);
        t.setText(s);
        t.setTextSize(15);
        t.setPadding(0, dp(4), 0, dp(4));
        return t;
    }

    private TextView muted(String s) {
        TextView t = text(s);
        t.setTextColor(attrColor(android.R.attr.textColorSecondary, 0xFF888888));
        return t;
    }

    private TextView hint(String s) {
        TextView t = muted(s);
        t.setTextSize(13);
        t.setPadding(0, 0, 0, dp(8));
        return t;
    }

    private Switch toggle(String title) {
        Switch sw = new Switch(this);
        sw.setText(title);
        sw.setTextSize(15);
        sw.setPadding(0, dp(8), 0, dp(2));
        return sw;
    }

    /** A title and a line of explanation, with one action on the right. */
    private View setupRow(String title, String sub, String action, View.OnClickListener l) {
        LinearLayout row = new LinearLayout(this);
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setPadding(0, dp(4), 0, dp(4));
        LinearLayout texts = new LinearLayout(this);
        texts.setOrientation(LinearLayout.VERTICAL);
        TextView t = text(title);
        t.setPadding(0, 0, 0, 0);
        texts.addView(t);
        TextView d = muted(sub);
        d.setTextSize(13);
        d.setPadding(0, 0, 0, 0);
        texts.addView(d);
        row.addView(texts, new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1));
        row.addView(flatButton(action, l));
        return row;
    }

    private void primary(String label, View.OnClickListener l) {
        Button b = new Button(this);
        b.setText(label);
        b.setAllCaps(false);
        b.setOnClickListener(l);
        actions.addView(b);
    }

    private void secondary(String label, View.OnClickListener l) {
        actions.addView(flatButton(label, l));
    }

    private Button flatButton(String label, View.OnClickListener l) {
        Button b = new Button(this, null, android.R.attr.borderlessButtonStyle);
        b.setText(label);
        b.setAllCaps(false);
        b.setOnClickListener(l);
        return b;
    }

    private View wrapInput(EditText input) {
        LinearLayout box = new LinearLayout(this);
        box.setPadding(dp(20), dp(8), dp(20), 0);
        box.addView(input, new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT));
        return box;
    }

    private LinearLayout.LayoutParams wrap() {
        return new LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT);
    }

    private int attrColor(int attr, int fallback) {
        TypedArray a = obtainStyledAttributes(new int[]{attr});
        try {
            return a.getColor(0, fallback);
        } finally {
            a.recycle();
        }
    }

    private int dp(int v) {
        return Math.round(v * getResources().getDisplayMetrics().density);
    }
}
