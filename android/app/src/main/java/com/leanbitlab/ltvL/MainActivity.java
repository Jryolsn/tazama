/*
 * FLauncher
 * Copyright (C) 2021  Oscar Rojas
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program.  If not, see <https://www.gnu.org/licenses/>.
 */

package com.omeda.arc;

import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.*;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.drawable.BitmapDrawable;
import android.graphics.drawable.Drawable;
import android.net.ConnectivityManager;
import android.net.Uri;
import android.os.Build;
import android.provider.MediaStore;
import android.provider.Settings;
import android.util.Pair;
import android.media.tv.TvContract;
import android.database.Cursor;
import android.Manifest;

import androidx.annotation.NonNull;
import androidx.core.app.ActivityCompat;
import androidx.core.content.FileProvider;
import androidx.annotation.RequiresApi;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.io.ByteArrayOutputStream;
import java.io.File;
import android.os.RemoteException;

import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.EventChannel;
import io.flutter.plugin.common.MethodChannel;

import java.io.ByteArrayOutputStream;
import java.io.Serializable;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CompletionService;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.ExecutorCompletionService;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;

public class MainActivity extends FlutterActivity {
    private final String METHOD_CHANNEL = "me.efesser.flauncher/method";
    private final String APPS_EVENT_CHANNEL = "me.efesser.flauncher/event_apps";
    private final String NETWORK_EVENT_CHANNEL = "me.efesser.flauncher/event_network";
    private final String VPN_EVENT_CHANNEL = "me.efesser.flauncher/event_vpn";
    private final String PHONE_LIVE_EVENT_CHANNEL = "com.jryolsn.tazama/phone_live";
    private PhoneLiveWatcher phoneLive;
    private PhonePreview phonePreview;
    /** Set by LinkWakeService: show the Phone widget's page (a phone started casting). */
    static final String EXTRA_SHOW_PHONE = "com.jryolsn.tazama.SHOW_PHONE";
    private static final String PERMISSION_READ_TV_LISTINGS = "android.permission.READ_TV_LISTINGS";
    private static final int REQUEST_CODE_READ_TV_LISTINGS = 1001;
    private static final String COLUMN_ASPECT_RATIO = "aspect_ratio";
    private static final int REQUEST_PIN = 2001;
    private static final int REQUEST_WEB_PIN = 2002;
    private Intent pendingWebIntent;
    /** Set by the quick panel's "All launcher settings": Arc opens its settings when it shows. */
    static volatile boolean openSettingsOnResume;
    /** Which settings to open on resume: "settings" or "home_assistant". */
    static volatile String openSettingsTarget;
    private MethodChannel.Result pendingPinResult;
    private MethodChannel homeChannel;
    // Blocking channel work (PackageManager drawing, ContentResolver, file I/O) runs here, off the main thread.
    private final ExecutorService io = Executors.newFixedThreadPool(2);
    // Separate pool for per-app icon/banner work so getApplications (running on io) never waits on itself.
    private final ExecutorService appPool = Executors.newFixedThreadPool(3);
    private final android.os.Handler main = new android.os.Handler(android.os.Looper.getMainLooper());
    private static final int MAX_CONTENT_IMAGE_BYTES = 20 * 1024 * 1024;

    @Override
    protected void onActivityResult(int requestCode, int resultCode, Intent data) {
        super.onActivityResult(requestCode, resultCode, data);
        if (requestCode == REQUEST_WEB_PIN) {
            Intent web = pendingWebIntent;
            pendingWebIntent = null;
            if (resultCode == RESULT_OK && web != null) openWebShortcutUnlocked(web);
            return;
        }
        if (requestCode == REQUEST_PIN && pendingPinResult != null) {
            pendingPinResult.success(resultCode == RESULT_OK);
            pendingPinResult = null;
        }
    }

    @Override
    protected void onCreate(android.os.Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        LinkWakeService.start(this);
    }

    @Override
    protected void onStart() {
        super.onStart();
        if (phoneLive != null) phoneLive.setStarted(true);
    }

    @Override
    protected void onStop() {
        if (phoneLive != null) phoneLive.setStarted(false);
        // The home screen asks again when it is shown; meanwhile the phone stops encoding for it.
        if (phonePreview != null) phonePreview.stop();
        super.onStop();
    }

    /** Open text prompt, closed with the activity so the window doesn't leak. */
    private android.app.AlertDialog textPrompt;

    @Override
    protected void onDestroy() {
        if (textPrompt != null && textPrompt.isShowing()) textPrompt.dismiss();
        textPrompt = null;
        io.shutdownNow();
        appPool.shutdownNow();
        super.onDestroy();
    }

    /** Runs work on the io pool and answers on the main thread. */
    private void async(MethodChannel.Result result, java.util.concurrent.Callable<Object> work) {
        try {
            io.execute(() -> {
                try {
                    Object value = work.call();
                    main.post(() -> result.success(value));
                } catch (Throwable e) {
                    main.post(() -> result.error("native", e.toString(), null));
                }
            });
        } catch (java.util.concurrent.RejectedExecutionException e) {
            result.error("native", "activity destroyed", null);
        }
    }

    /** Home pressed while Tazama is the home screen (or brought back by the accessibility service). */
    @Override
    protected void onNewIntent(@NonNull Intent intent) {
        super.onNewIntent(intent);
        if (homeChannel != null && Intent.ACTION_MAIN.equals(intent.getAction())
                && intent.hasCategory(Intent.CATEGORY_HOME)) {
            homeChannel.invokeMethod("home", null);
        }
        if (homeChannel != null && intent.getBooleanExtra(EXTRA_SHOW_PHONE, false)) {
            homeChannel.invokeMethod("phone", null);
        }
    }

