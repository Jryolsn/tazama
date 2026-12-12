package com.omeda.arc;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.ServiceInfo;
import android.net.nsd.NsdManager;
import android.net.nsd.NsdServiceInfo;
import android.os.IBinder;
import android.os.PowerManager;
import android.util.Log;

import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.IOException;
import java.net.ServerSocket;
import java.net.Socket;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.util.HashSet;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.Executors;
import java.util.concurrent.RejectedExecutionException;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.ScheduledFuture;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;

/**
 * Lets a paired phone (Tazama Link) open Phone camera on this TV without anyone touching the TV.
 * Protocol (camera-app/PROTOCOL.md, Wake): TV sends "TZW2" + nonce[16]; phone sends phoneId (UTF) and
 * HMAC(key, "TZW2/wake", nonce, tvId, phoneId); TV answers 0 (opening) or 1 (denied).
 */
public class LinkWakeService extends Service {
    private static final String TAG = "LinkWake";
    static final int PORT = 47801;
    static final String SERVICE_TYPE = "_tazamatv._tcp";
    private static final long HANDSHAKE_MS = 5000;

    private ServerSocket server;
    private NsdManager nsd;
    private NsdManager.RegistrationListener registration;
    private volatile boolean running;
    // Runs in the launcher's process: unauthenticated clients get at most two threads and a short queue.
    private final ThreadPoolExecutor handshakes = new ThreadPoolExecutor(1, 2, 30, TimeUnit.SECONDS,
            new ArrayBlockingQueue<>(4), r -> new Thread(r, "LinkWakeClient"));
    private final ScheduledExecutorService deadlines =
            Executors.newSingleThreadScheduledExecutor(r -> new Thread(r, "LinkWakeDeadline"));

    public static void start(Context context) {
        try {
            context.startForegroundService(new Intent(context, LinkWakeService.class));
        } catch (RuntimeException e) {
            Log.w(TAG, "cannot start", e);
        }
    }

    @Override
    public void onCreate() {
        super.onCreate();
        NotificationManager nm = getSystemService(NotificationManager.class);
        nm.createNotificationChannel(new NotificationChannel("link", "Tazama Link", NotificationManager.IMPORTANCE_MIN));
        Notification n = new Notification.Builder(this, "link")
                .setSmallIcon(android.R.drawable.presence_video_online)
                .setContentTitle("Tazama Link")
                .setContentText("Ready for your phone")
                .build();
        try {
            startForeground(2, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE);
        } catch (RuntimeException e) {
            Log.w(TAG, "cannot run in foreground", e);
            stopSelf();
            return;
        }
        running = true;
        new Thread(this::acceptLoop, "LinkWake").start();
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        return START_STICKY;
    }

    @Override
    public void onDestroy() {
        running = false;
        try {
            if (registration != null) nsd.unregisterService(registration);
        } catch (Exception ignored) {
        }
        try {
            if (server != null) server.close();
        } catch (IOException ignored) {
        }
        handshakes.shutdownNow();
        deadlines.shutdownNow();
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    private SharedPreferences prefs() {
        return getSharedPreferences("phone_camera", MODE_PRIVATE);
    }

    private void acceptLoop() {
        try {
            server = new ServerSocket();
            server.setReuseAddress(true);
            server.bind(new java.net.InetSocketAddress(PORT));
            while (running && prefs().getString("tv_id", null) == null) Thread.sleep(2000);
            LinkKeys.migrate(prefs());
            register();
            while (running) {
                Socket s = server.accept();
                try {
                    handshakes.execute(() -> handle(s));
                } catch (RejectedExecutionException e) {
                    closeQuietly(s);
                }
            }
        } catch (IOException | InterruptedException e) {
            if (running) Log.w(TAG, "server stopped", e);
        }
    }

    private void register() {
        String id = prefs().getString("tv_id", null);
        NsdServiceInfo info = new NsdServiceInfo();
        info.setServiceName("TazamaTV-" + id);
        info.setServiceType(SERVICE_TYPE);
        info.setPort(PORT);
        nsd = getSystemService(NsdManager.class);
        registration = new NsdManager.RegistrationListener() {
            @Override
            public void onRegistrationFailed(NsdServiceInfo i, int e) {
                Log.w(TAG, "nsd registration failed " + e);
            }

            @Override
            public void onUnregistrationFailed(NsdServiceInfo i, int e) {
            }

            @Override
            public void onServiceRegistered(NsdServiceInfo i) {
            }

            @Override
            public void onServiceUnregistered(NsdServiceInfo i) {
            }
        };
        nsd.registerService(info, NsdManager.PROTOCOL_DNS_SD, registration);
    }

    private static void closeQuietly(Socket s) {
        try {
            s.close();
        } catch (IOException ignored) {
        }
    }

    private void handle(Socket s) {
        // A total deadline, since the read timeout alone lets a client trickle one byte at a time.
        ScheduledFuture<?> deadline;
        try {
            deadline = deadlines.schedule(() -> closeQuietly(s), HANDSHAKE_MS, TimeUnit.MILLISECONDS);
        } catch (RejectedExecutionException e) {
            closeQuietly(s);
            return;
        }
        try (s) {
            s.setSoTimeout((int) HANDSHAKE_MS);
            DataOutputStream out = new DataOutputStream(s.getOutputStream());
            DataInputStream in = new DataInputStream(s.getInputStream());
            byte[] nonce = new byte[16];
            new SecureRandom().nextBytes(nonce);
            out.write(LinkCrypto.WAKE_MAGIC);
            out.write(nonce);
            out.flush();
            String phoneId = LinkCrypto.readShortUtf(in, LinkCrypto.MAX_ID);
            byte[] mac = new byte[32];
            in.readFully(mac);

            SharedPreferences p = prefs();
            String tvId = p.getString("tv_id", null);
            boolean ok = false;
            if (tvId != null && new HashSet<>(p.getStringSet("phones", new HashSet<>())).contains(phoneId)) {
                for (byte[] key : LinkKeys.keysFor(p, phoneId)) {
                    ok |= MessageDigest.isEqual(mac, LinkCrypto.mac(key, LinkCrypto.WAKE, nonce, tvId, phoneId));
                }
            }
            out.writeByte(ok ? 0 : 1);
            out.flush();
            if (!ok) return;
            // Connect to the phone that asked, then open the view over whatever is on screen.
            p.edit().putString("last_id", phoneId).apply();
            wakeScreen();
            Intent open = new Intent(this, PhoneCameraActivity.class)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TOP);
            startActivity(open);
        } catch (Exception e) {
            Log.i(TAG, "wake failed: " + e.getMessage());
        } finally {
            deadline.cancel(false);
        }
    }

    /**
     * Turns the screen on if the TV is asleep. Waking the Chromecast also makes it send HDMI-CEC
     * One Touch Play, so the TV set turns on and switches input. PhoneCameraActivity has turnScreenOn
     * as well; this lock covers the gap until it is shown.
     */
    @SuppressWarnings("deprecation")
    private void wakeScreen() {
        try {
            PowerManager pm = getSystemService(PowerManager.class);
            if (pm.isInteractive()) return;
            PowerManager.WakeLock lock = pm.newWakeLock(PowerManager.SCREEN_BRIGHT_WAKE_LOCK
                    | PowerManager.ACQUIRE_CAUSES_WAKEUP | PowerManager.ON_AFTER_RELEASE, "Tazama:linkWake");
            lock.acquire(10_000);
        } catch (RuntimeException e) {
            Log.w(TAG, "cannot wake screen", e);
        }
    }
}
