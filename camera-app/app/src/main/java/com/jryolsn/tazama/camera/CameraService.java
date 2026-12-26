package com.jryolsn.tazama.camera;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.KeyguardManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.SharedPreferences;
import android.content.pm.ServiceInfo;
import android.media.projection.MediaProjection;
import android.media.projection.MediaProjectionManager;
import android.net.nsd.NsdManager;
import android.net.nsd.NsdServiceInfo;
import android.net.wifi.WifiManager;
import android.os.Build;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.IBinder;
import android.os.Looper;
import android.os.PowerManager;
import android.os.SystemClock;
import android.provider.Settings;
import android.util.Log;
import android.view.OrientationEventListener;

import java.io.BufferedInputStream;
import java.io.BufferedOutputStream;
import java.io.ByteArrayOutputStream;
import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.IOException;
import java.net.InetSocketAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.KeyPair;
import java.security.SecureRandom;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.Executors;
import java.util.concurrent.RejectedExecutionException;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.ScheduledFuture;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;

/**
 * Waits on the local network for a paired TV. The camera stays off until the TV asks for it.
 * Started from the app (Android only lets a camera service start while the app is visible).
 */
public class CameraService extends Service {
    private static final String TAG = "TazamaCamera";
    private static final String CHANNEL = "ready";
    static final String ACTION_STOP = "com.jryolsn.tazama.camera.STOP";
    static final String ACTION_PAUSE = "com.jryolsn.tazama.camera.PAUSE";
    static final String ACTION_RESUME = "com.jryolsn.tazama.camera.RESUME";
    static final String ACTION_SHOW_CAMERA = "com.jryolsn.tazama.camera.SHOW_CAMERA";
    static final String ACTION_CAST = "com.jryolsn.tazama.camera.CAST";
    static final String ACTION_STOP_CAST = "com.jryolsn.tazama.camera.STOP_CAST";
    /** The user said no to resuming a cast that the lock screen stopped. */
    static final String ACTION_RESUME_DECLINED = "com.jryolsn.tazama.camera.RESUME_DECLINED";
    static final int RESUME_NOTIFICATION = 2;
    private static final String RESUME_CHANNEL = "resume";
    static final String PREFS = "settings";
    static final String PREF_KEEP_SCREEN_ON = "keep_screen_on";
    /** A cast opens full screen on the TV instead of in Tazama's Phone widget. */
    static final String PREF_CAST_FULL_SCREEN = "cast_full_screen";
    /** A pairing code was typed: advertise pair=1 so the TV tries the code with this phone. */
    static final String ACTION_PAIRING = "com.jryolsn.tazama.camera.PAIRING";
    /** Whole handshake must finish within this, however slowly the other side sends. */
    private static final long HANDSHAKE_MS = 5000;
    /** Once a TV has pinged, this much silence means it is gone (it pings every 3 s, PROTOCOL.md). */
    private static final long PING_TIMEOUT_MS = 10_000;

    static volatile boolean running;
    static volatile String status = "";
    /** Set with the status when something went wrong; empty otherwise. Shown in the app. */
    static volatile String problem = "";
    static volatile Runnable uiListener;
    /** The user stopped the stream on the phone; the TV stays connected but gets nothing. */
    static volatile boolean paused;
    static volatile boolean casting;
    /** Android stopped the cast because the phone locked; it is offered again once the phone is unlocked. */
    static volatile boolean resumeCastPending;
    static volatile boolean tvConnected;
    /** What the TV is showing now: "" (nothing asked), "camera", "screen" or "paused". */
    static volatile String source = "";
    /**
     * What the phone is showing a TV, kept while the TV is away so it can offer to go back ("screen" while a
     * cast is on, "camera" until the camera has had no TV for CAMERA_LIVE_MS, else ""). Sent sealed to the paired
     * TVs only (TvWaker.status), never advertised.
     */
    static volatile String live = "";
    private static final long CAMERA_LIVE_MS = 10 * 60 * 1000L;
    /** CastPromptActivity opened since the last unlock. */
    static volatile boolean promptShown;
    /** Outcome of a code pairing for the app to show once ("" when none). */
    static volatile String pairingNotice = "";