    @Override
    public void configureFlutterEngine(@NonNull FlutterEngine flutterEngine) {
        super.configureFlutterEngine(flutterEngine);

        BinaryMessenger messenger = flutterEngine.getDartExecutor().getBinaryMessenger();
        homeChannel = new MethodChannel(messenger, "com.jryolsn.tazama/home");

        new MethodChannel(messenger, METHOD_CHANNEL).setMethodCallHandler((call, result) -> {
            switch (call.method) {
                case "getApplications" -> async(result, this::getApplications);
                case "getApplicationBanner" -> {
                    String pkg = call.arguments();
                    async(result, () -> getApplicationBanner(pkg));
                }
                case "getApplicationIcon" -> {
                    String pkg = call.arguments();
                    async(result, () -> getApplicationIcon(pkg));
                }
                case "applicationExists" -> result.success(applicationExists(call.arguments()));
                case "launchActivityFromAction" -> result.success(launchActivityFromAction(call.arguments()));
                case "launchApp" -> result.success(launchApp(call.arguments()));
                case "openSettings" -> result.success(openSettings());
                case "installApk" -> result.success(installApk(call.arguments()));
                case "requestInstallUnknownAppsPermission" -> {
                    requestInstallUnknownAppsPermission();
                    result.success(null);
                }
                case "openScreensaverSettings" -> result.success(openScreensaverSettings());
                case "openAppInfo" -> result.success(openAppInfo(call.arguments()));
                case "uninstallApp" -> result.success(uninstallApp(call.arguments()));
                case "isDefaultLauncher" -> result.success(isDefaultLauncher());
                case "checkForGetContentAvailability" -> result.success(checkForGetContentAvailability());
                case "startAmbientMode" -> result.success(startAmbientMode());
                case "getActiveNetworkInformation" -> result.success(getActiveNetworkInformation());
                case "appLockGetLocked" -> result.success(new ArrayList<>(AppLockStore.lockedPackages(this)));
                case "appLockSetLocked" -> {
                    AppLockStore.setLocked(this, call.argument("packageName"), Boolean.TRUE.equals(call.argument("locked")));
                    result.success(true);
                }
                case "openPhoneCamera" -> {
                    startActivity(new Intent(this, PhoneCameraActivity.class));
                    result.success(null);
                }
                case "openWebShortcut" -> {
                    boolean keepData = Boolean.TRUE.equals(call.<Boolean>argument("keepData"));
                    // Private shortcuts get their own profile so wiping it leaves kept sign-ins alone.
                    Intent web = new Intent(this, keepData ? WebShortcutActivity.class : WebShortcutPrivateActivity.class)
                            .putExtra(WebShortcutActivity.EXTRA_URL, call.<String>argument("url"))
                            .putExtra(WebShortcutActivity.EXTRA_NAME, call.<String>argument("name"))
                            .putExtra(WebShortcutActivity.EXTRA_KEEP_DATA, keepData)
                            .putExtra(WebShortcutActivity.EXTRA_DESKTOP, Boolean.TRUE.equals(call.<Boolean>argument("desktop")));
                    result.success(openWebShortcut(web, call.argument("packageName")));
                }
                case "consumeOpenSettings" -> {
                    String target = openSettingsOnResume ? (openSettingsTarget == null ? "settings" : openSettingsTarget) : null;
                    result.success(target);
                    openSettingsOnResume = false;
                    openSettingsTarget = null;
                }
                case "appLockHasPin" -> result.success(AppLockStore.hasPin(this));
                case "appLockGetType" -> result.success(AppLockStore.lockType(this));
                case "appLockIsActive" -> result.success(ArcAccessibilityService.isRunning());
                case "recentApps" -> result.success(RecentApps.list(this));
                case "forgetRecentApp" -> {
                    RecentApps.forget(this, call.arguments());
                    result.success(true);
                }
                case "closeApps" -> {
                    List<String> packages = call.argument("packages");
                    Boolean returnHome = call.argument("returnHome");
                    boolean started = ArcAccessibilityService.closeApps(packages, returnHome == null || returnHome,
                            outcome -> runOnUiThread(() -> result.success(outcome)));
                    if (!started) result.success(null);
                }
                case "appLockGetRelockMinutes" -> result.success(AppLockStore.relockMinutes(this));
                case "appLockSetRelockMinutes" -> {
                    AppLockStore.setRelockMinutes(this, call.<Integer>argument("minutes"));
                    result.success(true);
                }
                case "appLockRequestPin" -> {
                    if (pendingPinResult != null) pendingPinResult.success(false);
                    pendingPinResult = result;
                    int mode = "set".equals(call.argument("mode")) ? PinActivity.MODE_SET : PinActivity.MODE_VERIFY;
                    String type = call.argument("type");
                    if (type == null) type = AppLockStore.lockType(this);
                    startActivityForResult(new Intent(this, PinActivity.class)
                            .putExtra(PinActivity.EXTRA_MODE, mode)
                            .putExtra(PinActivity.EXTRA_TYPE, type), REQUEST_PIN);
                }
                case "vpnGetGuarded" -> result.success(new ArrayList<>(VpnGuard.guardedPackages(this)));
                case "vpnSetGuarded" -> {
                    VpnGuard.setGuarded(this, call.argument("packageName"), Boolean.TRUE.equals(call.argument("guarded")));
                    result.success(null);
                }
                case "vpnGetMode" -> result.success(VpnGuard.mode(this));
                case "vpnSetMode" -> {
                    VpnGuard.setMode(this, call.argument("mode"));
                    result.success(null);
                }
                case "vpnGetStatus" -> result.success(VpnGuard.status(this));
                case "vpnGetVpnApps" -> {
                    List<Map<String, String>> apps = new ArrayList<>();
                    for (String pkg : VpnGuard.installedVpnApps(this)) {
                        Map<String, String> app = new HashMap<>();
                        app.put("packageName", pkg);
                        app.put("name", VpnGuard.label(this, pkg));
                        apps.add(app);
                    }
                    result.success(apps);
                }
                case "vpnSetVpnApp" -> {
                    VpnGuard.setVpnApp(this, call.argument("packageName"));
                    result.success(null);
                }
                case "vpnOpenSystemSettings" -> result.success(tryStartActivity(new Intent(Settings.ACTION_VPN_SETTINGS)));
                case "setDimLevel" -> result.success(DimOverlayService.apply(this, call.<Integer>argument("darkness")));
                case "canDrawOverlays" -> result.success(Settings.canDrawOverlays(this));
                case "showNotice" -> result.success(ArcAccessibilityService.showNotice(
                        call.argument("title"), call.argument("message"), call.argument("icon"), call.argument("seconds") == null ? 8 : call.<Integer>argument("seconds"), call.argument("corner")));
                case "promptText" -> textPrompt = TextPrompt.show(this, call.argument("title"), call.argument("message"),
                        call.argument("initial"), Boolean.TRUE.equals(call.argument("secret")), call.argument("kind"), result);
                case "requestOverlayPermission" -> {
                    Intent intent = new Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:" + getPackageName()));
                    result.success(tryStartActivity(intent));
                }
                case "openAccessibilitySettings" ->
                    result.success(tryStartActivity(new Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)));
                case "openWifiSettings" -> result.success(openWifiSettings());
                case "getMediaStoreImages" -> async(result, this::getMediaStoreImages);
                case "getMediaStoreVideos" -> async(result, this::getMediaStoreVideos);
                case "getMediaStoreVideoThumbnail" -> {
                    Number id = call.argument("id");
                    String path = call.argument("path");
                    long videoId = id != null ? id.longValue() : -1;
                    async(result, () -> getMediaStoreVideoThumbnail(videoId, path));
                }
                case "checkMediaPermissions" -> result.success(checkMediaPermissions());
                case "areMediaPermissionsAvailable" -> result.success(areMediaPermissionsAvailable());
                case "requestMediaPermissions" -> {
                    requestMediaPermissions();
                    result.success(null);
                }
                case "checkWatchNextPermission" -> result.success(checkWatchNextPermission());
                case "requestWatchNextPermission" -> {
                    requestWatchNextPermission();
                    result.success(null);
                }
                case "getWatchNextItems" -> {
                    int limit = call.arguments() != null ? (int) call.arguments() : 10;
                    async(result, () -> getWatchNextItems(limit));
                }
                case "launchWatchNextItem" -> {
                    @SuppressWarnings("unchecked")
                    Map<String, Object> args = (Map<String, Object>) call.arguments();
                    if (args != null) {
                        String packageName = (String) args.get("packageName");
                        String contentId = (String) args.get("contentId");
                        String action = (String) args.get("action");
                        result.success(launchWatchNextItem(packageName, contentId, action));
                    } else {
                        result.success(false);
                    }
                }
                case "loadContentUriImage" -> {
                    String contentUri = (String) call.arguments();
                    if (contentUri != null) {
                        async(result, () -> loadContentUriImage(contentUri));
                    } else {
                        result.success(new byte[0]);
                    }
                }
                default -> result.notImplemented();
            }
        });

