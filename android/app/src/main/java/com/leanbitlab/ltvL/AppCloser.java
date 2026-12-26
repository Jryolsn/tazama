package com.omeda.arc;

import android.accessibilityservice.AccessibilityService;
import android.content.Intent;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.content.res.Resources;
import android.graphics.Color;
import android.graphics.PixelFormat;
import android.graphics.drawable.GradientDrawable;
import android.net.Uri;
import android.os.Handler;
import android.os.SystemClock;
import android.provider.Settings;
import android.view.Gravity;
import android.view.View;
import android.view.WindowManager;
import android.view.accessibility.AccessibilityNodeInfo;
import android.widget.FrameLayout;
import android.widget.TextView;

import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Deque;
import java.util.HashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;

/**
 * Closes apps the way a person would: since Android 14 an app may only end its own processes, so the
 * accessibility service opens each app's page in TV Settings and presses "Force stop" and then "OK".
 * A dark layer covers the screen meanwhile. The labels are read from the Settings app itself, so they match
 * the TV's language. Before pressing anything it checks that the page shows that app's name.
 */
final class AppCloser {
    interface Done {
        void onDone(Map<String, Object> outcome);
    }

    private static final String[] SETTINGS_PACKAGES = {"com.android.tv.settings", "com.android.settings"};
    private static final String[] FORCE_STOP_NAMES = {
            "device_apps_app_management_force_stop", "force_stop", "app_force_stop"};
    private static final String[] OK_NAMES = {"settings_ok", "okay", "ok", "dlg_ok", "force_stop_confirm"};
    private static final String[] FORCE_STOP_FALLBACK = {"Force stop", "Tvångsstoppa", "Tvinga stopp", "Framtvinga stopp"};
    private static final long POLL_MS = 200;
    private static final long PER_APP_MS = 6_000;

    private final AccessibilityService service;
    private final Handler handler;
    private final Deque<String> queue = new ArrayDeque<>();
    private final List<String> closed = new ArrayList<>();
    private final List<String> failed = new ArrayList<>();
    private Set<String> forceStopLabels;
    private Set<String> okLabels;
    private Done done;
    private boolean returnHome;
    private int total;
    private String current;
    private String currentLabel;
    private int step;
    private long stepStarted;
    private long appStarted;
    private View cover;
    private TextView coverText;

    AppCloser(AccessibilityService service, Handler handler) {
        this.service = service;
        this.handler = handler;
    }

    boolean isBusy() {
        return done != null;
    }

    void close(List<String> packages, boolean returnHome, Done done) {
        if (this.done != null) {
            done.onDone(Map.of("closed", 0, "failed", packages.size(), "busy", true));
            return;
        }
        loadLabels();
        Set<String> unique = new LinkedHashSet<>(packages);
        unique.remove(service.getPackageName());
        for (String s : SETTINGS_PACKAGES) unique.remove(s);
        queue.clear();
        queue.addAll(unique);
        closed.clear();
        failed.clear();
        total = queue.size();
        this.returnHome = returnHome;
        this.done = done;
        if (total == 0) {
            finish();
            return;
        }
        showCover();
        next();
    }

    void cancel() {
        handler.removeCallbacks(poll);
        removeCover();
        done = null;
    }

