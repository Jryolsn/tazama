package com.jryolsn.tazama.camera;

import android.content.Context;
import android.net.nsd.NsdManager;
import android.net.nsd.NsdServiceInfo;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;

import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.util.concurrent.atomic.AtomicBoolean;

/**
 * Asks a paired TV to wake up and open Phone camera. Tries the TV's last known address first (a sleeping TV may
 * not answer mDNS quickly), then searches the network, and keeps retrying both until the TV answers or time runs out.
 */
final class TvWaker {
    private static final String TAG = "TazamaLink";
    private static final String TV_SERVICE = "_tazamatv._tcp";
    private static final long TIMEOUT_MS = 20_000;
    private static final long RETRY_MS = 2_500;

    private static final int OK = 0;
    private static final int DENIED = 1;
    private static final int UNREACHABLE = -1;

    interface Result {
        void done(boolean ok, String message);
    }

    private TvWaker() {
    }

    /** Shows the picture full screen on the TV ([fullScreen]) or in Tazama's Phone widget. */
    static void wake(Context context, PairingStore store, String tvId, boolean fullScreen, Result result) {
        deliver(context, store, tvId, fullScreen ? "full" : "home", result);
    }

    /**
     * Tells every paired TV what the phone shows ("screen", "camera" or "" for nothing), sealed like a wake,
     * so only they know. The TV neither wakes nor opens anything for it.
     */
    static void status(Context context, PairingStore store, String source) {
        for (String[] tv : store.list()) {
            deliver(context, store, tv[0], "status:" + source, (ok, msg) -> {
            });
        }
    }

    private static void deliver(Context context, PairingStore store, String tvId, String view, Result result) {
        Handler main = new Handler(Looper.getMainLooper());
        AtomicBoolean finished = new AtomicBoolean();
        NsdManager nsd = context.getSystemService(NsdManager.class);
        final NsdManager.DiscoveryListener[] listener = new NsdManager.DiscoveryListener[1];
        java.util.function.BiConsumer<Boolean, String> end = (ok, msg) -> {
            if (!finished.compareAndSet(false, true)) return;
            try {
                if (listener[0] != null) nsd.stopServiceDiscovery(listener[0]);
            } catch (Exception ignored) {
            }
            main.post(() -> result.done(ok, msg));
        };
        java.util.function.BiConsumer<String, Integer> attempt = (host, port) -> {
            if (finished.get()) return;
            int r = send(store, tvId, host, port, view);
            if (r == OK) {
                store.saveAddress(tvId, host + ":" + port);
                end.accept(true, "Opening on the TV");
            } else if (r == DENIED) {
                end.accept(false, "The TV did not accept it. Pair again.");
            }
        };

        // Known address: retry until the TV answers, mDNS finds it, or time runs out.
        String last = store.lastAddress(tvId);
        if (last != null && last.lastIndexOf(':') > 0) {
            String host = last.substring(0, last.lastIndexOf(':'));
            int port = Integer.parseInt(last.substring(last.lastIndexOf(':') + 1));
            new Thread(() -> {
                long until = System.currentTimeMillis() + TIMEOUT_MS;
                while (!finished.get() && System.currentTimeMillis() < until) {
                    attempt.accept(host, port);
                    if (finished.get()) return;
                    try {
                        Thread.sleep(RETRY_MS);
                    } catch (InterruptedException e) {
                        return;
                    }
                }
            }, "TazamaWakeDirect").start();
        }

        String wanted = "TazamaTV-" + tvId;
        listener[0] = new NsdManager.DiscoveryListener() {
            @Override
            public void onStartDiscoveryFailed(String t, int e) {
                Log.w(TAG, "discovery failed " + e);
            }

            @Override
            public void onStopDiscoveryFailed(String t, int e) {
            }

            @Override
            public void onDiscoveryStarted(String t) {
            }

            @Override
            public void onDiscoveryStopped(String t) {
            }

            @Override
            public void onServiceLost(NsdServiceInfo i) {
            }

            @Override
            public void onServiceFound(NsdServiceInfo info) {
                if (finished.get() || !wanted.equals(info.getServiceName())) return;
                nsd.resolveService(info, new NsdManager.ResolveListener() {
                    @Override
                    public void onResolveFailed(NsdServiceInfo i, int e) {
                        Log.i(TAG, "resolve failed " + e);
                    }

                    @Override
                    public void onServiceResolved(NsdServiceInfo i) {
                        String host = i.getHost().getHostAddress();
                        new Thread(() -> attempt.accept(host, i.getPort()), "TazamaWake").start();
                    }
                });
            }
        };
        try {
            nsd.discoverServices(TV_SERVICE, NsdManager.PROTOCOL_DNS_SD, listener[0]);
        } catch (Exception e) {
            Log.w(TAG, "discovery failed", e);
        }
        main.postDelayed(() -> end.accept(false,
                "Could not reach the TV. Is it plugged in and on the same Wi-Fi?"), TIMEOUT_MS);
    }

    private static int send(PairingStore store, String tvId, String host, int port, String view) {
        byte[] key = store.keyFor(tvId);
        if (key == null) return DENIED;
        try (Socket s = new Socket()) {
            s.connect(new InetSocketAddress(host, port), 2000);
            s.setSoTimeout(5000);
            DataInputStream in = new DataInputStream(s.getInputStream());
            DataOutputStream out = new DataOutputStream(s.getOutputStream());
            byte[] magic = new byte[4];
            in.readFully(magic);
            // Anything else (an old TV, or someone fishing for our MAC) gets no answer.
            if (!java.util.Arrays.equals(magic, Protocol.WAKE_MAGIC)) return UNREACHABLE;
            byte[] nonce = new byte[16];
            in.readFully(nonce);
            String phoneId = store.phoneId();
            out.writeUTF(phoneId);
            // Sealed, so the network sees neither the view nor whether the phone casts.
            Protocol.writeBlob(out, SecureChannel.sealWake(key, nonce, tvId, phoneId, view));
            out.flush();
            return in.readUnsignedByte() == 0 ? OK : DENIED;
        } catch (Exception e) {
            Log.i(TAG, "wake attempt to " + host + " failed: " + e.getMessage());
            return UNREACHABLE;
        }
    }
}
