package com.jryolsn.tazama.camera;

import android.Manifest;
import android.app.Activity;
import android.app.AlertDialog;
import android.content.Intent;
import android.content.pm.PackageManager;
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
    private TextView headline;
    private TextView detail;
    private LinearLayout actions;
    private LinearLayout tvSection;
    private LinearLayout paired;
    private Button battery;
    private Button overlay;
    private Button keepScreen;
    private Button castView;
    private Button power;
    private String pendingTv;
    private boolean waking;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        store = new PairingStore(this);

        LinearLayout col = new LinearLayout(this);
        col.setOrientation(LinearLayout.VERTICAL);
        int pad = dp(20);
        col.setPadding(pad, pad, pad, pad);

        TextView title = new TextView(this);
        title.setText("Tazama Link");
        title.setTextSize(26);
        title.setTypeface(Typeface.DEFAULT_BOLD);
        col.addView(title);

        headline = new TextView(this);
        headline.setTextSize(20);
        headline.setPadding(0, dp(16), 0, 0);
        col.addView(headline);
        detail = text("");
        detail.setPadding(0, dp(2), 0, dp(12));
        col.addView(detail);

        // Rebuilt on every refresh so only the actions that fit the current state are shown.
        actions = new LinearLayout(this);
        actions.setOrientation(LinearLayout.VERTICAL);
        col.addView(actions);

        tvSection = new LinearLayout(this);
        tvSection.setOrientation(LinearLayout.VERTICAL);
        tvSection.addView(section("TVs"));
        paired = new LinearLayout(this);
        paired.setOrientation(LinearLayout.VERTICAL);
        tvSection.addView(paired);
        tvSection.addView(button("Pair another TV", v -> pairDialog()));
        col.addView(tvSection);

        battery = button("Allow running in the background", v -> askBattery());
        col.addView(battery);
        overlay = button("Continue casting by itself after unlocking", v -> askOverlay());
        col.addView(overlay);
        keepScreen = button("", v -> {
            android.content.SharedPreferences prefs = getSharedPreferences(CameraService.PREFS, MODE_PRIVATE);
            prefs.edit().putBoolean(CameraService.PREF_KEEP_SCREEN_ON,
                    !prefs.getBoolean(CameraService.PREF_KEEP_SCREEN_ON, true)).apply();
            refresh();
        });
        col.addView(keepScreen);
        castView = button("", v -> {
            android.content.SharedPreferences prefs = getSharedPreferences(CameraService.PREFS, MODE_PRIVATE);
            prefs.edit().putBoolean(CameraService.PREF_CAST_FULL_SCREEN,
                    !prefs.getBoolean(CameraService.PREF_CAST_FULL_SCREEN, false)).apply();
            refresh();
        });
        col.addView(castView);
        power = button("Turn off", v -> togglePower());
        col.addView(power);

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
        refresh();
    }

    @Override
    protected void onPause() {
        super.onPause();
        CameraService.uiListener = null;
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
        if (!hasPermissions()) {
            requestPermissions(permissions(), REQ_PERMISSIONS);
            return;
        }
        if (!CameraService.running) startCameraService();
        List<String[]> tvs = store.list();
        if (tvs.isEmpty()) {
            Toast.makeText(this, "Pair with a TV first.", Toast.LENGTH_LONG).show();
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
                Toast.makeText(this, msg, Toast.LENGTH_LONG).show();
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
            Toast.makeText(this, notice, Toast.LENGTH_LONG).show();
        }
        actions.removeAllViews();
        List<String[]> tvs = store.list();
        boolean running = CameraService.running;
        boolean connected = CameraService.tvConnected;
        String source = CameraService.source;

        if (!hasPermissions()) {
            show("Camera access needed", "Tazama Link streams the camera to your TV.");
            actions.addView(button("Allow camera", v -> requestPermissions(permissions(), REQ_PERMISSIONS)));
        } else if (tvs.isEmpty()) {
            show("Pair with your TV", "On the TV, open Phone camera in Tazama. It shows a QR code.");
            actions.addView(button("Scan TV code", v -> scan()));
            actions.addView(button("Enter code instead", v -> enterCode()));
        } else if (!running) {
            show("Off", "The TV can't reach the phone. After a phone restart, open this app once.");
            actions.addView(button("Turn on", v -> togglePower()));
        } else if (waking && !connected) {
            show("Waking the TV…", "The TV turns on and opens the picture by itself.");
        } else if (CameraService.resumeCastPending) {
            show("Casting paused", "Android stops a cast when the phone locks. The TV is waiting.");
            actions.addView(button("Continue casting", v -> startActivity(new Intent(this, CastPromptActivity.class))));
            actions.addView(button("Stop casting", v -> send(CameraService.ACTION_RESUME_DECLINED)));
        } else if (CameraService.casting) {
            show(connected ? "Casting your screen" : "Waking the TV…", tvNameLine(tvs));
            actions.addView(button("Show full screen on the TV", v -> pickTv(this::fullScreenOnTv)));
            actions.addView(button("Stop casting", v -> send(CameraService.ACTION_STOP_CAST)));
            actions.addView(button("Show camera instead", v -> pickTv(tv -> showOnTv(tv, false))));
        } else if (connected && "camera".equals(source)) {
            show("Camera on TV", tvNameLine(tvs));
            actions.addView(button("Stop camera", v -> send(CameraService.ACTION_PAUSE)));
            actions.addView(button("Cast screen instead", v -> pickTv(this::askCast)));
        } else if (connected && "paused".equals(source)) {
            show("Paused", "The TV is still open but shows no picture.");
            actions.addView(button("Show camera", v -> pickTv(tv -> showOnTv(tv, false))));
            actions.addView(button("Cast screen", v -> pickTv(this::askCast)));
        } else {
            show("Ready", tvNameLine(tvs));
            actions.addView(button("Show camera on TV", v -> pickTv(tv -> showOnTv(tv, false))));
            actions.addView(button("Cast screen to TV", v -> pickTv(this::askCast)));
        }

        boolean setUp = hasPermissions() && !tvs.isEmpty();
        tvSection.setVisibility(setUp ? View.VISIBLE : View.GONE);
        power.setVisibility(setUp && running ? View.VISIBLE : View.GONE);
        PowerManager pm = getSystemService(PowerManager.class);
        battery.setVisibility(setUp && !pm.isIgnoringBatteryOptimizations(getPackageName()) ? View.VISIBLE : View.GONE);
        overlay.setVisibility(setUp && !Settings.canDrawOverlays(this) ? View.VISIBLE : View.GONE);
        keepScreen.setVisibility(setUp ? View.VISIBLE : View.GONE);
        castView.setVisibility(setUp ? View.VISIBLE : View.GONE);
        castView.setText("A cast opens on the TV in: " + (getSharedPreferences(CameraService.PREFS, MODE_PRIVATE)
                .getBoolean(CameraService.PREF_CAST_FULL_SCREEN, false) ? "full screen" : "the Tazama Phone widget"));
        keepScreen.setText("Keep the screen on while casting: "
                + (getSharedPreferences(CameraService.PREFS, MODE_PRIVATE)
                .getBoolean(CameraService.PREF_KEEP_SCREEN_ON, true) ? "on" : "off"));

        paired.removeAllViews();
        for (String[] tv : tvs) {
            LinearLayout row = new LinearLayout(this);
            row.setGravity(Gravity.CENTER_VERTICAL);
            TextView name = text(tv[1]);
            row.addView(name, new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1));
            row.addView(button("Remove", v -> new AlertDialog.Builder(this)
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

    private String tvNameLine(List<String[]> tvs) {
        return tvs.size() == 1 ? tvs.get(0)[1] : "";
    }

    private void send(String action) {
        startService(new Intent(this, CameraService.class).setAction(action));
        headline.postDelayed(this::refresh, 300);
    }

    /** Opens the cast full screen on the TV, whatever the setting says. */
    private void fullScreenOnTv(String tvId) {
        TvWaker.wake(this, store, tvId, true, (ok, msg) -> {
            if (!ok) Toast.makeText(this, msg, Toast.LENGTH_LONG).show();
        });
    }

    private void askCast(String tvId) {
        pendingTv = tvId;
        startActivityForResult(getSystemService(MediaProjectionManager.class).createScreenCaptureIntent(), REQ_CAST);
    }

    private void pairDialog() {
        new AlertDialog.Builder(this)
                .setTitle("Pair a TV")
                .setMessage("On the TV, open Phone camera in Tazama. It shows a QR code.")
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
                .addOnFailureListener(e -> Toast.makeText(this,
                        "The scanner could not start (" + e.getMessage() + "). Use \"Enter code instead\".",
                        Toast.LENGTH_LONG).show());
    }

    private void onScanned(String text) {
        if (text == null) return;
        String tv = store.pairFromQr(text);
        Toast.makeText(this, tv == null ? "That is not a Tazama TV code." : "Paired with " + tv, Toast.LENGTH_LONG).show();
        if (tv != null && !CameraService.running && hasPermissions()) startCameraService();
        refresh();
    }

    private void enterCode() {
        EditText input = new EditText(this);
        input.setInputType(InputType.TYPE_CLASS_NUMBER);
        input.setHint("6-digit code from the TV");
        new AlertDialog.Builder(this)
                .setTitle("Enter the code shown on the TV")
                .setView(input)
                .setPositiveButton("Pair", (d, w) -> {
                    String code = input.getText().toString().replaceAll("\\D", "");
                    if (code.length() != 6) {
                        Toast.makeText(this, "The code has 6 digits.", Toast.LENGTH_LONG).show();
                        return;
                    }
                    store.setPendingCode(code);
                    if (CameraService.running) {
                        startService(new Intent(this, CameraService.class).setAction(CameraService.ACTION_PAIRING));
                    } else if (hasPermissions()) {
                        startCameraService();
                    }
                    Toast.makeText(this, "Done. Keep the TV on the pairing screen; it connects within a few seconds.",
                            Toast.LENGTH_LONG).show();
                })
                .setNegativeButton("Cancel", null)
                .show();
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

    private TextView section(String s) {
        TextView t = new TextView(this);
        t.setText(s);
        t.setTextSize(18);
        t.setTypeface(Typeface.DEFAULT_BOLD);
        t.setPadding(0, dp(24), 0, dp(6));
        return t;
    }

    private TextView text(String s) {
        TextView t = new TextView(this);
        t.setText(s);
        t.setTextSize(15);
        t.setPadding(0, dp(4), 0, dp(4));
        return t;
    }

    private Button button(String label, View.OnClickListener l) {
        Button b = new Button(this);
        b.setText(label);
        b.setAllCaps(false);
        b.setOnClickListener(l);
        return b;
    }

    private int dp(int v) {
        return Math.round(v * getResources().getDisplayMetrics().density);
    }
}