    private void next() {
        current = queue.poll();
        if (current == null) {
            finish();
            return;
        }
        currentLabel = labelOf(current);
        if (coverText != null) {
            coverText.setText(currentLabel + "  \u00B7  " + (closed.size() + failed.size() + 1) + "/" + total);
        }
        step = 0;
        appStarted = stepStarted = SystemClock.elapsedRealtime();
        try {
            service.startActivity(new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
                    .setData(Uri.fromParts("package", current, null))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TASK
                            | Intent.FLAG_ACTIVITY_NO_ANIMATION | Intent.FLAG_ACTIVITY_EXCLUDE_FROM_RECENTS));
        } catch (RuntimeException e) {
            failed.add(current);
            next();
            return;
        }
        handler.postDelayed(poll, POLL_MS * 2);
    }

    private final Runnable poll = this::tick;

    /** step 0: find and press "Force stop"; 1: press "OK"; 2: wait a moment for the stop to go through. */
    private void tick() {
        long now = SystemClock.elapsedRealtime();
        if (now - appStarted > PER_APP_MS) {
            failed.add(current);
            next();
            return;
        }
        AccessibilityNodeInfo root = service.getRootInActiveWindow();
        if (step == 2) {
            if (now - stepStarted > 500) {
                closed.add(current);
                RecentApps.forget(service, current);
                next();
                return;
            }
        } else if (root != null && isSettings(root)) {
            if (step == 0 && hasText(root, currentLabel)) {
                AccessibilityNodeInfo button = find(root, forceStopLabels);
                if (button != null) {
                    if (!button.isEnabled()) {
                        // Already stopped: Settings greys the button out.
                        closed.add(current);
                        RecentApps.forget(service, current);
                        next();
                        return;
                    }
                    if (click(button)) {
                        step = 1;
                        stepStarted = now;
                    }
                }
            } else if (step == 1) {
                AccessibilityNodeInfo ok = find(root, okLabels);
                if (ok != null && click(ok)) {
                    step = 2;
                    stepStarted = now;
                }
            }
        }
        handler.postDelayed(poll, POLL_MS);
    }

    private void finish() {
        handler.removeCallbacks(poll);
        Done callback = done;
        done = null;
        if (total > 0 && returnHome) {
            service.startActivity(new Intent(service, MainActivity.class)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_NO_ANIMATION));
        }
        // Let Tazama draw before the cover lifts, so Settings doesn't flash.
        handler.postDelayed(this::removeCover, total > 0 ? 400 : 0);
        Map<String, Object> outcome = new HashMap<>();
        outcome.put("closed", closed.size());
        outcome.put("failed", failed.size());
        outcome.put("failedPackages", new ArrayList<>(failed));
        if (callback != null) callback.onDone(outcome);
    }

    private boolean isSettings(AccessibilityNodeInfo root) {
        CharSequence pkg = root.getPackageName();
        if (pkg == null) return false;
        for (String s : SETTINGS_PACKAGES) if (s.contentEquals(pkg)) return true;
        return false;
    }

    private static boolean click(AccessibilityNodeInfo node) {
        AccessibilityNodeInfo n = node;
        while (n != null && !n.isClickable()) n = n.getParent();
        if (n == null) n = node;
        return n.performAction(AccessibilityNodeInfo.ACTION_CLICK);
    }

    private static boolean hasText(AccessibilityNodeInfo root, String text) {
        if (text == null || text.isEmpty()) return true;
        List<AccessibilityNodeInfo> hits = root.findAccessibilityNodeInfosByText(text);
        return hits != null && !hits.isEmpty();
    }

    /** First node whose whole text is one of [labels], ignoring case. */
    private static AccessibilityNodeInfo find(AccessibilityNodeInfo root, Set<String> labels) {
        for (String label : labels) {
            List<AccessibilityNodeInfo> hits = root.findAccessibilityNodeInfosByText(label);
            if (hits == null) continue;
            for (AccessibilityNodeInfo hit : hits) {
                CharSequence text = hit.getText();
                if (text != null && text.toString().trim().equalsIgnoreCase(label)) return hit;
            }
        }
        return null;
    }

    private void loadLabels() {
        if (forceStopLabels != null) return;
        forceStopLabels = new LinkedHashSet<>();
        okLabels = new LinkedHashSet<>();
        PackageManager pm = service.getPackageManager();
        for (String pkg : SETTINGS_PACKAGES) {
            try {
                Resources res = pm.getResourcesForApplication(pkg);
                addStrings(res, pkg, FORCE_STOP_NAMES, forceStopLabels);
                addStrings(res, pkg, OK_NAMES, okLabels);
            } catch (PackageManager.NameNotFoundException ignored) {
                // not on this TV
            }
        }
        for (String s : FORCE_STOP_FALLBACK) forceStopLabels.add(s);
        okLabels.add(Resources.getSystem().getString(android.R.string.ok));
        okLabels.add("OK");
    }

    private static void addStrings(Resources res, String pkg, String[] names, Set<String> into) {
        for (String name : names) {
            int id = res.getIdentifier(name, "string", pkg);
            if (id == 0) continue;
            try {
                String value = res.getString(id).trim();
                if (!value.isEmpty()) into.add(value);
            } catch (Resources.NotFoundException ignored) {
                // skip
            }
        }
    }

    private String labelOf(String pkg) {
        PackageManager pm = service.getPackageManager();
        try {
            ApplicationInfo info = pm.getApplicationInfo(pkg, 0);
            return pm.getApplicationLabel(info).toString();
        } catch (PackageManager.NameNotFoundException e) {
            return pkg;
        }
    }

    private void showCover() {
        removeCover();
        FrameLayout layer = new FrameLayout(service);
        layer.setBackgroundColor(Color.argb(235, 8, 10, 14));
        TextView text = new TextView(service);
        text.setTextSize(18);
        text.setTextColor(Color.WHITE);
        GradientDrawable bg = new GradientDrawable();
        bg.setColor(Color.argb(255, 26, 30, 38));
        bg.setCornerRadius(28);
        text.setBackground(bg);
        int pad = Math.round(14 * service.getResources().getDisplayMetrics().density);
        text.setPadding(pad * 2, pad, pad * 2, pad);
        layer.addView(text, new FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.WRAP_CONTENT, FrameLayout.LayoutParams.WRAP_CONTENT, Gravity.CENTER));
        WindowManager.LayoutParams params = new WindowManager.LayoutParams(
                WindowManager.LayoutParams.MATCH_PARENT, WindowManager.LayoutParams.MATCH_PARENT,
                WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE | WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE
                        | WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
                PixelFormat.TRANSLUCENT);
        try {
            service.getSystemService(WindowManager.class).addView(layer, params);
            cover = layer;
            coverText = text;
        } catch (RuntimeException ignored) {
            // closing still works, just visibly
        }
    }

    private void removeCover() {
        if (cover == null) return;
        try {
            service.getSystemService(WindowManager.class).removeView(cover);
        } catch (IllegalArgumentException ignored) {
            // already gone
        }
        cover = null;
        coverText = null;
    }
}
