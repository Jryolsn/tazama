package com.omeda.arc;

import android.app.Activity;
import android.content.SharedPreferences;
import android.graphics.Bitmap;
import android.graphics.Color;
import android.graphics.Matrix;
import android.graphics.SurfaceTexture;
import android.graphics.drawable.ColorDrawable;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.StateListDrawable;
import android.media.MediaCodec;
import android.media.MediaFormat;
import android.net.Uri;
import android.net.nsd.NsdManager;
import android.net.nsd.NsdServiceInfo;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.Looper;
import android.provider.Settings;
import android.util.Base64;
import android.util.Log;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.Surface;
import android.view.TextureView;
import android.view.View;
import android.view.WindowManager;
import android.widget.Button;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;

import androidx.annotation.NonNull;

import com.google.zxing.BarcodeFormat;
import com.google.zxing.EncodeHintType;
import com.google.zxing.common.BitMatrix;
import com.google.zxing.qrcode.QRCodeWriter;

import java.io.BufferedInputStream;
import java.io.BufferedOutputStream;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.IOException;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.security.KeyPair;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.TimeUnit;


/**
 * Shows the camera of a phone running Tazama Link (camera-app/ in this repository), full screen
 * with low latency. Finds the phone on the local network, pairs with a QR code, decodes its H.264
 * stream and sends remote-control commands (camera, zoom, light, ...). Protocol: camera-app/PROTOCOL.md.
 */
public class PhoneCameraActivity extends Activity implements TextureView.SurfaceTextureListener {
    private static final String TAG = "PhoneCamera";
    private static final String SERVICE_TYPE = "_tazamacam._tcp";
    private static final int PORT = 47800;
    private static final int MODE_AUTH = 1, MODE_PAIR_CODE = 2;
    private static final int T_SET = 1, T_START = 2, T_PING = 3;
    private static final int P_FORMAT = 1, P_STATE = 2, P_VIDEO = 3, P_ERROR = 4, P_SOURCE = 5, P_PONG = 6;
    /** Keepalive; the read timeout below is 8 s, so a paused phone that only answers pings stays connected. */
    private static final long PING_MS = 3000;
    private static final int FLAG_CONFIG = 1;
    /** Phone to TV limits: video frames (flags + pts + data) and everything else. */
    private static final int MAX_VIDEO = 4 * 1024 * 1024, MAX_MESSAGE = 64 * 1024;

    private static final String[] SIZES = {"1920x1080", "1280x720"};
    private static final String[] FPS = {"30", "60"};
    private static final String[] ROTATIONS = {"auto", "0", "90", "180", "270"};

    private SharedPreferences prefs;
    private String tvId, tvName;
    private String pairCode;

    // Views
    private FrameLayout root;
    private TextureView texture;
    private TextView status, info, hint;
    private LinearLayout pairing, menu;
    private Button lightBtn, cameraBtn, zoomBtn, brightnessBtn, qualityBtn, fpsBtn, rotationBtn,
            mirrorBtn, stabilizationBtn, focusBtn;
    /** Left/Right (and OK) on a menu row: -1 or +1. */
    private final Map<Button, java.util.function.IntConsumer> steps = new java.util.HashMap<>();
    private final Handler ui = new Handler(Looper.getMainLooper());

    // Connection
    private volatile boolean running;
    private volatile boolean forcePairing;
    private Thread worker;
    private volatile Socket socket;
    private volatile DataOutputStream out;
    /** The session socket during the handshake, so leaving the view can close it too. */
    private volatile Socket pending;
    private final ExecutorService sender = Executors.newSingleThreadExecutor();
    private NsdManager nsd;
    private NsdManager.DiscoveryListener discovery;
    private final Map<String, Phone> found = new ConcurrentHashMap<>();
    private final ArrayDeque<NsdServiceInfo> toResolve = new ArrayDeque<>();
    private boolean resolving;

    // Decoding
    private HandlerThread codecThread;
    private Handler codecHandler;
    private volatile Surface surface;
    private MediaCodec decoder;
    private final LinkedBlockingQueue<Integer> freeInputs = new LinkedBlockingQueue<>();
    private volatile boolean firstFrame;
    private int videoW, videoH, rotation;

    // Last state reported by the phone
    private boolean torch, hasTorch;
    private String facing = "back", size = "", fpsNow = "";
    private volatile boolean stoppedNotice;
    private float zoom = 1f;
    private int exposure;

    private static final class Phone {
        final String id, name, host;
        final int port;
        /** The phone advertises pair=1: someone typed a code on it. */
        final boolean pairing;