        new EventChannel(messenger, APPS_EVENT_CHANNEL).setStreamHandler(
                new LauncherAppsEventStreamHandler(this));

        new EventChannel(messenger, NETWORK_EVENT_CHANNEL).setStreamHandler(
                new NetworkEventStreamHandler(this));

        phoneLive = new PhoneLiveWatcher(this);
        new EventChannel(messenger, PHONE_LIVE_EVENT_CHANNEL).setStreamHandler(phoneLive);
        phonePreview = new PhonePreview(this, flutterEngine.getRenderer(), phoneLive);
        new EventChannel(messenger, "com.jryolsn.tazama/phone_preview_events").setStreamHandler(phonePreview);
        new MethodChannel(messenger, "com.jryolsn.tazama/phone_preview").setMethodCallHandler((call, result) -> {
            switch (call.method) {
                case "start" -> result.success(phonePreview.start());
                case "stop" -> {
                    phonePreview.stop();
                    result.success(null);
                }
                default -> result.notImplemented();
            }
        });

        new EventChannel(messenger, VPN_EVENT_CHANNEL).setStreamHandler(new EventChannel.StreamHandler() {
            private VpnGuard.Listener listener;

            @Override
            public void onListen(Object arguments, EventChannel.EventSink events) {
                listener = up -> events.success(VpnGuard.status(MainActivity.this));
                VpnGuard.addListener(listener);
                events.success(VpnGuard.status(MainActivity.this));
            }

            @Override
            public void onCancel(Object arguments) {
                VpnGuard.removeListener(listener);
                listener = null;
            }
        });
    }

    private List<Map<String, Serializable>> getApplications() {
        ExecutorService executor = appPool;
        CompletionService<Pair<Boolean, List<ResolveInfo>>> queryIntentActivitiesCompletionService = new ExecutorCompletionService<>(
                executor);
        queryIntentActivitiesCompletionService.submit(() -> Pair.create(false, queryIntentActivities(false)));
        queryIntentActivitiesCompletionService.submit(() -> Pair.create(true, queryIntentActivities(true)));
        List<ResolveInfo> tvActivitiesInfo = null;
        List<ResolveInfo> nonTvActivitiesInfo = null;

        int completed = 0;
        while (completed < 2) {
            try {
                var activitiesInfo = queryIntentActivitiesCompletionService.take().get();

                if (!activitiesInfo.first) {
                    tvActivitiesInfo = activitiesInfo.second;
                } else {
                    nonTvActivitiesInfo = activitiesInfo.second;
                }
            } catch (InterruptedException | ExecutionException ignored) {
            } finally {
                completed += 1;
            }
        }

        if (tvActivitiesInfo == null) tvActivitiesInfo = new ArrayList<>();
        if (nonTvActivitiesInfo == null) nonTvActivitiesInfo = new ArrayList<>();

        CompletionService<Map<String, Serializable>> completionService = new ExecutorCompletionService<>(executor);

        List<Map<String, Serializable>> applications = new ArrayList<>(
                tvActivitiesInfo.size() + nonTvActivitiesInfo.size());

        boolean settingsPresent = false;
        int appCount = 0;
        for (ResolveInfo tvActivityInfo : tvActivitiesInfo) {
            if (!settingsPresent) {
                settingsPresent = tvActivityInfo.activityInfo.packageName.equals("com.android.tv.settings");
            }

            completionService.submit(() -> buildAppMap(tvActivityInfo.activityInfo, false, null));
            appCount += 1;
        }

        for (ResolveInfo nonTvActivityInfo : nonTvActivitiesInfo) {
            boolean nonDuplicate = true;

            if (!settingsPresent) {
                settingsPresent = nonTvActivityInfo.activityInfo.packageName.equals("com.android.settings");
            }

            for (ResolveInfo tvActivityInfo : tvActivitiesInfo) {
                if (tvActivityInfo.activityInfo.packageName.equals(nonTvActivityInfo.activityInfo.packageName)) {
                    nonDuplicate = false;
                    break;
                }
            }

            if (nonDuplicate) {
                appCount += 1;
                completionService.submit(() -> buildAppMap(nonTvActivityInfo.activityInfo, true, null));
            }
        }

        while (appCount > 0) {
            try {
                Future<Map<String, Serializable>> appMap = completionService.take();
                applications.add(appMap.get());
            } catch (InterruptedException | ExecutionException ignored) {
            } finally {
                appCount -= 1;
            }
        }

        if (!settingsPresent) {
            PackageManager packageManager = getPackageManager();
            Intent settingsIntent = new Intent(Settings.ACTION_SETTINGS);
            ActivityInfo activityInfo = settingsIntent.resolveActivityInfo(packageManager, 0);

            if (activityInfo != null) {
                applications.add(buildAppMap(activityInfo, false, Settings.ACTION_SETTINGS));
            }
        }

        return applications;
    }

    public Map<String, Serializable> getApplication(String packageName) {
        Map<String, Serializable> map = Map.of();
        PackageManager packageManager = getPackageManager();
        Intent intent = packageManager.getLeanbackLaunchIntentForPackage(packageName);

        if (intent == null) {
            intent = packageManager.getLaunchIntentForPackage(packageName);
        }

        if (intent != null) {
            ActivityInfo activityInfo = intent.resolveActivityInfo(getPackageManager(), 0);

            if (activityInfo != null) {
                map = buildAppMap(activityInfo, false, null);
            }
        }

        return map;
    }

    private byte[] getApplicationBanner(String packageName) {
        byte[] imageBytes = new byte[0];

        PackageManager packageManager = getPackageManager();
        try {
            ApplicationInfo info = packageManager.getApplicationInfo(packageName, 0);
            // Many TV apps (e.g. Free TV, S0undTV) declare android:banner on their leanback activity
            // only; getActivityBanner falls back to the application banner when the activity has none.
            Intent leanbackIntent = packageManager.getLeanbackLaunchIntentForPackage(packageName);
            Drawable drawable = leanbackIntent != null ? packageManager.getActivityBanner(leanbackIntent) : null;
            if (drawable == null) {
                drawable = info.loadBanner(packageManager);
            }

            if (drawable != null) {
                imageBytes = drawableToByteArray(drawable);
            }
        } catch (PackageManager.NameNotFoundException ignored) {
        }

        return imageBytes;
    }

    private byte[] getApplicationIcon(String packageName) {
        byte[] imageBytes = new byte[0];

        PackageManager packageManager = getPackageManager();
        try {
            ApplicationInfo info = packageManager.getApplicationInfo(packageName, 0);
            Drawable drawable = info.loadIcon(packageManager);

            if (drawable != null) {
                imageBytes = drawableToByteArray(drawable);
            }
        } catch (PackageManager.NameNotFoundException ignored) {
        }

        return imageBytes;
    }

    private boolean applicationExists(String packageName) {
        int flags;

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            flags = PackageManager.MATCH_UNINSTALLED_PACKAGES;
        } else {
            flags = PackageManager.GET_UNINSTALLED_PACKAGES;
        }

        try {
            getPackageManager().getApplicationInfo(packageName, flags);
            return true;
        } catch (PackageManager.NameNotFoundException ignored) {
            return false;
        }
    }

    private List<ResolveInfo> queryIntentActivities(boolean sideloaded) {
        String category;
        if (sideloaded) {
            category = Intent.CATEGORY_LAUNCHER;
        } else {
            category = Intent.CATEGORY_LEANBACK_LAUNCHER;
        }

        // NOTE: Would be nice to query the applications that match *either* of the
        // above categories
        // but from the addCategory function documentation, it says that it will "use
        // activities
        // that provide *all* the requested categories"
        Intent intent = new Intent(Intent.ACTION_MAIN)
                .addCategory(category);

        return getPackageManager()
                .queryIntentActivities(intent, 0);
    }

    private Map<String, Serializable> buildAppMap(ActivityInfo activityInfo, boolean sideloaded, String action) {
        PackageManager packageManager = getPackageManager();

        String applicationName = activityInfo.loadLabel(packageManager).toString(),
                applicationVersionName = "";
        try {
            applicationVersionName = packageManager.getPackageInfo(activityInfo.packageName, 0).versionName;
        } catch (PackageManager.NameNotFoundException ignored) {
        }

        Map<String, Serializable> appMap = new HashMap<>();
        appMap.put("name", applicationName);
        appMap.put("packageName", activityInfo.packageName);
        appMap.put("version", applicationVersionName);
        appMap.put("sideloaded", sideloaded);

        if (action != null) {
            appMap.put("action", action);
        }
        return appMap;
    }

    private boolean launchActivityFromAction(String action) {
        return tryStartActivity(new Intent(action));
    }

    private boolean launchApp(String packageName) {
        // An app that needs VPN never starts without it: the VPN screen starts it once the VPN is up.
        if (VpnGuard.blocks(this, packageName)) {
            return tryStartActivity(new Intent(this, VpnGateActivity.class)
                    .putExtra(VpnGateActivity.EXTRA_PACKAGE, packageName)
                    .putExtra(VpnGateActivity.EXTRA_LAUNCH, true));
        }
        // A locked app asks for the PIN first, so it never flashes up before the lock screen.
        Intent gate = AppLockStore.gateIntent(this, packageName);
        if (gate != null) return tryStartActivity(gate);
        PackageManager packageManager = getPackageManager();
        Intent intent = packageManager.getLeanbackLaunchIntentForPackage(packageName);

        if (intent == null) {
            intent = packageManager.getLaunchIntentForPackage(packageName);
        }

        return tryStartActivity(intent);
    }

    private boolean openSettings() {
        return launchActivityFromAction(Settings.ACTION_SETTINGS);
    }

    private boolean installApk(String apkPath) {
        File apkFile = new File(apkPath);
        if (!apkFile.exists()) {
            return false;
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                !getPackageManager().canRequestPackageInstalls()) {
            return false;
        }

        Uri apkUri = FileProvider.getUriForFile(
                this,
                getPackageName() + ".fileprovider",
                apkFile
        );

        Intent installIntent = new Intent(Intent.ACTION_VIEW)
                .setDataAndType(apkUri, "application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);

        return tryStartActivity(installIntent);
    }

    private void requestInstallUnknownAppsPermission() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Intent intent = new Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES)
                    .setData(Uri.parse("package:" + getPackageName()));
            tryStartActivity(intent);
        }
    }

    private boolean openAppInfo(String packageName) {
        Intent intent = new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
                .setData(Uri.fromParts("package", packageName, null));

        return tryStartActivity(intent);
    }

    private boolean uninstallApp(String packageName) {
        Intent intent = new Intent(Intent.ACTION_DELETE)
                .setData(Uri.fromParts("package", packageName, null));

        return tryStartActivity(intent);
    }

    private boolean checkForGetContentAvailability() {
        Intent getContentIntent = new Intent(Intent.ACTION_GET_CONTENT, null).setTypeAndNormalize("image/*");
        List<ResolveInfo> intentActivities = getPackageManager().queryIntentActivities(getContentIntent, 0);
        if (!intentActivities.isEmpty()) {
            return true;
        }
        Intent openDocIntent = new Intent(Intent.ACTION_OPEN_DOCUMENT, null).setTypeAndNormalize("image/*");
        return !getPackageManager().queryIntentActivities(openDocIntent, 0).isEmpty();
    }

    private boolean isDefaultLauncher() {
        Intent intent = new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME);
        ResolveInfo defaultLauncher = getPackageManager().resolveActivity(intent, 0);

        if (defaultLauncher != null && defaultLauncher.activityInfo != null) {
            return defaultLauncher.activityInfo.packageName.equals(getPackageName());
        }

        return false;
    }

    private boolean startAmbientMode() {
        Intent intent = new Intent(Intent.ACTION_MAIN)
                .setClassName("com.android.systemui", "com.android.systemui.Somnambulator");

        return tryStartActivity(intent);
    }

    private Map<String, Object> getActiveNetworkInformation() {
        ConnectivityManager connectivityManager = (ConnectivityManager) getSystemService(Context.CONNECTIVITY_SERVICE);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            return NetworkUtils.getNetworkInformation(this, connectivityManager.getActiveNetwork());
        } else {
            // noinspection deprecation
            return NetworkUtils.getNetworkInformation(this, connectivityManager.getActiveNetworkInfo());
        }
    }

    /** Web shortcuts run inside Tazama, so app lock and VPN guard are checked here instead of by the accessibility service. */
    private boolean openWebShortcut(Intent web, String packageName) {
        web.putExtra(WebShortcutActivity.EXTRA_PACKAGE, packageName);
        if (packageName != null && AppLockStore.hasPin(this) && AppLockStore.isLocked(this, packageName)) {
            pendingWebIntent = web;
            startActivityForResult(new Intent(this, PinActivity.class)
                    .putExtra(PinActivity.EXTRA_MODE, PinActivity.MODE_VERIFY)
                    .putExtra(PinActivity.EXTRA_TYPE, AppLockStore.lockType(this)), REQUEST_WEB_PIN);
            return true;
        }
        return openWebShortcutUnlocked(web);
    }

    private boolean openWebShortcutUnlocked(Intent web) {
        String packageName = web.getStringExtra(WebShortcutActivity.EXTRA_PACKAGE);
        if (packageName != null && VpnGuard.isGuarded(this, packageName)) {
            web.putExtra(WebShortcutActivity.EXTRA_VPN_GUARDED, true);
            if (!VpnGuard.isProtected(this, getPackageName())) {
                return tryStartActivity(new Intent(this, VpnGateActivity.class)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        .putExtra(VpnGateActivity.EXTRA_PACKAGE, packageName)
                        .putExtra(VpnGateActivity.EXTRA_LAUNCH, true)
                        .putExtra(VpnGateActivity.EXTRA_LAUNCH_INTENT, web)
                        .putExtra(VpnGateActivity.EXTRA_LABEL, web.getStringExtra(WebShortcutActivity.EXTRA_NAME)));
            }
        }
        return tryStartActivity(web);
    }

    private boolean tryStartActivity(Intent intent) {
        boolean success = true;

        try {
            startActivity(intent);
        } catch (Exception ignored) {
            success = false;
        }

        return success;
    }

    private byte[] drawableToByteArray(Drawable drawable) {
        if (drawable.getIntrinsicWidth() <= 0 || drawable.getIntrinsicHeight() <= 0) {
            return new byte[0];
        }

        Bitmap bitmap;
        if (drawable instanceof BitmapDrawable bitmapDrawable) {
            bitmap = bitmapDrawable.getBitmap();
        } else {
            bitmap = drawableToBitmap(drawable);
        }
        ByteArrayOutputStream stream = new ByteArrayOutputStream();
        bitmap.compress(Bitmap.CompressFormat.PNG, 100, stream);
        return stream.toByteArray();
    }

    Bitmap drawableToBitmap(Drawable drawable) {
        Bitmap bitmap = Bitmap.createBitmap(
                drawable.getIntrinsicWidth(),
                drawable.getIntrinsicHeight(),
                Bitmap.Config.ARGB_8888);

        Canvas canvas = new Canvas(bitmap);
        drawable.setBounds(0, 0, canvas.getWidth(), canvas.getHeight());
        drawable.draw(canvas);
        return bitmap;
    }


    private boolean openWifiSettings() {
        // 1. Try Android Q+ WiFi panel
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            Intent panelIntent = new Intent(Settings.Panel.ACTION_WIFI);
            if (tryStartActivity(panelIntent)) {
                return true;
            }
        }

        // 2. Try standard WiFi settings
        Intent wifiIntent = new Intent(Settings.ACTION_WIFI_SETTINGS);
        if (tryStartActivity(wifiIntent)) {
            return true;
        }

        // 3. Fallback to general wireless settings
        Intent wirelessIntent = new Intent(Settings.ACTION_WIRELESS_SETTINGS);
        if (tryStartActivity(wirelessIntent)) {
            return true;
        }

        // 4. Final fallback - open main settings
        return launchActivityFromAction(Settings.ACTION_SETTINGS);
    }

    private boolean openScreensaverSettings() {
        // 1. Try Android TV specific screensaver settings (DaydreamActivity - from
        // Aerial Views)
        Intent tvIntent = new Intent(Intent.ACTION_MAIN);
        tvIntent.setClassName("com.android.tv.settings",
                "com.android.tv.settings.device.display.daydream.DaydreamActivity");
        if (tryStartActivity(tvIntent)) {
            return true;
        }

        // 2. Try standard Android screensaver/dream settings
        Intent dreamIntent = new Intent(Settings.ACTION_DREAM_SETTINGS);
        if (tryStartActivity(dreamIntent)) {
            return true;
        }

        // 3. FALLBACK: Try Display Settings (often contains screensaver on newer
        // Android TV/Google TV)
        Intent displayIntent = new Intent(Settings.ACTION_DISPLAY_SETTINGS);
        if (tryStartActivity(displayIntent)) {
            return true;
        }

        // 4. Final fallback - open main settings
        return launchActivityFromAction(Settings.ACTION_SETTINGS);
    }

    private boolean checkWatchNextPermission() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
            return true;
        }
        return checkSelfPermission(PERMISSION_READ_TV_LISTINGS) == PackageManager.PERMISSION_GRANTED;
    }

    private void requestWatchNextPermission() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
            return;
        }
        if (checkWatchNextPermission()) {
            return;
        }
        ActivityCompat.requestPermissions(
                this,
                new String[]{PERMISSION_READ_TV_LISTINGS},
                REQUEST_CODE_READ_TV_LISTINGS);
    }

    private List<Map<String, Object>> getWatchNextItems(int limit) {
        List<Map<String, Object>> items = new ArrayList<>();

        if (!checkWatchNextPermission()) {
            android.util.Log.w("MainActivity", "READ_TV_LISTINGS permission not granted");
            return items;
        }

        try {
            String[] projection = {
                TvContract.WatchNextPrograms._ID,
                TvContract.WatchNextPrograms.COLUMN_TITLE,
                TvContract.WatchNextPrograms.COLUMN_SHORT_DESCRIPTION,
                TvContract.WatchNextPrograms.COLUMN_POSTER_ART_URI,
                TvContract.WatchNextPrograms.COLUMN_THUMBNAIL_URI,
                TvContract.WatchNextPrograms.COLUMN_PACKAGE_NAME,
                TvContract.WatchNextPrograms.COLUMN_INTERNAL_PROVIDER_ID,
                TvContract.WatchNextPrograms.COLUMN_DURATION_MILLIS,
                TvContract.WatchNextPrograms.COLUMN_LAST_ENGAGEMENT_TIME_UTC_MILLIS,
                TvContract.WatchNextPrograms.COLUMN_INTENT_URI,
                TvContract.WatchNextPrograms.COLUMN_WATCH_NEXT_TYPE
            };

            String sortOrder = TvContract.WatchNextPrograms.COLUMN_LAST_ENGAGEMENT_TIME_UTC_MILLIS + " DESC";

            try (Cursor cursor = getContentResolver().query(
                    TvContract.WatchNextPrograms.CONTENT_URI,
                    projection,
                    null,
                    null,
                    sortOrder)) {

                if (cursor != null && cursor.moveToFirst()) {
                    int count = 0;
                    int fetchLimit = Math.max(limit * 3, 150);

                    do {
                        try {
                            Map<String, Object> item = new HashMap<>();

                            int idIndex = cursor.getColumnIndex(TvContract.WatchNextPrograms._ID);
                            int titleIndex = cursor.getColumnIndex(TvContract.WatchNextPrograms.COLUMN_TITLE);
                            int descIndex = cursor.getColumnIndex(TvContract.WatchNextPrograms.COLUMN_SHORT_DESCRIPTION);
                            int posterIndex = cursor.getColumnIndex(TvContract.WatchNextPrograms.COLUMN_POSTER_ART_URI);
                            int thumbIndex = cursor.getColumnIndex(TvContract.WatchNextPrograms.COLUMN_THUMBNAIL_URI);
                            int pkgIndex = cursor.getColumnIndex(TvContract.WatchNextPrograms.COLUMN_PACKAGE_NAME);
                            int contentIdIndex = cursor.getColumnIndex(TvContract.WatchNextPrograms.COLUMN_INTERNAL_PROVIDER_ID);
                            int durationIndex = cursor.getColumnIndex(TvContract.WatchNextPrograms.COLUMN_DURATION_MILLIS);
                            int lastEngIndex = cursor.getColumnIndex(TvContract.WatchNextPrograms.COLUMN_LAST_ENGAGEMENT_TIME_UTC_MILLIS);
                            int intentUriIndex = cursor.getColumnIndex(TvContract.WatchNextPrograms.COLUMN_INTENT_URI);
                            int watchTypeIndex = cursor.getColumnIndex(TvContract.WatchNextPrograms.COLUMN_WATCH_NEXT_TYPE);
                            int aspectRatioIndex = cursor.getColumnIndex(COLUMN_ASPECT_RATIO);

                            String title = (titleIndex >= 0 && !cursor.isNull(titleIndex))
                                ? cursor.getString(titleIndex) : null;
                            if (title == null || title.isEmpty()) {
                                continue;
                            }

                            String posterUri = (posterIndex >= 0 && !cursor.isNull(posterIndex))
                                ? cursor.getString(posterIndex) : null;
                            if ((posterUri == null || posterUri.trim().isEmpty()) && thumbIndex >= 0 && !cursor.isNull(thumbIndex)) {
                                posterUri = cursor.getString(thumbIndex);
                            }

                            item.put("id", idIndex >= 0 ? cursor.getLong(idIndex) : 0);
                            item.put("title", title);
                            item.put("description", (descIndex >= 0 && !cursor.isNull(descIndex))
                                ? cursor.getString(descIndex) : null);
                            item.put("posterUri", posterUri);
                            item.put("packageName", (pkgIndex >= 0 && !cursor.isNull(pkgIndex))
                                ? cursor.getString(pkgIndex) : null);
                            item.put("contentId", (contentIdIndex >= 0 && !cursor.isNull(contentIdIndex))
                                ? cursor.getString(contentIdIndex) : null);
                            item.put("duration", (durationIndex >= 0 && !cursor.isNull(durationIndex))
                                ? cursor.getInt(durationIndex) : null);

                            item.put("intentUri", (intentUriIndex >= 0 && !cursor.isNull(intentUriIndex))
                                ? cursor.getString(intentUriIndex) : null);

                            item.put("watchNextType", (watchTypeIndex >= 0 && !cursor.isNull(watchTypeIndex))
                                ? cursor.getInt(watchTypeIndex) : 0);

                            item.put("aspectRatio", (aspectRatioIndex >= 0 && !cursor.isNull(aspectRatioIndex))
                                ? cursor.getString(aspectRatioIndex) : null);

                            if (lastEngIndex >= 0 && !cursor.isNull(lastEngIndex)) {
                                item.put("lastEngagementDate", cursor.getLong(lastEngIndex));
                            }

                            item.put("progressPercent", 0);

                            items.add(item);
                            count++;
                        } catch (Exception rowEx) {
                            android.util.Log.w("MainActivity", "Error parsing Watch Next row", rowEx);
                        }
                    } while (cursor.moveToNext() && count < fetchLimit);
                }
            }
        } catch (SecurityException e) {
            android.util.Log.w("MainActivity", "SecurityException when querying Watch Next: " + e.getMessage());
        } catch (Exception e) {
            android.util.Log.e("MainActivity", "Error querying Watch Next", e);
        }

        return items.subList(0, Math.min(items.size(), limit));
    }

    /**
     * Watch Next rows are written by any installed app, so their intents must not borrow Tazama's
     * identity: no URI grants, no selector, no component outside the row's own app, nothing of
     * Tazama's own. Returns null when the intent can't be made safe.
     */
    private Intent sanitizeWatchNextIntent(Intent in, String pkg) {
        if (in == null || pkg == null || pkg.equals(getPackageName())) return null;
        in.setSelector(null);
        in.setClipData(null);
        in.removeFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                | Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION | Intent.FLAG_GRANT_PREFIX_URI_PERMISSION);
        ComponentName component = in.getComponent();
        if (component != null && !pkg.equals(component.getPackageName())) return null;
        Uri data = in.getData();
        if (data != null && "content".equals(data.getScheme()) && data.getAuthority() != null
                && data.getAuthority().startsWith(getPackageName())) {
            return null;
        }
        in.setPackage(pkg);
        return in;
    }

    private boolean launchWatchNextItem(String packageName, String contentId, String action) {

        if (packageName == null || packageName.equals(getPackageName())) return false;
        // Locked or VPN-guarded apps go through the normal start so their gate screens come first.
        if (VpnGuard.blocks(this, packageName) || AppLockStore.gateIntent(this, packageName) != null) {
            return launchApp(packageName);
        }

        // Try to use the intent action/uri from arguments first
        if (action != null && !action.isEmpty()) {
            try {
                Intent intent;
                if (action.startsWith("intent://")) {
                    intent = Intent.parseUri(action, Intent.URI_INTENT_SCHEME);
                } else if (action.startsWith("content://") || action.startsWith("http://") || action.startsWith("https://")) {
                    intent = new Intent(Intent.ACTION_VIEW, Uri.parse(action));
                } else if (action.contains(":")) {
                    try {
                        intent = Intent.parseUri(action, Intent.URI_INTENT_SCHEME);
                    } catch (Exception e) {
                        android.util.Log.w("MainActivity", "Failed to parse as intent URI, treating as action");
                        intent = new Intent(action);
                    }
                } else {
                    intent = new Intent(action);
                }

                intent = sanitizeWatchNextIntent(intent, packageName);
                if (intent != null) {
                    if (contentId != null) {
                        intent.putExtra("contentId", contentId);
                    }
                    intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                    if (tryStartActivity(intent)) return true;
                } else {
                    android.util.Log.w("MainActivity", "Unsafe Watch Next intent, starting the app instead");
                }
            } catch (Exception e) {
                android.util.Log.e("MainActivity", "Failed to launch Watch Next action/uri", e);
            }
        }

        // Fallback to package name
        try {
            PackageManager pm = getPackageManager();
            Intent intent = pm.getLeanbackLaunchIntentForPackage(packageName);
            if (intent == null) {
                intent = pm.getLaunchIntentForPackage(packageName);
            }

            if (intent != null) {
                if (contentId != null) {
                    intent.putExtra("contentId", contentId);
                }
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                return tryStartActivity(intent);
            } else {
                android.util.Log.w("MainActivity", "No launch intent found for package: " + packageName);
            }
        } catch (Exception e) {
            android.util.Log.e("MainActivity", "Error launching Watch Next item for package: " + packageName, e);
        }

        return false;
    }

    /**
     * Load image bytes from a content:// URI
     */
    private byte[] loadContentUriImage(String contentUri) {
        try {
            android.net.Uri uri = android.net.Uri.parse(contentUri);
            if ("file".equalsIgnoreCase(uri.getScheme())) {
                android.util.Log.w("MainActivity", "Refusing file:// URI");
                return new byte[0];
            }

            try (java.io.InputStream inputStream = getContentResolver().openInputStream(uri)) {
                if (inputStream != null) {
                    java.io.ByteArrayOutputStream byteArrayOutputStream = new java.io.ByteArrayOutputStream();
                    byte[] buffer = new byte[8192];  // Increased buffer size
                    int length;
                    while ((length = inputStream.read(buffer)) != -1) {
                        if (byteArrayOutputStream.size() + length > MAX_CONTENT_IMAGE_BYTES) {
                            android.util.Log.w("MainActivity", "Content URI image over size cap");
                            return new byte[0];
                        }
                        byteArrayOutputStream.write(buffer, 0, length);
                    }
                    byte[] result = byteArrayOutputStream.toByteArray();
                    return result;
                } else {
                    android.util.Log.w("MainActivity", "openInputStream returned null for content URI");
                }
            }
        } catch (SecurityException e) {
            android.util.Log.w("MainActivity", "SecurityException loading content URI: " + e.getMessage());
        } catch (Exception e) {
            android.util.Log.e("MainActivity", "Error loading content URI image", e);
        }
        return new byte[0];
    }

    private static final int MEDIA_PERMISSION_REQUEST_CODE = 9001;

    private boolean areMediaPermissionsAvailable() {
        try {
            PackageInfo info = getPackageManager().getPackageInfo(
                    getPackageName(), PackageManager.GET_PERMISSIONS);
            if (info.requestedPermissions != null) {
                for (String p : info.requestedPermissions) {
                    if (Manifest.permission.READ_MEDIA_IMAGES.equals(p) ||
                        Manifest.permission.READ_EXTERNAL_STORAGE.equals(p)) {
                        return true;
                    }
                }
            }
        } catch (Exception ignored) {
        }
        return false;
    }

    private boolean checkMediaPermissions() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            return checkSelfPermission(Manifest.permission.READ_MEDIA_IMAGES) == PackageManager.PERMISSION_GRANTED
                && checkSelfPermission(Manifest.permission.READ_MEDIA_VIDEO) == PackageManager.PERMISSION_GRANTED;
        }
        return checkSelfPermission(Manifest.permission.READ_EXTERNAL_STORAGE) == PackageManager.PERMISSION_GRANTED;
    }

    private void requestMediaPermissions() {
        String[] permissions;
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            permissions = new String[]{
                Manifest.permission.READ_MEDIA_IMAGES,
                Manifest.permission.READ_MEDIA_VIDEO
            };
        } else {
            permissions = new String[]{Manifest.permission.READ_EXTERNAL_STORAGE};
        }
        ActivityCompat.requestPermissions(this, permissions, MEDIA_PERMISSION_REQUEST_CODE);
    }

    private List<Map<String, Object>> getMediaStoreImages() {
        List<Map<String, Object>> images = new ArrayList<>();
        String[] projection = {
            MediaStore.Images.Media._ID,
            MediaStore.Images.Media.DISPLAY_NAME,
            MediaStore.Images.Media.DATA,
            MediaStore.Images.Media.DATE_ADDED
        };
        String sortOrder = MediaStore.Images.Media.DATE_ADDED + " DESC";

        try (Cursor cursor = getContentResolver().query(
                MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                projection, null, null, sortOrder)) {
            if (cursor != null) {
                int idCol = cursor.getColumnIndexOrThrow(MediaStore.Images.Media._ID);
                int nameCol = cursor.getColumnIndexOrThrow(MediaStore.Images.Media.DISPLAY_NAME);
                int dataCol = cursor.getColumnIndexOrThrow(MediaStore.Images.Media.DATA);
                while (cursor.moveToNext()) {
                    long id = cursor.getLong(idCol);
                    Uri contentUri = Uri.withAppendedPath(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, String.valueOf(id));
                    Map<String, Object> item = new HashMap<>();
                    item.put("id", id);
                    item.put("name", cursor.getString(nameCol));
                    item.put("path", cursor.getString(dataCol));
                    item.put("uri", contentUri.toString());
                    images.add(item);
                }
            }
        } catch (Exception ignored) {
        }
        return images;
    }

    private List<Map<String, Object>> getMediaStoreVideos() {
        List<Map<String, Object>> videos = new ArrayList<>();
        String[] projection = {
            MediaStore.Video.Media._ID,
            MediaStore.Video.Media.DISPLAY_NAME,
            MediaStore.Video.Media.DATA,
            MediaStore.Video.Media.DATE_ADDED
        };
        String sortOrder = MediaStore.Video.Media.DATE_ADDED + " DESC";

        try (Cursor cursor = getContentResolver().query(
                MediaStore.Video.Media.EXTERNAL_CONTENT_URI,
                projection, null, null, sortOrder)) {
            if (cursor != null) {
                int idCol = cursor.getColumnIndexOrThrow(MediaStore.Video.Media._ID);
                int nameCol = cursor.getColumnIndexOrThrow(MediaStore.Video.Media.DISPLAY_NAME);
                int dataCol = cursor.getColumnIndexOrThrow(MediaStore.Video.Media.DATA);
                while (cursor.moveToNext()) {
                    long id = cursor.getLong(idCol);
                    Uri contentUri = Uri.withAppendedPath(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, String.valueOf(id));
                    Map<String, Object> item = new HashMap<>();
                    item.put("id", id);
                    item.put("name", cursor.getString(nameCol));
                    item.put("path", cursor.getString(dataCol));
                    item.put("uri", contentUri.toString());
                    videos.add(item);
                }
            }
        } catch (Exception ignored) {
        }
        return videos;
    }

    private byte[] getMediaStoreVideoThumbnail(long id, String path) {
        Bitmap bitmap = null;
        try {
            if (id >= 0 && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                Uri uri = android.content.ContentUris.withAppendedId(
                    MediaStore.Video.Media.EXTERNAL_CONTENT_URI, id);
                bitmap = getContentResolver().loadThumbnail(
                    uri, new android.util.Size(256, 256), null);
            }
        } catch (Exception ignored) {
        }

        if (bitmap == null && path != null && !path.isEmpty()) {
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    bitmap = android.media.ThumbnailUtils.createVideoThumbnail(
                        new File(path), new android.util.Size(256, 256), null);
                } else {
                    bitmap = android.media.ThumbnailUtils.createVideoThumbnail(
                        path, MediaStore.Images.Thumbnails.MINI_KIND);
                }
            } catch (Exception ignored) {
            }
        }

        if (bitmap == null && path != null && !path.isEmpty()) {
            android.media.MediaMetadataRetriever retriever = null;
            try {
                retriever = new android.media.MediaMetadataRetriever();
                retriever.setDataSource(path);
                bitmap = retriever.getFrameAtTime(0);
            } catch (Exception ignored) {
            } finally {
                try {
                    if (retriever != null) retriever.release();
                } catch (Exception ignored) {
                }
            }
        }

        if (bitmap == null) return null;
        ByteArrayOutputStream stream = new ByteArrayOutputStream();
        bitmap.compress(Bitmap.CompressFormat.JPEG, 80, stream);
        bitmap.recycle();
        return stream.toByteArray();
    }

}