    private PairingStore store;
    private volatile ServerSocket server;
    private Thread acceptThread;
    private NsdManager nsd;
    private NsdManager.RegistrationListener registration;
    private boolean advertisedPairing;
    /** TVs forget a status after a while, so it is sent again while the phone is live. */
    private static final long LIVE_REFRESH_MS = 60_000;
    private final Runnable liveRefresh = this::sendLive;
    private final Runnable cameraLiveExpiry = this::expireCameraLive;
    private boolean castForeground; // main thread
    private ThreadPoolExecutor handshakes;
    private ScheduledExecutorService deadlines;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final Runnable nsdExpiry = this::updateNsd;
    private HandlerThread cameraThread;
    private Handler cameraHandler;
    private CameraStreamer streamer;
    private ScreenStreamer screen;
    private boolean wantStream; // the TV asked for video (cameraHandler only)
    private OrientationEventListener orientation;
    private volatile Connection current;
    private PowerManager.WakeLock wakeLock;
    private WifiManager.WifiLock wifiLock;
    /** Keeps the phone screen on (dimmed) while casting, so the screen timeout does not lock it and end the cast. */
    private PowerManager.WakeLock screenLock;
    /** The TV the current cast goes to. */
    static volatile String castTvId;
    private volatile long screenOffAt;
    private BroadcastReceiver screenReceiver;

    @Override
    public void onCreate() {
        super.onCreate();
        store = new PairingStore(this);
        NotificationManager nm = getSystemService(NotificationManager.class);
        nm.createNotificationChannel(new NotificationChannel(CHANNEL, "Ready for the TV", NotificationManager.IMPORTANCE_LOW));
        try {
            startForeground(1, notification("Ready for the TV"), ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA);
            paused = false;
            casting = false;
            resumeCastPending = false;
        } catch (RuntimeException e) {
            // Not allowed (no camera permission, or started from the background).
            Log.w(TAG, "cannot start in foreground", e);
            setStatus("Open the app to turn the camera service on.");
            stopSelf();
            return;
        }
        running = true;

        cameraThread = new HandlerThread("TazamaCameraControl");
        cameraThread.start();
        cameraHandler = new Handler(cameraThread.getLooper());
        streamer = new CameraStreamer(this, cameraHandler);

        orientation = new OrientationEventListener(this) {
            @Override
            public void onOrientationChanged(int degrees) {
                if (degrees == ORIENTATION_UNKNOWN) return;
                int snapped = ((degrees + 45) / 90 * 90) % 360;
                cameraHandler.post(() -> streamer.setDeviceRotation(snapped));
            }
        };
        if (orientation.canDetectOrientation()) orientation.enable();

        PowerManager pm = getSystemService(PowerManager.class);
        wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "TazamaCamera:stream");
        WifiManager wm = getSystemService(WifiManager.class);
        wifiLock = wm.createWifiLock(WifiManager.WIFI_MODE_FULL_LOW_LATENCY, "TazamaCamera:stream");
        wakeLock.setReferenceCounted(false);
        wifiLock.setReferenceCounted(false);
        // Deprecated but still the only way for a service to keep the screen on.
        screenLock = pm.newWakeLock(PowerManager.SCREEN_DIM_WAKE_LOCK | PowerManager.ON_AFTER_RELEASE,
                "TazamaCamera:cast");
        screenLock.setReferenceCounted(false);

        nm.createNotificationChannel(new NotificationChannel(RESUME_CHANNEL, "Continue casting",
                NotificationManager.IMPORTANCE_HIGH));
        screenReceiver = new BroadcastReceiver() {
            @Override
            public void onReceive(Context context, Intent intent) {
                if (Intent.ACTION_SCREEN_OFF.equals(intent.getAction())) {
                    screenOffAt = SystemClock.elapsedRealtime();
                } else if (Intent.ACTION_USER_PRESENT.equals(intent.getAction()) && resumeCastPending) {
                    offerResume();
                }
            }
        };
        IntentFilter screenEvents = new IntentFilter(Intent.ACTION_SCREEN_OFF);
        screenEvents.addAction(Intent.ACTION_USER_PRESENT);
        registerReceiver(screenReceiver, screenEvents, Context.RECEIVER_NOT_EXPORTED);