        Phone(String id, String name, String host, int port, boolean pairing) {
            this.id = id;
            this.name = name;
            this.host = host;
            this.port = port;
            this.pairing = pairing;
        }
    }

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        prefs = getSharedPreferences("phone_camera", MODE_PRIVATE);
        loadIdentity();
        buildViews();
    }

    @Override
    protected void onStart() {
        super.onStart();
        running = true;
        firstFrame = false;
        codecThread = new HandlerThread("PhoneCameraCodec");
        codecThread.start();
        codecHandler = new Handler(codecThread.getLooper());
        startDiscovery();
        worker = new Thread(this::connectLoop, "PhoneCamera");
        worker.start();
    }

    @Override
    protected void onStop() {
        super.onStop();
        // Leaving frees the phone's camera; opening again starts a fresh stream.
        running = false;
        stopDiscovery();
        Socket s = socket;
        if (s != null) sender.execute(() -> closeQuietly(s));
        Socket p = pending;
        if (p != null) sender.execute(() -> closeQuietly(p));
        if (worker != null) worker.interrupt();
        if (codecHandler != null) {
            codecHandler.post(this::releaseDecoder);
            codecThread.quitSafely();
        }
        finish();
    }

    @Override
    protected void onDestroy() {
        super.onDestroy();
        sender.shutdown();
    }

    // ---- identity and pairing ----

    private void loadIdentity() {
        LinkKeys.ensureIdentity(prefs);
        tvId = prefs.getString("tv_id", null);
        String name = Settings.Global.getString(getContentResolver(), "device_name");
        tvName = name == null || name.isEmpty() ? Build.MODEL : name;
        pairCode = String.format(Locale.ROOT, "%06d", new SecureRandom().nextInt(1_000_000));
    }

    private Set<String> pairedPhones() {
        return new HashSet<>(prefs.getStringSet("phones", new HashSet<>()));
    }

    private void savePhone(Phone p) {
        Set<String> ids = pairedPhones();
        ids.add(p.id);
        prefs.edit().putStringSet("phones", ids)
                .putString("last_id", p.id).putString("last_host", p.host).putInt("last_port", p.port)
                .putString("name." + p.id, p.name).apply();
    }

    private void forgetPhones() {
        LinkKeys.forgetPhones(prefs);
    }

    private String qrText() {
        return "tazamacam://pair?v=1&id=" + tvId
                + "&k=" + Base64.encodeToString(LinkKeys.tvKey(prefs), Base64.URL_SAFE | Base64.NO_WRAP | Base64.NO_PADDING)
                + "&n=" + Uri.encode(tvName);
    }

    // ---- discovery ----

    private void startDiscovery() {
        nsd = getSystemService(NsdManager.class);
        discovery = new NsdManager.DiscoveryListener() {
            @Override
            public void onStartDiscoveryFailed(String type, int errorCode) {
                Log.w(TAG, "discovery failed " + errorCode);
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
            }
        };
        try {
            nsd.discoverServices(SERVICE_TYPE, NsdManager.PROTOCOL_DNS_SD, discovery);
        } catch (Exception e) {
            Log.w(TAG, "discovery", e);
            discovery = null;
        }
    }

    @SuppressWarnings("deprecation")
    private void resolveNext() {
        if (resolving || toResolve.isEmpty() || !running) return;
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
                if (id != null && info.getHost() != null) {
                    String idS = new String(id, StandardCharsets.UTF_8);
                    String name = info.getServiceName().replaceFirst("^Tazama Camera ", "");
                    boolean pairing = info.getAttributes().get("pair") != null;
                    found.put(idS, new Phone(idS, name, info.getHost().getHostAddress(), info.getPort(), pairing));
                }
                ui.post(() -> {
                    resolving = false;
                    resolveNext();
                });
            }
        });
    }

    private void stopDiscovery() {
        if (nsd != null && discovery != null) {
            try {
                nsd.stopServiceDiscovery(discovery);
            } catch (Exception ignored) {
            }
        }
        discovery = null;
    }

    // ---- connection ----

    private static final int OK = 0, DENIED = 1, UNREACHABLE = 2, ENDED = 3;

    private void connectLoop() {
        // One calm message per phase instead of a new text for every attempt.
        long searchingSince = System.currentTimeMillis();
        boolean lostStream = false;
        while (running) {
            Set<String> paired = pairedPhones();
            if (paired.isEmpty() || forcePairing) {
                showPairing(true);
                for (Phone p : new ArrayList<>(found.values())) {
                    if (!running) return;
                    // The code only goes to a phone waiting for one; the rest may have scanned the QR code.
                    int r = p.pairing ? session(p, MODE_PAIR_CODE, null) : connect(p);
                    if (r == ENDED) searchingSince = System.currentTimeMillis();
                }
                sleep(1200);
                continue;
            }
            showPairing(false);

            List<Phone> candidates = new ArrayList<>();
            String lastId = prefs.getString("last_id", null);
            Phone fresh = lastId == null ? null : found.get(lastId);
            if (fresh != null) candidates.add(fresh);
            else if (lastId != null && prefs.getString("last_host", null) != null) {
                candidates.add(new Phone(lastId, prefs.getString("name." + lastId, "phone"),
                        prefs.getString("last_host", null), prefs.getInt("last_port", PORT), false));
            }
            for (Phone p : found.values()) if (paired.contains(p.id) && !p.id.equals(lastId)) candidates.add(p);

            boolean streamed = false;
            for (Phone p : candidates) {
                if (!running) return;
                int r = connect(p);
                if (r == ENDED) {
                    streamed = true;
                    break;
                }
            }
            if (streamed) {
                searchingSince = System.currentTimeMillis();
                lostStream = true;
                sleep(300);
                continue;
            }
            String phoneName = lastId == null ? "your phone" : prefs.getString("name." + lastId, "your phone");
            if (System.currentTimeMillis() - searchingSince > 5000) {
                showStatus("Can't reach " + phoneName + ".\n\n"
                        + "Open Tazama Link on the phone (needed once after it restarts)\n"
                        + "and check that it is on the same Wi-Fi as the TV.\n\n"
                        + "Still trying. Press OK to pair another phone, Back to exit.");
            } else {
                showStatus((lostStream ? "Connection lost. Reconnecting to " : "Connecting to ") + phoneName + "…");
            }
            sleep(1000);
        }
    }

    /** Tries each key this phone may hold until one is accepted. */
    private int connect(Phone phone) {
        int r = DENIED;
        for (byte[] key : LinkKeys.keysFor(prefs, phone.id)) {
            r = session(phone, MODE_AUTH, key);
            if (r != DENIED || !running) return r;
        }
        return r;
    }

    /**
     * One connection: protocol v2 handshake (camera-app/PROTOCOL.md), then stream until it ends.
     * MODE_AUTH uses the given key; MODE_PAIR_CODE derives a new key for the phone from the code and ECDH.
     */
    private int session(Phone phone, int mode, byte[] key) {
        Socket s = new Socket();
        pending = s;
        Runnable ping = null;
        try {
            if (!running) return UNREACHABLE;
            s.setTcpNoDelay(true);
            s.setReceiveBufferSize(1 << 20);
            s.connect(new InetSocketAddress(phone.host, phone.port), 1500);
            s.setSoTimeout(4000);
            DataInputStream in = new DataInputStream(new BufferedInputStream(s.getInputStream(), 256 * 1024));
            DataOutputStream o = new DataOutputStream(new BufferedOutputStream(s.getOutputStream()));
            byte[] magic = new byte[4];
            in.readFully(magic);
            if (!java.util.Arrays.equals(magic, LinkCrypto.MAGIC)) return UNREACHABLE;
            byte[] nonceP = new byte[16];
            in.readFully(nonceP);
            String phoneId = LinkCrypto.readShortUtf(in, LinkCrypto.MAX_ID);
            String phoneName = LinkCrypto.readShortUtf(in, LinkCrypto.MAX_NAME);
            // Keys and the code are tied to the id the phone advertised; anything else is not that phone.
            if (!phoneId.equals(phone.id)) return UNREACHABLE;

            byte[] nonceT = new byte[16];
            new SecureRandom().nextBytes(nonceT);
            o.writeByte(mode);
            o.write(nonceT);
            o.writeUTF(tvId);
            o.writeUTF(tvName);
            byte[] code = pairCode.getBytes(StandardCharsets.UTF_8);
            KeyPair own = null;
            byte[] pkTv = null;
            if (mode == MODE_AUTH) {
                o.write(LinkCrypto.mac(key, LinkCrypto.TV_AUTH, nonceP, nonceT, tvId, phoneId));
            } else {
                own = LinkCrypto.ephemeralKeyPair();
                pkTv = own.getPublic().getEncoded();
                LinkCrypto.writeBlob(o, pkTv);
                o.write(LinkCrypto.mac(code, LinkCrypto.PAIR_TV, nonceP, nonceT, tvId, phoneId, pkTv));
            }
            o.flush();
            if (in.readUnsignedByte() != OK) return DENIED;
            if (mode == MODE_PAIR_CODE) {
                byte[] pkPhone = LinkCrypto.readBlob(in, LinkCrypto.MAX_PUBLIC_KEY);
                byte[] codeProof = new byte[32];
                in.readFully(codeProof);
                if (!MessageDigest.isEqual(codeProof,
                        LinkCrypto.mac(code, LinkCrypto.PAIR_PHONE, nonceT, nonceP, phoneId, tvId, pkPhone, pkTv))) {
                    return DENIED;
                }
                key = LinkCrypto.pairKey(LinkCrypto.agree(own.getPrivate(), pkPhone), nonceP, nonceT, tvId, phoneId,
                        pkTv, pkPhone);
            }
            // The phone proves it holds the key before we show anything or remember it.
            byte[] proof = new byte[32];
            in.readFully(proof);
            if (!MessageDigest.isEqual(proof, LinkCrypto.mac(key, LinkCrypto.PHONE_AUTH, nonceT, nonceP, phoneId, tvId))) {
                return DENIED;
            }
            if (mode == MODE_PAIR_CODE) LinkKeys.savePhoneKey(prefs, phoneId, key);
            else if (java.util.Arrays.equals(key, LinkKeys.tvKey(prefs))) LinkKeys.dropPhoneKey(prefs, phoneId);

            Phone p = new Phone(phoneId, phoneName, phone.host, phone.port, false);
            savePhone(p);
            forcePairing = false;
            showPairing(false);
            // Left the view during the handshake: do not start the phone's camera.
            if (!running) return UNREACHABLE;
            showStatus("Starting the camera on " + phoneName + "…");
            s.setSoTimeout(8000);
            socket = s;
            out = o;
            send(T_SET, "facing", prefs.getString("facing", "back"));
            send(T_SET, "size", prefs.getString("size", SIZES[0]));
            send(T_SET, "fps", prefs.getString("fps", FPS[0]));
            send(T_SET, "rotation", prefs.getString("rotation", "auto"));
            send(T_SET, "zoom", String.valueOf(prefs.getFloat("zoom", 1f)));
            send(T_SET, "exposure", String.valueOf(prefs.getInt("exposure", 0)));
            send(T_SET, "stabilization", prefs.getString("stabilization", "off"));
            send(T_SET, "focus", prefs.getString("focus", "auto"));
            sendRaw(T_START, new byte[0]);
            ping = new Runnable() {
                @Override
                public void run() {
                    if (socket != s) return;
                    sendRaw(T_PING, new byte[0]);
                    ui.postDelayed(this, PING_MS);
                }
            };
            ui.postDelayed(ping, PING_MS);
            readLoop(in);
            return ENDED;
        } catch (Exception e) {
            Log.i(TAG, "session " + phone.host + ": " + e);
            return socket == s ? ENDED : UNREACHABLE;
        } finally {
            if (ping != null) ui.removeCallbacks(ping);
            if (pending == s) pending = null;
            if (socket == s) {
                socket = null;
                out = null;
                firstFrame = false;
                ui.post(() -> {
                    status.setVisibility(View.VISIBLE);
                    hideMenu();
                });
            }
            closeQuietly(s);
        }
    }

    private void readLoop(DataInputStream in) throws Exception {
        byte[] buf = new byte[512 * 1024];
        while (running) {
            int type = in.readUnsignedByte();
            int len = in.readInt();
            if (len < 0 || len > (type == P_VIDEO ? MAX_VIDEO : MAX_MESSAGE)) throw new IOException("bad packet");
            if (type == P_VIDEO) {
                if (len < 9) throw new IOException("bad video packet");
                int flags = in.readUnsignedByte();
                long pts = in.readLong();
                int n = len - 9;
                if (buf.length < n) buf = new byte[n];
                in.readFully(buf, 0, n);
                queuePacket(buf, n, pts, (flags & FLAG_CONFIG) != 0);
                continue;
            }
            byte[] payload = new byte[len];
            in.readFully(payload);
            DataInputStream p = new DataInputStream(new ByteArrayInputStream(payload));
            if (type == P_FORMAT) {
                if (stoppedNotice) {
                    stoppedNotice = false;
                    firstFrame = false;
                }
                configureDecoder(p.readInt(), p.readInt());
            } else if (type == P_STATE) {
                int rot = p.readInt();
                String f = p.readUTF();
                boolean t = p.readBoolean(), ht = p.readBoolean();
                float z = p.readFloat();
                p.readFloat(); // max zoom
                int ex = p.readInt();
                String sz = p.readUTF();
                int fps = p.readInt();
                ui.post(() -> onState(rot, f, t, ht, z, ex, sz, fps));
            } else if (type == P_SOURCE) {
                String src = p.readUTF();
                if ("paused".equals(src)) {
                    stoppedNotice = true;
                    showStatus("Streaming is stopped on the phone");
                }
            } else if (type == P_ERROR) {
                String msg = p.readUTF();
                showStatus(msg);
            }
        }
    }

    private void send(int type, String key, String value) {
        try {
            ByteArrayOutputStream b = new ByteArrayOutputStream();
            DataOutputStream d = new DataOutputStream(b);
            d.writeUTF(key);
            d.writeUTF(value);
            d.flush();
            sendRaw(type, b.toByteArray());
        } catch (IOException ignored) {
        }
    }

    /** Writes on the sender thread (never the main thread). */
    private void sendRaw(int type, byte[] payload) {
        // Read together, so a failed write closes this session's socket and never a newer one.
        Socket s = socket;
        DataOutputStream o = out;
        if (o == null || s == null) return;
        sender.execute(() -> {
            try {
                synchronized (o) {
                    o.writeByte(type);
                    o.writeInt(payload.length);
                    o.write(payload);
                    o.flush();
                }
            } catch (IOException e) {
                closeQuietly(s);
            }
        });
    }

    private void set(String key, String value) {
        send(T_SET, key, value);
    }

    // ---- decoding ----

    @Override
    public void onSurfaceTextureAvailable(@NonNull SurfaceTexture st, int w, int h) {
        surface = new Surface(st);
        applyTransform();
    }

    @Override
    public void onSurfaceTextureSizeChanged(@NonNull SurfaceTexture st, int w, int h) {
        applyTransform();
    }

    @Override
    public boolean onSurfaceTextureDestroyed(@NonNull SurfaceTexture st) {
        surface = null;
        return true;
    }

    @Override
    public void onSurfaceTextureUpdated(@NonNull SurfaceTexture st) {
    }

    private void configureDecoder(int width, int height) throws Exception {
        long deadline = System.currentTimeMillis() + 3000;
        while (surface == null && System.currentTimeMillis() < deadline) Thread.sleep(20);
        CountDownLatch done = new CountDownLatch(1);
        Exception[] error = new Exception[1];
        codecHandler.post(() -> {
            try {
                releaseDecoder();
                freeInputs.clear();
                videoW = width;
                videoH = height;
                Surface target = surface;
                if (target == null) throw new IOException("No video surface");
                MediaCodec codec = MediaCodec.createDecoderByType(MediaFormat.MIMETYPE_VIDEO_AVC);
                decoder = codec;
                codec.setCallback(new MediaCodec.Callback() {
                    @Override
                    public void onInputBufferAvailable(@NonNull MediaCodec c, int index) {
                        if (c == decoder) freeInputs.offer(index);
                    }

                    @Override
                    public void onOutputBufferAvailable(@NonNull MediaCodec c, int index, @NonNull MediaCodec.BufferInfo info) {
                        if (c != decoder) return;
                        c.releaseOutputBuffer(index, true); // show at once, no pacing
                        if (!firstFrame) {
                            firstFrame = true;
                            ui.post(() -> {
                                status.setVisibility(View.GONE);
                                showHint();
                            });
                        }
                    }

                    @Override
                    public void onError(@NonNull MediaCodec c, @NonNull MediaCodec.CodecException e) {
                        Log.w(TAG, "decoder error", e);
                    }

                    @Override
                    public void onOutputFormatChanged(@NonNull MediaCodec c, @NonNull MediaFormat format) {
                    }
                }, codecHandler);
                try {
                    codec.configure(decoderFormat(width, height, true), target, null, 0);
                } catch (Exception lowLatencyUnsupported) {
                    codec.reset();
                    codec.configure(decoderFormat(width, height, false), target, null, 0);
                }
                codec.start();
                ui.post(this::applyTransform);
            } catch (Exception e) {
                error[0] = e;
            } finally {
                done.countDown();
            }
        });
        done.await();
        if (error[0] != null) throw error[0];
    }

    private static MediaFormat decoderFormat(int width, int height, boolean lowLatency) {
        MediaFormat f = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, width, height);
        f.setInteger(MediaFormat.KEY_PRIORITY, 0);
        if (lowLatency) f.setInteger(MediaFormat.KEY_LOW_LATENCY, 1);
        return f;
    }

    private void queuePacket(byte[] data, int length, long pts, boolean config) throws InterruptedException {
        MediaCodec codec = decoder;
        if (codec == null) return;
        Integer index = freeInputs.poll(500, TimeUnit.MILLISECONDS);
        if (index == null || codec != decoder) return; // stalled or replaced: drop
        try {
            ByteBuffer b = codec.getInputBuffer(index);
            if (b == null || b.capacity() < length) return;
            b.clear();
            b.put(data, 0, length);
            codec.queueInputBuffer(index, 0, length, pts, config ? MediaCodec.BUFFER_FLAG_CODEC_CONFIG : 0);
        } catch (IllegalStateException e) {
            Log.w(TAG, "queue failed", e);
        }
    }

    private void releaseDecoder() {
        MediaCodec c = decoder;
        decoder = null;
        if (c == null) return;
        try {
            c.stop();
        } catch (Exception ignored) {
        }
        c.release();
    }

    /** Rotates the picture upright and letterboxes it. */
    private void applyTransform() {
        int vw = texture.getWidth(), vh = texture.getHeight();
        if (vw == 0 || vh == 0 || videoW == 0 || videoH == 0) return;
        boolean quarter = rotation % 180 != 0;
        float cw = quarter ? videoH : videoW, ch = quarter ? videoW : videoH;
        float s = Math.min(vw / cw, vh / ch);
        float boxW = (quarter ? ch : cw) * s, boxH = (quarter ? cw : ch) * s;
        Matrix m = new Matrix();
        m.setScale(boxW / vw, boxH / vh, vw / 2f, vh / 2f);
        m.postRotate(rotation, vw / 2f, vh / 2f);
        if (prefs.getBoolean("mirror", false)) m.postScale(-1f, 1f, vw / 2f, vh / 2f);
        texture.setTransform(m);
    }

    // ---- UI ----

    private void buildViews() {
        root = new FrameLayout(this);
        root.setBackgroundColor(Color.BLACK);
        texture = new TextureView(this);
        texture.setSurfaceTextureListener(this);
        root.addView(texture, new FrameLayout.LayoutParams(-1, -1));

        status = new TextView(this);
        status.setTextColor(Color.WHITE);
        status.setTextSize(20);
        status.setGravity(Gravity.CENTER);
        status.setPadding(64, 32, 64, 32);
        status.setText("Looking for your phone…");
        root.addView(status, new FrameLayout.LayoutParams(-1, -1));

        pairing = new LinearLayout(this);
        pairing.setOrientation(LinearLayout.HORIZONTAL);
        pairing.setGravity(Gravity.CENTER);
        pairing.setBackgroundColor(Color.BLACK);
        // Step 1: get the phone app (direct APK of the release matching this TV build). Step 2: pair.
        pairing.addView(pairingStep("1. Get the phone app",
                qrBitmap(appDownloadUrl(), 480),
                "Scan with the phone's camera and install\nTazama Link. Or use Obtainium:\n"
                        + "github.com/Jryolsn/tazama, filter \"camera\""));
        pairing.addView(pairingStep("2. Pair",
                qrBitmap(qrText(), 480),
                "In Tazama Link tap \"Scan TV code\".\nOr tap \"Enter code instead\" and type\n"
                        + pairCode.substring(0, 3) + " " + pairCode.substring(3)));
        pairing.setVisibility(View.GONE);
        root.addView(pairing, new FrameLayout.LayoutParams(-1, -1));

        info = new TextView(this);
        info.setTextColor(Color.WHITE);
        info.setTextSize(16);
        info.setPadding(dp(14), dp(8), dp(14), dp(8));
        info.setBackground(round(0x99000000));
        info.setVisibility(View.GONE);
        FrameLayout.LayoutParams infoLp = new FrameLayout.LayoutParams(-2, -2, Gravity.TOP | Gravity.START);
        infoLp.setMargins(dp(32), dp(24), 0, 0);
        root.addView(info, infoLp);

        hint = new TextView(this);
        hint.setTextColor(Color.WHITE);
        hint.setTextSize(14);
        hint.setPadding(dp(14), dp(6), dp(14), dp(6));
        hint.setBackground(round(0x99000000));
        hint.setText("◀ ▶ switch camera    ▲ ▼ zoom    OK menu    Back exit");
        hint.setVisibility(View.GONE);
        FrameLayout.LayoutParams hintLp = new FrameLayout.LayoutParams(-2, -2, Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL);
        hintLp.bottomMargin = dp(24);
        root.addView(hint, hintLp);

        menu = new LinearLayout(this);
        menu.setOrientation(LinearLayout.VERTICAL);
        menu.setPadding(dp(12), dp(12), dp(12), dp(12));
        menu.setBackground(round(0xCC101018));
        lightBtn = menuButton(d -> set("torch", "toggle"));
        cameraBtn = menuButton(d -> set("facing", "next"));
        zoomBtn = menuButton(d -> set("zoom", d > 0 ? "in" : "out"));
        zoomBtn.setOnClickListener(v -> set("zoom", "1"));
        brightnessBtn = menuButton(d -> {
            int ex = Math.max(-2, Math.min(2, exposure + d));
            prefs.edit().putInt("exposure", ex).apply();
            set("exposure", String.valueOf(ex));
        });
        qualityBtn = menuButton(d -> cycle("size", SIZES, d));
        fpsBtn = menuButton(d -> cycle("fps", FPS, d));
        rotationBtn = menuButton(d -> cycle("rotation", ROTATIONS, d));
        mirrorBtn = menuButton(d -> {
            prefs.edit().putBoolean("mirror", !prefs.getBoolean("mirror", false)).apply();
            applyTransform();
            updateMenuLabels();
        });
        stabilizationBtn = menuButton(d -> cycle("stabilization", new String[]{"off", "on"}, d));
        focusBtn = menuButton(d -> cycle("focus", new String[]{"auto", "far"}, d));
        Button forget = menuButton(null);
        forget.setOnClickListener(v -> {
            forgetPhones();
            closeQuietlyAsync();
            hideMenu();
        });
        forget.setText("Forget this phone");
        menu.setVisibility(View.GONE);
        FrameLayout.LayoutParams menuLp = new FrameLayout.LayoutParams(dp(260), -2, Gravity.END | Gravity.CENTER_VERTICAL);
        menuLp.setMargins(0, 0, dp(32), 0);
        root.addView(menu, menuLp);
        updateMenuLabels();

        setContentView(root);
    }

    private LinearLayout pairingStep(String title, Bitmap qr, String text) {
        LinearLayout col = new LinearLayout(this);
        col.setOrientation(LinearLayout.VERTICAL);
        col.setGravity(Gravity.CENTER_HORIZONTAL);
        col.setPadding(dp(36), 0, dp(36), 0);
        TextView t = new TextView(this);
        t.setTextColor(Color.WHITE);
        t.setTextSize(22);
        t.setText(title);
        t.setPadding(0, 0, 0, dp(12));
        col.addView(t);
        ImageView image = new ImageView(this);
        image.setImageBitmap(qr);
        col.addView(image, new LinearLayout.LayoutParams(dp(190), dp(190)));
        TextView d = new TextView(this);
        d.setTextColor(0xFFCCCCDD);
        d.setTextSize(15);
        d.setGravity(Gravity.CENTER_HORIZONTAL);
        d.setPadding(0, dp(12), 0, 0);
        d.setText(text);
        col.addView(d);
        return col;
    }

    /** The phone APK published in the same GitHub release as this TV build. */
    private String appDownloadUrl() {
        String version = null;
        try {
            version = getPackageManager().getPackageInfo(getPackageName(), 0).versionName;
        } catch (Exception ignored) {
        }
        if (version == null || version.isEmpty()) return "https://github.com/Jryolsn/tazama/releases";
        return "https://github.com/Jryolsn/tazama/releases/download/v" + version
                + "/tazama-camera-" + version + "-arm64-v8a.apk";
    }

    private void cycle(String key, String[] values, int dir) {
        String now = prefs.getString(key, values[0]);
        int i = 0;
        for (int k = 0; k < values.length; k++) if (values[k].equals(now)) i = k;
        String next = values[((i + dir) % values.length + values.length) % values.length];
        prefs.edit().putString(key, next).apply();
        set(key, next);
        updateMenuLabels();
    }

    private void onState(int rot, String f, boolean t, boolean ht, float z, int ex, String sz, int fps) {
        if ("screen".equals(f)) {
            rotation = 0;
            applyTransform();
            return;
        }
        boolean changedCamera = !f.equals(facing);
        boolean changedZoom = Math.abs(z - zoom) > 0.01f;
        boolean changedLight = t != torch;
        rotation = rot;
        facing = f;
        torch = t;
        hasTorch = ht;
        zoom = z;
        exposure = ex;
        size = sz;
        fpsNow = String.valueOf(fps);
        prefs.edit().putString("facing", f).putFloat("zoom", z).putInt("exposure", ex).apply();
        applyTransform();
        updateMenuLabels();
        if (changedCamera) flashInfo(("front".equals(f) ? "Front" : "Back") + " camera");
        else if (changedZoom) flashInfo(String.format(Locale.ROOT, "Zoom %.1fx", z));
        else if (changedLight) flashInfo(t ? "Light on" : "Light off");
    }

    private void updateMenuLabels() {
        lightBtn.setText(!hasTorch ? "Light: not on this camera" : "Light: " + (torch ? "on" : "off"));
        cameraBtn.setText("Camera: " + facing + "  ◀ ▶");
        zoomBtn.setText(String.format(Locale.ROOT, "Zoom: %.1fx  ◀ ▶", zoom));
        brightnessBtn.setText("Brightness: " + (exposure > 0 ? "+" : "") + exposure);
        String q = prefs.getString("size", SIZES[0]);
        qualityBtn.setText("Quality: " + (q.startsWith("1280") ? "720p" : "1080p")
                + (size.isEmpty() || size.equals(q) ? "" : " (phone: " + size + ")"));
        String f = prefs.getString("fps", FPS[0]);
        fpsBtn.setText("Frame rate: " + f + (fpsNow.isEmpty() || fpsNow.equals(f) ? "" : " (phone: " + fpsNow + ")"));
        String r = prefs.getString("rotation", "auto");
        rotationBtn.setText("Rotation: " + ("auto".equals(r) ? "auto" : r + "°"));
        mirrorBtn.setText("Mirror: " + (prefs.getBoolean("mirror", false) ? "on" : "off"));
        stabilizationBtn.setText("Stabilization: " + prefs.getString("stabilization", "off")
                + ("off".equals(prefs.getString("stabilization", "off")) ? " (fastest)" : ""));
        focusBtn.setText("Focus: " + ("far".equals(prefs.getString("focus", "auto")) ? "far (fixed)" : "auto"));
    }

    private void showMenu() {
        menu.setVisibility(View.VISIBLE);
        hint.setVisibility(View.GONE);
        lightBtn.requestFocus();
    }

    private void hideMenu() {
        menu.setVisibility(View.GONE);
    }

    private final Runnable hideInfo = () -> info.setVisibility(View.GONE);
    private final Runnable hideHint = () -> hint.setVisibility(View.GONE);

    private void flashInfo(String text) {
        info.setText(text);
        info.setVisibility(View.VISIBLE);
        ui.removeCallbacks(hideInfo);
        ui.postDelayed(hideInfo, 2000);
    }

    private void showHint() {
        hint.setVisibility(View.VISIBLE);
        ui.removeCallbacks(hideHint);
        ui.postDelayed(hideHint, 4000);
    }

    @Override
    public boolean onKeyDown(int keyCode, KeyEvent event) {
        boolean streaming = out != null && firstFrame;
        if (menu.getVisibility() == View.VISIBLE) {
            if (keyCode == KeyEvent.KEYCODE_BACK) {
                hideMenu();
                return true;
            }
            return super.onKeyDown(keyCode, event);
        }
        boolean confirm = keyCode == KeyEvent.KEYCODE_DPAD_CENTER || keyCode == KeyEvent.KEYCODE_ENTER;
        if (!streaming && confirm && pairing.getVisibility() != View.VISIBLE) {
            forcePairing = true;
            showPairing(true);
            return true;
        }
        if (streaming) {
            switch (keyCode) {
                case KeyEvent.KEYCODE_DPAD_LEFT, KeyEvent.KEYCODE_DPAD_RIGHT -> {
                    set("facing", "next");
                    return true;
                }
                case KeyEvent.KEYCODE_DPAD_UP -> {
                    set("zoom", "in");
                    return true;
                }
                case KeyEvent.KEYCODE_DPAD_DOWN -> {
                    set("zoom", "out");
                    return true;
                }
                case KeyEvent.KEYCODE_DPAD_CENTER, KeyEvent.KEYCODE_ENTER, KeyEvent.KEYCODE_MENU -> {
                    showMenu();
                    return true;
                }
                default -> {
                }
            }
        }
        return super.onKeyDown(keyCode, event);
    }

    @Override
    public boolean dispatchKeyEvent(KeyEvent event) {
        // In the menu Up/Down move between rows and Left/Right change the focused row.
        int code = event.getKeyCode();
        if (menu.getVisibility() == View.VISIBLE && event.getAction() == KeyEvent.ACTION_DOWN
                && (code == KeyEvent.KEYCODE_DPAD_LEFT || code == KeyEvent.KEYCODE_DPAD_RIGHT)) {
            View focused = getCurrentFocus();
            java.util.function.IntConsumer step = focused instanceof Button ? steps.get(focused) : null;
            if (step != null) step.accept(code == KeyEvent.KEYCODE_DPAD_RIGHT ? 1 : -1);
            return true;
        }
        return super.dispatchKeyEvent(event);
    }

    private void showPairing(boolean show) {
        ui.post(() -> {
            pairing.setVisibility(show ? View.VISIBLE : View.GONE);
            if (show) status.setVisibility(View.GONE);
        });
    }

    private void showStatus(String text) {
        ui.post(() -> {
            if (pairing.getVisibility() == View.VISIBLE) return;
            if (!text.contentEquals(status.getText())) status.setText(text);
            status.setVisibility(View.VISIBLE);
        });
    }

    private Button menuButton(java.util.function.IntConsumer step) {
        Button b = new Button(this);
        b.setAllCaps(false);
        b.setTextColor(Color.WHITE);
        b.setTextSize(15);
        b.setGravity(Gravity.START | Gravity.CENTER_VERTICAL);
        b.setPadding(dp(14), dp(6), dp(14), dp(6));
        StateListDrawable bg = new StateListDrawable();
        bg.addState(new int[]{android.R.attr.state_focused}, round(0xFF6E5BD8));
        bg.addState(new int[]{}, new ColorDrawable(Color.TRANSPARENT));
        b.setBackground(bg);
        if (step != null) {
            steps.put(b, step);
            b.setOnClickListener(v -> step.accept(1));
        }
        menu.addView(b, new LinearLayout.LayoutParams(-1, dp(40)));
        return b;
    }

    private GradientDrawable round(int color) {
        GradientDrawable d = new GradientDrawable();
        d.setColor(color);
        d.setCornerRadius(dp(12));
        return d;
    }

    private static Bitmap qrBitmap(String text, int px) {
        try {
            Map<EncodeHintType, Object> hints = new java.util.EnumMap<>(EncodeHintType.class);
            hints.put(EncodeHintType.MARGIN, 2);
            BitMatrix m = new QRCodeWriter().encode(text, BarcodeFormat.QR_CODE, px, px, hints);
            int[] pixels = new int[px * px];
            for (int y = 0; y < px; y++) {
                for (int x = 0; x < px; x++) pixels[y * px + x] = m.get(x, y) ? Color.BLACK : Color.WHITE;
            }
            return Bitmap.createBitmap(pixels, px, px, Bitmap.Config.ARGB_8888);
        } catch (Exception e) {
            return Bitmap.createBitmap(1, 1, Bitmap.Config.ARGB_8888);
        }
    }

    private int dp(int v) {
        return Math.round(v * getResources().getDisplayMetrics().density);
    }

    private void closeQuietlyAsync() {
        Socket s = socket;
        if (s != null) sender.execute(() -> closeQuietly(s));
    }

    private static void sleep(long ms) {
        try {
            Thread.sleep(ms);
        } catch (InterruptedException ignored) {
        }
    }

    private static void closeQuietly(AutoCloseable c) {
        if (c == null) return;
        try {
            c.close();
        } catch (Exception ignored) {
        }
    }
}
