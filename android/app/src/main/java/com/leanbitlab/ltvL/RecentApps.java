package com.omeda.arc;

import android.content.Context;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.os.SystemClock;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;

/**
 * Apps opened since the TV started, newest first. Android TV has no recents screen and won't tell an ordinary
 * app which processes run, so the accessibility service records every app that comes to the front. An entry
 * goes away when Tazama closes the app, and the whole list on reboot.
 */
final class RecentApps {
    private static final String PREFS = "tazama_recent_apps";
    private static final String KEY_LIST = "list";
    private static final String KEY_BOOT = "boot";
    private static final int MAX = 16;
    private static final Set<String> IGNORED = Set.of(
            "com.android.tv.settings", "com.android.settings", "com.google.android.tvlauncher",
            "com.google.android.apps.tv.launcherx", "com.google.android.tungsten.setupwraith",
            "com.android.vending", "com.google.android.katniss", "com.google.android.apps.tv.dreamx");
    private static final Map<String, Boolean> launchable = new HashMap<>();

    private RecentApps() {}

    private static SharedPreferences prefs(Context context) {
        return context.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
    }

    /** Clears the list when the TV has rebooted since it was written. */
    static void onServiceStarted(Context context) {
        long boot = System.currentTimeMillis() - SystemClock.elapsedRealtime();
        long stored = prefs(context).getLong(KEY_BOOT, 0);
        if (Math.abs(boot - stored) > 60_000) {
            prefs(context).edit().putLong(KEY_BOOT, boot).remove(KEY_LIST).apply();
        }
    }

    static void onAppEntered(Context context, String pkg) {
        if (pkg.equals(context.getPackageName()) || IGNORED.contains(pkg) || !isLaunchable(context, pkg)) return;
        List<JSONObject> list = read(context);
        list.removeIf(e -> pkg.equals(e.optString("packageName")));
        JSONObject entry = new JSONObject();
        try {
            entry.put("packageName", pkg);
            entry.put("time", System.currentTimeMillis());
        } catch (JSONException ignored) {
            return;
        }
        list.add(0, entry);
        while (list.size() > MAX) list.remove(list.size() - 1);
        write(context, list);
    }

    static void forget(Context context, String pkg) {
        List<JSONObject> list = read(context);
        if (list.removeIf(e -> pkg.equals(e.optString("packageName")))) write(context, list);
    }

    static void clear(Context context) {
        prefs(context).edit().remove(KEY_LIST).apply();
    }

    /** Package name and last time it was in front (ms since epoch), newest first. */
    static List<Map<String, Object>> list(Context context) {
        List<Map<String, Object>> out = new ArrayList<>();
        PackageManager pm = context.getPackageManager();
        for (JSONObject e : read(context)) {
            String pkg = e.optString("packageName");
            try {
                pm.getPackageInfo(pkg, 0);
            } catch (PackageManager.NameNotFoundException uninstalled) {
                continue;
            }
            Map<String, Object> map = new HashMap<>();
            map.put("packageName", pkg);
            map.put("time", e.optLong("time"));
            out.add(map);
        }
        return out;
    }

    private static boolean isLaunchable(Context context, String pkg) {
        Boolean known = launchable.get(pkg);
        if (known != null) return known;
        PackageManager pm = context.getPackageManager();
        boolean yes = pm.getLeanbackLaunchIntentForPackage(pkg) != null || pm.getLaunchIntentForPackage(pkg) != null;
        launchable.put(pkg, yes);
        return yes;
    }

    private static List<JSONObject> read(Context context) {
        List<JSONObject> list = new ArrayList<>();
        try {
            JSONArray array = new JSONArray(prefs(context).getString(KEY_LIST, "[]"));
            for (int i = 0; i < array.length(); i++) list.add(array.getJSONObject(i));
        } catch (JSONException ignored) {
            // start over
        }
        return list;
    }

    private static void write(Context context, List<JSONObject> list) {
        prefs(context).edit().putString(KEY_LIST, new JSONArray(list).toString()).apply();
    }
}