        // Unauthenticated connections get at most two threads and a short queue; the rest are closed at once.
        handshakes = new ThreadPoolExecutor(1, 2, 30, TimeUnit.SECONDS, new ArrayBlockingQueue<>(4),
                r -> new Thread(r, "TazamaCameraHandshake"));
        deadlines = Executors.newSingleThreadScheduledExecutor(r -> new Thread(r, "TazamaCameraDeadline"));
        acceptThread = new Thread(this::acceptLoop, "TazamaCameraServer");
        acceptThread.start();
        setStatus("Ready for the TV");
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        if (intent != null && ACTION_STOP.equals(intent.getAction())) {
            stopForeground(STOP_FOREGROUND_REMOVE);
            stopSelf();
            return START_NOT_STICKY;
        }
        if (intent != null && streamer != null) {
            String action = intent.getAction();
            if (ACTION_PAUSE.equals(action)) {
                paused = true;
                cameraHandler.post(this::applySource);
            } else if (ACTION_RESUME.equals(action)) {
                paused = false;
                cameraHandler.post(this::applySource);
            } else if (ACTION_SHOW_CAMERA.equals(action)) {
                cameraHandler.post(this::showCamera);
            } else if (ACTION_CAST.equals(action)) {
                String tv = intent.getStringExtra("tv");
                if (tv != null) castTvId = tv;
                startCast(intent.getIntExtra("code", 0), intent.getParcelableExtra("data", Intent.class),
                        intent.getBooleanExtra("wake", false));
            } else if (ACTION_STOP_CAST.equals(action)) {
                cameraHandler.post(this::endCast);
            } else if (ACTION_RESUME_DECLINED.equals(action)) {
                cameraHandler.post(this::declineResume);
            } else if (ACTION_PAIRING.equals(action)) {
                updateNsd();
            }
        }
        return START_STICKY;
    }

    @Override
    public void onDestroy() {
        running = false;
        paused = false;
        casting = false;
        resumeCastPending = false;
        if (!live.isEmpty() && store != null) TvWaker.status(getApplicationContext(), store, "");
        live = "";
        tvConnected = false;
        source = "";
        problem = "";
        castTvId = null;
        Connection c = current;
        current = null;
        if (c != null) c.close();
        main.removeCallbacksAndMessages(null);
        if (screenReceiver != null) unregisterReceiver(screenReceiver);
        getSystemService(NotificationManager.class).cancel(RESUME_NOTIFICATION);
        unregisterNsd();
        if (handshakes != null) handshakes.shutdownNow();
        if (deadlines != null) deadlines.shutdownNow();
        closeQuietly(server);
        if (acceptThread != null) acceptThread.interrupt();
        if (orientation != null) orientation.disable();
        if (cameraHandler != null) {
            CameraStreamer s = streamer;
            Connection last = c;
            cameraHandler.post(() -> {
                s.stop(last);
                if (screen != null) screen.release();
                screen = null;
            });
            cameraThread.quitSafely();
        }
        releaseLocks();
        if (screenLock != null && screenLock.isHeld()) screenLock.release();
        setStatus("Off");
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    private Notification notification(String text) {
        Intent open = new Intent(this, MainActivity.class);
        PendingIntent openPi = PendingIntent.getActivity(this, 0, open, PendingIntent.FLAG_IMMUTABLE);
        PendingIntent stopPi = PendingIntent.getService(this, 1,
                new Intent(this, CameraService.class).setAction(ACTION_STOP), PendingIntent.FLAG_IMMUTABLE);
        Notification.Builder b = new Notification.Builder(this, CHANNEL)
                .setSmallIcon(android.R.drawable.presence_video_online)
                .setContentTitle("Tazama Link")
                .setContentText(text)
                .setContentIntent(openPi)
                .setOngoing(true);
        // Only the action that fits what is happening now.
        String label = null;
        String action = null;
        if (casting) {
            label = "Stop casting";
            action = ACTION_STOP_CAST;
        } else if ("camera".equals(source)) {
            label = "Stop camera";
            action = ACTION_PAUSE;
        }
        if (action != null) {
            b.addAction(new Notification.Action.Builder(null, label, PendingIntent.getService(this, 2,
                    new Intent(this, CameraService.class).setAction(action),
                    PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT)).build());
        }
        return b.addAction(new Notification.Action.Builder(null, "Turn off", stopPi).build()).build();
    }

    private void setStatus(String text) {
        report(text, "");
    }

    private void setProblem(String text) {
        report(text, text);
    }

    private void report(String text, String trouble) {
        problem = trouble;
        status = text;
        if (running) {
            getSystemService(NotificationManager.class).notify(1, notification(text));
        }
        Runnable l = uiListener;
        if (l != null) new Handler(Looper.getMainLooper()).post(l);
    }

    /** Binds, advertises and accepts; after a network error it binds again with a growing delay. */
    private void acceptLoop() {
        long backoff = 2000;
        boolean failed = false;
        while (running) {
            ServerSocket srv = null;
            try {
                srv = new ServerSocket();
                srv.setReuseAddress(true);
                try {
                    srv.bind(new InetSocketAddress(Protocol.PORT));
                } catch (IOException e) {
                    srv.bind(new InetSocketAddress(0));
                }
                server = srv;
                // onDestroy may have run before server was set; it cannot close this socket then.
                if (!running) return;
                updateNsd();
                if (failed && !tvConnected) setStatus("Ready for the TV");
                failed = false;
                while (running) {
                    Socket s = srv.accept();
                    backoff = 2000;
                    try {
                        handshakes.execute(() -> handle(s));
                    } catch (RejectedExecutionException e) {
                        closeQuietly(s);
                    }
                }
            } catch (IOException e) {
                if (running) {
                    Log.w(TAG, "server stopped", e);
                    failed = true;
                    setProblem("Network error (" + e.getMessage() + "). Retrying…");
                }
            } finally {
                closeQuietly(srv);
                unregisterNsd();
            }
            try {
                Thread.sleep(backoff);
            } catch (InterruptedException e) {
                return;
            }
            backoff = Math.min(backoff * 2, 30_000);
        }
    }

    private synchronized void unregisterNsd() {
        main.removeCallbacks(nsdExpiry);
        if (registration == null || nsd == null) return;
        try {
            nsd.unregisterService(registration);
        } catch (Exception ignored) {
        }
        registration = null;
    }

    /** (Re)advertises the service; TXT pair=1 while a typed code waits, so only then does the TV try code pairing. */
    private synchronized void updateNsd() {
        ServerSocket srv = server;
        if (!running || srv == null || srv.isClosed()) return;
        boolean pairing = store.pendingCode() != null;
        main.removeCallbacks(nsdExpiry);
        // Stop advertising once the code expires.
        if (pairing) main.postDelayed(nsdExpiry, PairingStore.CODE_VALID_MS + 1000);
        if (registration != null && pairing == advertisedPairing) return;
        if (registration != null) {
            try {
                nsd.unregisterService(registration);
            } catch (Exception ignored) {
            }
            registration = null;
        }
        advertisedPairing = pairing;
        registerNsd(srv.getLocalPort(), pairing);
    }

    private void expireCameraLive() {
        if ("camera".equals(live) && current == null) setLive("");
    }

    private void setLive(String value) {
        if (value.equals(live)) return;
        live = value;
        main.post(this::sendLive);
    }

    /** Main thread. */
    private void sendLive() {
        main.removeCallbacks(liveRefresh);
        if (!running) return;
        String now = live;
        TvWaker.status(getApplicationContext(), store, now);
        if (!now.isEmpty()) main.postDelayed(liveRefresh, LIVE_REFRESH_MS);
    }

    private void registerNsd(int port, boolean pairing) {
        NsdServiceInfo info = new NsdServiceInfo();
        info.setServiceName("Tazama Camera " + Build.MODEL);
        info.setServiceType(Protocol.SERVICE_TYPE);
        info.setPort(port);
        info.setAttribute("id", store.phoneId());
        if (pairing) info.setAttribute("pair", "1");
        nsd = getSystemService(NsdManager.class);
        registration = new NsdManager.RegistrationListener() {
            @Override
            public void onRegistrationFailed(NsdServiceInfo i, int errorCode) {
                Log.w(TAG, "nsd registration failed " + errorCode);
            }

            @Override
            public void onUnregistrationFailed(NsdServiceInfo i, int errorCode) {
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

    private void handle(Socket socket) {
        // A total deadline, since the read timeout alone lets a client trickle one byte at a time.
        ScheduledFuture<?> deadline;
        try {
            deadline = deadlines.schedule(() -> closeQuietly(socket), HANDSHAKE_MS, TimeUnit.MILLISECONDS);
        } catch (RejectedExecutionException e) {
            closeQuietly(socket);
            return;
        }
        Connection c;
        try {
            c = handshake(socket);
        } catch (IOException | RuntimeException e) {
            Log.i(TAG, "handshake failed: " + e.getMessage());
            c = null;
        } finally {
            deadline.cancel(false);
        }
        if (c == null) {
            closeQuietly(socket);
            return;
        }
        // Authenticated: leave the handshake pool, one reader thread per TV as before.
        Connection conn = c;
        new Thread(() -> serve(conn), "TazamaCameraClient").start();
    }

    /** Protocol v2 handshake (PROTOCOL.md). Returns the authenticated connection, or null if denied. */
    private Connection handshake(Socket socket) throws IOException {
        socket.setTcpNoDelay(true);
        socket.setSoTimeout((int) HANDSHAKE_MS);
        DataInputStream in = new DataInputStream(new BufferedInputStream(socket.getInputStream()));
        DataOutputStream out = new DataOutputStream(new BufferedOutputStream(socket.getOutputStream(), 256 * 1024));

        String phoneId = store.phoneId();
        byte[] nonceP = new byte[16];
        new SecureRandom().nextBytes(nonceP);
        out.write(Protocol.MAGIC);
        out.write(nonceP);
        out.writeUTF(phoneId);
        out.writeUTF(Build.MANUFACTURER + " " + Build.MODEL);
        out.flush();

        int mode = in.readUnsignedByte();
        byte[] nonceT = new byte[16];
        in.readFully(nonceT);
        String tvId = Protocol.readShortUtf(in, Protocol.MAX_ID);
        String tvName = Protocol.readShortUtf(in, Protocol.MAX_NAME);
        byte[] key = null;
        if (mode == Protocol.MODE_AUTH) {
            byte[] mac = new byte[32];
            in.readFully(mac);
            byte[] k = store.keyFor(tvId);
            if (k != null && MessageDigest.isEqual(mac, Protocol.mac(k, Protocol.TV_AUTH, nonceP, nonceT, tvId, phoneId))) {
                key = k;
                out.writeByte(Protocol.RESULT_OK);
            }
        } else if (mode == Protocol.MODE_PAIR_CODE) {
            byte[] pkTv = Protocol.readBlob(in, Protocol.MAX_PUBLIC_KEY);
            byte[] mac = new byte[32];
            in.readFully(mac);
            key = pairWithCode(out, mac, pkTv, nonceP, nonceT, tvId, tvName, phoneId);
        }
        if (key == null) {
            out.writeByte(Protocol.RESULT_DENIED);
            out.flush();
            return null;
        }
        out.write(Protocol.mac(key, Protocol.PHONE_AUTH, nonceT, nonceP, phoneId, tvId));
        out.flush();
        socket.setSoTimeout(0);
        return new Connection(socket, in, out, tvName, SecureChannel.forPhone(key, nonceP, nonceT, tvId, phoneId));
    }

    /**
     * Code pairing: the TV proves it shows the typed code, both sides run ECDH and derive a key for this phone.
     * Writes the OK result, our public key and proof of the code, and returns the new key; null if denied.
     */
    private byte[] pairWithCode(DataOutputStream out, byte[] mac, byte[] pkTv, byte[] nonceP, byte[] nonceT,
                                String tvId, String tvName, String phoneId) throws IOException {
        String code = store.pendingCode();
        if (code == null) return null;
        byte[] secret = code.getBytes(StandardCharsets.UTF_8);
        if (!MessageDigest.isEqual(mac, Protocol.mac(secret, Protocol.PAIR_TV, nonceP, nonceT, tvId, phoneId, pkTv))) {
            if (store.codeFailed()) pairingEnded("Wrong code. Enter the code shown on the TV again.");
            return null;
        }
        if (store.keyFor(tvId) != null) {
            // A code must not replace a key we already trust; the QR code can.
            store.clearPendingCode();
            pairingEnded(tvName + " is already paired. Remove it here first, or scan the QR code on the TV.");
            return null;
        }
        KeyPair own = Protocol.ephemeralKeyPair();
        byte[] pkPhone = own.getPublic().getEncoded();
        byte[] key = Protocol.pairKey(Protocol.agree(own.getPrivate(), pkTv), nonceP, nonceT, tvId, phoneId,
                pkTv, pkPhone);
        out.writeByte(Protocol.RESULT_OK);
        Protocol.writeBlob(out, pkPhone);
        out.write(Protocol.mac(secret, Protocol.PAIR_PHONE, nonceT, nonceP, phoneId, tvId, pkPhone, pkTv));
        store.save(tvId, tvName, key);
        store.clearPendingCode();
        pairingEnded("Paired with " + tvName);
        return key;
    }

    private void pairingEnded(String notice) {
        pairingNotice = notice;
        updateNsd();
        Runnable l = uiListener;
        if (l != null) main.post(l);
    }

    private static void closeQuietly(java.io.Closeable s) {
        if (s == null) return;
        try {
            s.close();
        } catch (IOException ignored) {
        }
    }

    private void serve(Connection c) {
        Socket socket = c.socket;
        DataInputStream in = c.in;
        ScheduledFuture<?> watchdog = null;
        try {
            Connection old = current;
            current = c;
            if (old != null) {
                old.close();
                // The old reader skips cleanup once it is no longer current; stop its sources here, before
                // this TV's START (same serial handler).
                cameraHandler.post(() -> {
                    stopSources(old);
                    wantStream = false;
                });
            }
            wakeLock.acquire(6 * 60 * 60 * 1000L);
            wifiLock.acquire();
            main.removeCallbacks(cameraLiveExpiry);
            tvConnected = true;
            setStatus("Connected to " + c.tvName);

            while (true) {
                SecureChannel.Message m = c.channel.read(in, Protocol.MAX_MESSAGE);
                int type = m.type;
                DataInputStream p = new DataInputStream(new java.io.ByteArrayInputStream(m.data, 0, m.length));
                final Connection conn = c;
                if (type == Protocol.T_SET) {
                    String key = p.readUTF();
                    String value = p.readUTF();
                    cameraHandler.post(() -> streamer.set(key, value));
                } else if (type == Protocol.T_START) {
                    cameraHandler.post(() -> {
                        wantStream = true;
                        applySource();
                    });
                } else if (type == Protocol.T_PING) {
                    // Only TVs that ping get the timeout, so an older TV is not dropped while paused.
                    if (c.lastPing == 0) watchdog = startWatchdog(c);
                    c.lastPing = SystemClock.elapsedRealtime();
                    c.send(Protocol.P_PONG, new byte[0]);
                }
            }
        } catch (IOException e) {
            Log.i(TAG, "client gone: " + e.getMessage());
        } finally {
            if (watchdog != null) watchdog.cancel(false);
            try {
                socket.close();
            } catch (IOException ignored) {
            }
            if (current == c) {
                current = null;
                final Connection gone = c;
                tvConnected = false;
                source = "";
                cameraHandler.post(() -> {
                    stopSources(gone);
                    wantStream = false;
                });
                releaseLocks();
                // The camera stops without a TV; keep offering it on the TV for a while.
                main.postDelayed(cameraLiveExpiry, CAMERA_LIVE_MS);
                if (running) setStatus("Ready for the TV");
            }
        }
    }

    /**
     * Closes the connection when the TV stops pinging. A closed socket also frees a video write that blocks
     * on a full send buffer, which a read timeout alone would not.
     */
    private ScheduledFuture<?> startWatchdog(Connection c) {
        try {
            return deadlines.scheduleWithFixedDelay(() -> {
                if (SystemClock.elapsedRealtime() - c.lastPing > PING_TIMEOUT_MS) c.close();
            }, PING_TIMEOUT_MS, 1000, TimeUnit.MILLISECONDS);
        } catch (RejectedExecutionException e) {
            return null;
        }
    }

    private void stopSources(Connection c) {
        streamer.stop(c);
        if (screen != null) screen.stop(c);
    }

    /** Starts or stops the active source to match: TV asked, phone not paused, camera or screen. Camera thread. */
    private void applySource() {
        Connection c = current;
        if (c == null) return;
        stopSources(c);
        if (!wantStream) {
            source = "";
            return;
        }
        if (paused) {
            source = "paused";
            setLive("");
            c.source("paused");
            setStatus("Paused. The TV shows a still screen.");
        } else if (casting && screen != null) {
            source = "screen";
            setLive("screen");
            c.source("screen");
            screen.start(c);
            setStatus("Casting the screen to " + c.tvName);
        } else {
            source = "camera";
            setLive("camera");
            c.source("camera");
            streamer.start(c);
            setStatus("Streaming to " + c.tvName);
        }
    }

    private void startCast(int resultCode, Intent data, boolean wakeTv) {
        if (data == null) return;
        try {
            // Must declare the projection type before the token is used.
            try {
                startForeground(1, notification("Casting the screen"),
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA | ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION);
            } catch (SecurityException e) {
                // The camera type needs the app on screen, which it is not when the user shared another app.
                startForeground(1, notification("Casting the screen"), ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION);
            }
            castForeground = true;
            MediaProjection projection = getSystemService(MediaProjectionManager.class)
                    .getMediaProjection(resultCode, data);
            cameraHandler.post(() -> {
                if (screen != null) screen.release();
                projection.registerCallback(new MediaProjection.Callback() {
                    @Override
                    public void onStop() {
                        // Read the lock state now; by the time the handler runs the user may have unlocked.
                        boolean locked = phoneLocked();
                        cameraHandler.post(() -> {
                            if (!casting) return;
                            if (locked) pauseForLock();
                            else endCast();
                        });
                    }
                }, cameraHandler);
                screen = new ScreenStreamer(this, projection, cameraHandler);
                casting = true;
                resumeCastPending = false;
                // Advertise at once: the TV's Phone widget connects by itself only to a phone that casts.
                setLive("screen");
                paused = false;
                applySource();
                setStatus(tvConnected ? "Casting the screen" : "Waking the TV…");
            });
            main.post(() -> getSystemService(NotificationManager.class).cancel(RESUME_NOTIFICATION));
            if (getSharedPreferences(PREFS, MODE_PRIVATE).getBoolean(PREF_KEEP_SCREEN_ON, true)) {
                screenLock.acquire(6 * 60 * 60 * 1000L);
            }
            if (wakeTv && !tvConnected && castTvId != null) {
                boolean full = getSharedPreferences(PREFS, MODE_PRIVATE).getBoolean(PREF_CAST_FULL_SCREEN, false);
                TvWaker.wake(this, store, castTvId, full, (ok, msg) -> {
                    if (!ok && running && !tvConnected) setProblem(msg);
                });
            }
        } catch (RuntimeException e) {
            Log.w(TAG, "cannot start casting", e);
            setProblem("Could not start casting (" + e.getMessage() + ").");
        }
    }

    /** The user wants the camera on the TV: drop any cast and stream the camera. Camera thread. */
    private void showCamera() {
        casting = false;
        resumeCastPending = false;
        releaseScreenLock();
        Connection c = current;
        if (c != null && screen != null) screen.stop(c);
        if (screen != null) screen.release();
        screen = null;
        paused = false;
        applySource();
        dropProjectionType();
        setStatus(tvConnected ? "Streaming the camera" : "Waking the TV…");
    }

    /** Casting ended; the camera does not start by itself, the user restarts it. Camera thread. */
    private void endCast() {
        casting = false;
        resumeCastPending = false;
        releaseScreenLock();
        Connection c = current;
        if (c != null && screen != null) screen.stop(c);
        if (screen != null) screen.release();
        screen = null;
        paused = true;
        setLive("");
        applySource();
        dropProjectionType();
        setStatus(tvConnected ? "Casting stopped" : "Ready for the TV");
    }

    /**
     * Android stops a cast when the phone locks (Android 15 QPR1 and later). Keep the TV connected on a paused
     * picture and offer the cast again once the phone is unlocked. Camera thread.
     */
    private void pauseForLock() {
        endCast();
        resumeCastPending = true;
        Connection c = current;
        if (c != null) c.error("The phone is locked. Unlock it to continue casting.");
        setStatus("Casting paused while the phone is locked");
    }

    /** The user closed the resume dialog without casting. Camera thread. */
    private void declineResume() {
        if (!resumeCastPending) return;
        resumeCastPending = false;
        setLive("");
        applySource();
        setStatus(tvConnected ? "Casting stopped" : "Ready for the TV");
    }

    private boolean phoneLocked() {
        KeyguardManager km = getSystemService(KeyguardManager.class);
        PowerManager pm = getSystemService(PowerManager.class);
        return km.isKeyguardLocked() || !pm.isInteractive()
                || SystemClock.elapsedRealtime() - screenOffAt < 5000;
    }

    /**
     * Phone unlocked after a paused cast: open the cast dialog right away when Android lets this app start a
     * screen from the background (display over other apps), and always post a notification as the fallback.
     * Main thread.
     */
    private void offerResume() {
        Intent prompt = new Intent(this, CastPromptActivity.class)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TOP);
        PendingIntent pi = PendingIntent.getActivity(this, 3, prompt,
                PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
        Notification n = new Notification.Builder(this, RESUME_CHANNEL)
                .setSmallIcon(android.R.drawable.presence_video_online)
                .setContentTitle("Continue casting to the TV?")
                .setContentText("The cast paused when the phone locked. Tap to continue.")
                .setContentIntent(pi)
                .setAutoCancel(true)
                .setCategory(Notification.CATEGORY_STATUS)
                .setTimeoutAfter(10 * 60 * 1000L)
                .build();
        getSystemService(NotificationManager.class).notify(RESUME_NOTIFICATION, n);
        if (!Settings.canDrawOverlays(this)) return;
        promptShown = false;
        // Right after USER_PRESENT the lock screen may still be closing, and Android refuses a cast while it
        // shows, so open the dialog a moment later and try once more if it did not appear.
        main.postDelayed(() -> openPrompt(prompt), 700);
        main.postDelayed(() -> openPrompt(prompt), 3000);
    }

    private void openPrompt(Intent prompt) {
        if (!resumeCastPending || promptShown || !running) return;
        try {
            startActivity(prompt);
        } catch (RuntimeException e) {
            Log.w(TAG, "cannot open the cast dialog", e);
        }
    }

    private void releaseScreenLock() {
        if (screenLock != null && screenLock.isHeld()) screenLock.release();
    }

    /** Once the projection is released, declare only the camera type again. */
    private void dropProjectionType() {
        main.post(() -> {
            if (!castForeground || casting || !running) return;
            castForeground = false;
            try {
                startForeground(1, notification(status), ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA);
            } catch (RuntimeException e) {
                Log.w(TAG, "cannot drop the projection type", e);
            }
        });
    }

    private void releaseLocks() {
        if (wakeLock != null && wakeLock.isHeld()) wakeLock.release();
        if (wifiLock != null && wifiLock.isHeld()) wifiLock.release();
    }

    /** One TV. Writes are serialized; a write error closes the socket so the reader thread cleans up. */
    private static final class Connection implements CameraStreamer.Sink {
        private final Socket socket;
        private final DataInputStream in;
        private final DataOutputStream out;
        final String tvName;
        final SecureChannel channel;
        private byte[] scratch = new byte[256 * 1024];
        /** elapsedRealtime of the last ping; 0 until the TV pings (older TVs never do). */
        volatile long lastPing;

        Connection(Socket socket, DataInputStream in, DataOutputStream out, String tvName, SecureChannel channel) {
            this.socket = socket;
            this.in = in;
            this.out = out;
            this.tvName = tvName;
            this.channel = channel;
        }

        void close() {
            try {
                socket.close();
            } catch (IOException ignored) {
            }
        }

        private synchronized void send(int type, byte[] payload) {
            try {
                channel.write(out, type, payload, 0, payload.length);
            } catch (IOException e) {
                close();
            }
        }

        private static byte[] build(IOConsumer body) {
            try {
                ByteArrayOutputStream bytes = new ByteArrayOutputStream();
                DataOutputStream d = new DataOutputStream(bytes);
                body.accept(d);
                d.flush();
                return bytes.toByteArray();
            } catch (IOException e) {
                throw new IllegalStateException(e);
            }
        }

        private interface IOConsumer {
            void accept(DataOutputStream d) throws IOException;
        }

        @Override
        public void format(int width, int height) {
            send(Protocol.P_FORMAT, build(d -> {
                d.writeInt(width);
                d.writeInt(height);
            }));
        }

        @Override
        public void state(int rotation, String facing, boolean torch, boolean hasTorch, float zoom, float maxZoom,
                          int exposure, String size, int fps) {
            send(Protocol.P_STATE, build(d -> {
                d.writeInt(rotation);
                d.writeUTF(facing);
                d.writeBoolean(torch);
                d.writeBoolean(hasTorch);
                d.writeFloat(zoom);
                d.writeFloat(maxZoom);
                d.writeInt(exposure);
                d.writeUTF(size);
                d.writeInt(fps);
            }));
        }

        @Override
        public synchronized void video(int flags, long ptsUs, ByteBuffer data, int offset, int size) {
            if (scratch.length < size + 9) scratch = new byte[size + 9];
            scratch[0] = (byte) flags;
            for (int i = 0; i < 8; i++) scratch[1 + i] = (byte) (ptsUs >>> (56 - 8 * i));
            data.position(offset);
            data.get(scratch, 9, size);
            try {
                channel.write(out, Protocol.P_VIDEO, scratch, 0, size + 9);
            } catch (IOException e) {
                close();
            }
        }

        void source(String name) {
            send(Protocol.P_SOURCE, build(d -> d.writeUTF(name)));
        }

        @Override
        public void error(String message) {
            send(Protocol.P_ERROR, build(d -> d.writeUTF(message)));
        }
    }
}
