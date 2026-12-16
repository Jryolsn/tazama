package com.omeda.arc;

import android.content.Context;
import android.net.nsd.NsdManager;
import android.net.nsd.NsdServiceInfo;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;

import java.nio.charset.StandardCharsets;
import java.util.ArrayDeque;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;

import io.flutter.plugin.common.EventChannel;

/**
 * Tells the home screen when a paired phone is casting its screen or showing its camera. The phone says so in a
 * sealed status message (PhoneLiveStatus, camera-app/PROTOCOL.md); mDNS only gives its address. Discovers only
 * while the home screen is started and Flutter listens.
 */
final class PhoneLiveWatcher implements EventChannel.StreamHandler {
    private static final String TAG = "PhoneLive";
    private static final String SERVICE_TYPE = "_tazamacam._tcp";

    private final Context context;
    private final Handler ui = new Handler(Looper.getMainLooper());
    /** serviceName -> {phoneId, phoneName, host, port} of paired phones. Read from other threads too. */
    private final Map<String, String[]> phones = new ConcurrentHashMap<>();
    private final ArrayDeque<NsdServiceInfo> toResolve = new ArrayDeque<>();
    private NsdManager nsd;
    private NsdManager.DiscoveryListener discovery;
    private EventChannel.EventSink sink;
    private boolean started;
    private boolean resolving;
    private Map<String, Object> lastSent;
    private final Runnable statusChanged = () -> ui.post(this::emit);
    /** Status entries go stale without a message, so look again now and then. */
    private final Runnable tick = new Runnable() {
        @Override
        public void run() {
            emit();
            ui.postDelayed(this, 30_000);
        }
    };

    PhoneLiveWatcher(Context context) {
        this.context = context.getApplicationContext();
    }

    @Override
    public void onListen(Object arguments, EventChannel.EventSink events) {
        sink = events;
        lastSent = null;
        emit();
        update();
    }

    @Override
    public void onCancel(Object arguments) {
        sink = null;
        update();
    }

    /** Home screen started or stopped. */
    void setStarted(boolean value) {
        started = value;
        update();
    }

    private void update() {
        boolean want = started && sink != null;
        if (want && discovery == null) startDiscovery();
        else if (!want && discovery != null) stopDiscovery();
    }

    private void startDiscovery() {
        PhoneLiveStatus.addListener(statusChanged);
        ui.postDelayed(tick, 30_000);
        nsd = context.getSystemService(NsdManager.class);
        discovery = new NsdManager.DiscoveryListener() {
            @Override
            public void onStartDiscoveryFailed(String type, int errorCode) {
                Log.w(TAG, "discovery failed " + errorCode);
                ui.post(() -> discovery = null);
            }

            @Override
            public void onStopDiscoveryFailed(String type, int errorCode) {
            }

            @Override
            public void onDiscoveryStarted(String type) {
            }

            @Override
            public void onDiscoveryStopped(String type) {
            }

            @Override
            public void onServiceFound(NsdServiceInfo info) {
                ui.post(() -> {
                    toResolve.add(info);
                    resolveNext();
                });
            }

            @Override
            public void onServiceLost(NsdServiceInfo info) {
                ui.post(() -> {
                    if (phones.remove(info.getServiceName()) != null) emit();
                });
            }
        };
        try {
            nsd.discoverServices(SERVICE_TYPE, NsdManager.PROTOCOL_DNS_SD, discovery);
        } catch (Exception e) {
            Log.w(TAG, "discovery", e);
            discovery = null;
        }
    }

    private void stopDiscovery() {
        PhoneLiveStatus.removeListener(statusChanged);
        ui.removeCallbacks(tick);
        try {
            nsd.stopServiceDiscovery(discovery);
        } catch (Exception ignored) {
        }
        discovery = null;
        toResolve.clear();
        // What was seen may be stale by the time the home screen is back; rediscovery fills it again.
        phones.clear();
        emit();
    }

    @SuppressWarnings("deprecation")
    private void resolveNext() {
        if (resolving || toResolve.isEmpty() || discovery == null) return;
        resolving = true;
        nsd.resolveService(toResolve.poll(), new NsdManager.ResolveListener() {
            @Override
            public void onResolveFailed(NsdServiceInfo info, int errorCode) {
                ui.post(() -> {
                    resolving = false;
                    resolveNext();
                });
            }

            @Override
            public void onServiceResolved(NsdServiceInfo info) {
                byte[] id = info.getAttributes().get("id");
                String key = info.getServiceName();
                String host = info.getHost() == null ? null : info.getHost().getHostAddress();
                int port = info.getPort();
                ui.post(() -> {
                    resolving = false;
                    if (id != null && host != null && discovery != null) {
                        String idS = new String(id, StandardCharsets.UTF_8);
                        if (pairedPhones().contains(idS)) {
                            String name = key.replaceFirst("^Tazama Camera ", "");
                            phones.put(key, new String[]{idS, name, host, String.valueOf(port)});
                            emit();
                        }
                    }
                    resolveNext();
                });
            }
        });
    }

    /** {phoneId, name, host, port} of a paired phone that is live with [source], or null. Any thread. */
    String[] livePhone(String source) {
        for (String[] p : phones.values()) {
            if (source.equals(PhoneLiveStatus.get(p[0]))) return new String[]{p[0], p[1], p[2], p[3]};
        }
        return null;
    }

    private Set<String> pairedPhones() {
        return new HashSet<>(context.getSharedPreferences("phone_camera", Context.MODE_PRIVATE)
                .getStringSet("phones", new HashSet<>()));
    }

    /** Sends {source: "screen" | "camera" | "", phone: name}; a cast wins over a camera. */
    private void emit() {
        String source = "";
        String phone = "";
        for (String[] p : phones.values()) {
            String live = PhoneLiveStatus.get(p[0]);
            if ("screen".equals(live) || ("camera".equals(live) && source.isEmpty())) {
                source = live;
                phone = p[1];
            }
        }
        Map<String, Object> map = new HashMap<>();
        map.put("source", source);
        map.put("phone", phone);
        if (map.equals(lastSent)) return;
        lastSent = map;
        EventChannel.EventSink s = sink;
        if (s != null) s.success(map);
    }
}
