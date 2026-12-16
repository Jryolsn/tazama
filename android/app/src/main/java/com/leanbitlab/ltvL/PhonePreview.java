package com.omeda.arc;

import android.content.Context;
import android.content.SharedPreferences;
import android.media.MediaCodec;
import android.media.MediaFormat;
import android.os.Build;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.Looper;
import android.provider.Settings;
import android.util.Log;
import android.view.Surface;

import androidx.annotation.NonNull;

import java.io.BufferedInputStream;
import java.io.BufferedOutputStream;
import java.io.ByteArrayInputStream;
import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.IOException;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.nio.ByteBuffer;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.util.Arrays;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.TimeUnit;

import io.flutter.plugin.common.EventChannel;
import io.flutter.view.TextureRegistry;

/**
 * Small live picture of a phone's screen cast for the home screen's Phone widget. Connects like Phone camera
 * (camera-app/PROTOCOL.md, auth mode only, no pairing) to the paired phone that advertises live=screen and
 * decodes into a Flutter texture. Phone camera takes the phone over when it opens; this reconnects afterwards.
 */
final class PhonePreview implements EventChannel.StreamHandler {
    private static final String TAG = "PhonePreview";
    private static final int MODE_AUTH = 1;
    private static final int T_START = 2, T_PING = 3;
    private static final int P_FORMAT = 1, P_VIDEO = 3, P_ERROR = 4, P_SOURCE = 5;
    private static final int FLAG_CONFIG = 1;
    private static final int MAX_VIDEO = 4 * 1024 * 1024, MAX_MESSAGE = 64 * 1024;
    private static final long PING_MS = 3000;

    private final Context context;
    private final TextureRegistry textures;
    private final PhoneLiveWatcher watcher;
    private final SharedPreferences prefs;
    private final Handler ui = new Handler(Looper.getMainLooper());
    private final ExecutorService sender = Executors.newSingleThreadExecutor(r -> new Thread(r, "PhonePreviewSend"));

    private volatile TextureRegistry.SurfaceProducer producer;
    private HandlerThread codecThread;
    private Handler codecHandler;
    private volatile MediaCodec decoder;
    private final LinkedBlockingQueue<Integer> freeInputs = new LinkedBlockingQueue<>();
    private volatile boolean running;
    private Thread worker;
    private volatile Socket socket;
    private volatile DataOutputStream out;
    private volatile SecureChannel channel;
    private EventChannel.EventSink sink;
    private Map<String, Object> lastEvent = state("off", 0, 0);

    PhonePreview(Context context, TextureRegistry textures, PhoneLiveWatcher watcher) {
        this.context = context.getApplicationContext();
        this.textures = textures;
        this.watcher = watcher;
        this.prefs = this.context.getSharedPreferences("phone_camera", Context.MODE_PRIVATE);
    }

    @Override
    public void onListen(Object arguments, EventChannel.EventSink events) {
        sink = events;
        events.success(lastEvent);
    }

    @Override
    public void onCancel(Object arguments) {
        sink = null;
    }

    /** Starts (or keeps) the preview and returns its texture id. Main thread. */
    long start() {
        if (producer == null) {
            producer = textures.createSurfaceProducer();
            producer.setSize(1280, 720);
        }
        if (!running) {
            running = true;
            codecThread = new HandlerThread("PhonePreviewCodec");
            codecThread.start();
            codecHandler = new Handler(codecThread.getLooper());
            worker = new Thread(this::loop, "PhonePreview");
            worker.start();
        }
        return producer.id();
    }

    /** Stops the preview and frees its texture. Main thread. */
    void stop() {
        if (running) {
            running = false;
            Socket s = socket;
            if (s != null) sender.execute(() -> closeQuietly(s));
            if (worker != null) worker.interrupt();
            worker = null;
            Handler h = codecHandler;
            HandlerThread t = codecThread;
            TextureRegistry.SurfaceProducer old = producer;
            // The decoder must let go of the surface before the texture is released.
            h.post(() -> {
                releaseDecoder();
                ui.post(() -> {
                    if (old != null) old.release();
                });
            });
            t.quitSafely();
            codecHandler = null;
            codecThread = null;
        } else if (producer != null) {
            producer.release();
        }
        producer = null;
        emit("off", 0, 0);
    }

    private void loop() {
        while (running) {
            String[] phone = watcher.livePhone("screen");
            if (phone == null) {
                emit("waiting", 0, 0);
                sleep(1000);
                continue;
            }
            emit("connecting", 0, 0);
            for (byte[] key : LinkKeys.keysFor(prefs, phone[0])) {
                if (!running) return;
                if (session(phone, key)) break;
            }
            sleep(1000);
        }
    }

    /** One connection; true once the phone accepted the key (the stream then ran until it ended). */
    private boolean session(String[] phone, byte[] key) {
        Socket s = new Socket();
        Runnable ping = null;
        try {
            LinkKeys.ensureIdentity(prefs);
            String tvId = prefs.getString("tv_id", null);
            String name = Settings.Global.getString(context.getContentResolver(), "device_name");
            String tvName = name == null || name.isEmpty() ? Build.MODEL : name;
            s.setTcpNoDelay(true);
            s.setReceiveBufferSize(1 << 20);
            s.connect(new InetSocketAddress(phone[2], Integer.parseInt(phone[3])), 1500);
            s.setSoTimeout(4000);
            socket = s;
            if (!running) return true;
            DataInputStream in = new DataInputStream(new BufferedInputStream(s.getInputStream(), 256 * 1024));
            DataOutputStream o = new DataOutputStream(new BufferedOutputStream(s.getOutputStream()));
            byte[] magic = new byte[4];
            in.readFully(magic);
            if (!Arrays.equals(magic, LinkCrypto.MAGIC)) return false;
            byte[] nonceP = new byte[16];
            in.readFully(nonceP);
            String phoneId = LinkCrypto.readShortUtf(in, LinkCrypto.MAX_ID);
            LinkCrypto.readShortUtf(in, LinkCrypto.MAX_NAME);
            if (!phoneId.equals(phone[0])) return false;

            byte[] nonceT = new byte[16];
            new SecureRandom().nextBytes(nonceT);
            o.writeByte(MODE_AUTH);
            o.write(nonceT);
            o.writeUTF(tvId);
            o.writeUTF(tvName);
            o.write(LinkCrypto.mac(key, LinkCrypto.TV_AUTH, nonceP, nonceT, tvId, phoneId));
            o.flush();
            if (in.readUnsignedByte() != 0) return false;
            byte[] proof = new byte[32];
            in.readFully(proof);
            if (!MessageDigest.isEqual(proof, LinkCrypto.mac(key, LinkCrypto.PHONE_AUTH, nonceT, nonceP, phoneId, tvId))) {
                return false;
            }
            if (!running) return true;
            s.setSoTimeout(8000);
            SecureChannel ch = SecureChannel.forTv(key, nonceP, nonceT, tvId, phoneId);
            channel = ch;
            out = o;
            sendRaw(T_START);
            ping = new Runnable() {
                @Override
                public void run() {
                    if (socket != s) return;
                    sendRaw(T_PING);
                    ui.postDelayed(this, PING_MS);
                }
            };
            ui.postDelayed(ping, PING_MS);
            readLoop(in, ch);
            return true;
        } catch (Exception e) {
            Log.i(TAG, "session: " + e);
            return socket == s;
        } finally {
            if (ping != null) ui.removeCallbacks(ping);
            if (socket == s) {
                socket = null;
                out = null;
                channel = null;
            }
            closeQuietly(s);
            Handler h = codecHandler;
            if (h != null) h.post(this::releaseDecoder);
            emit("waiting", 0, 0);
        }
    }

    private void readLoop(DataInputStream in, SecureChannel ch) throws Exception {
        while (running) {
            SecureChannel.Message m = ch.read(in, MAX_VIDEO);
            int type = m.type;
            if (type != P_VIDEO && m.length > MAX_MESSAGE) throw new IOException("bad packet");
            DataInputStream p = new DataInputStream(new ByteArrayInputStream(m.data, 0, m.length));
            if (type == P_VIDEO) {
                if (m.length < 9) throw new IOException("bad video packet");
                int flags = p.readUnsignedByte();
                long pts = p.readLong();
                queuePacket(m.data, 9, m.length - 9, pts, (flags & FLAG_CONFIG) != 0);
                continue;
            }
            if (type == P_FORMAT) {
                configureDecoder(p.readInt(), p.readInt());
            } else if (type == P_SOURCE) {
                String src = p.readUTF();
                if (!"screen".equals(src)) emit("paused", 0, 0);
            } else if (type == P_ERROR) {
                emit("paused", 0, 0);
            }
        }
    }

    private void sendRaw(int type) {
        Socket s = socket;
        DataOutputStream o = out;
        SecureChannel ch = channel;
        if (o == null || s == null || ch == null) return;
        sender.execute(() -> {
            try {
                synchronized (o) {
                    ch.write(o, type, new byte[0], 0, 0);
                }
            } catch (IOException e) {
                closeQuietly(s);
            }
        });
    }

    private void configureDecoder(int width, int height) throws Exception {
        Handler h = codecHandler;
        if (h == null) throw new IOException("stopped");
        java.util.concurrent.CountDownLatch done = new java.util.concurrent.CountDownLatch(1);
        Exception[] error = new Exception[1];
        h.post(() -> {
            try {
                releaseDecoder();
                freeInputs.clear();
                TextureRegistry.SurfaceProducer pr = producer;
                if (pr == null) throw new IOException("No video surface");
                pr.setSize(width, height);
                Surface target = pr.getSurface();
                MediaCodec codec = MediaCodec.createDecoderByType(MediaFormat.MIMETYPE_VIDEO_AVC);
                decoder = codec;
                codec.setCallback(new MediaCodec.Callback() {
                    private boolean first = true;

                    @Override
                    public void onInputBufferAvailable(@NonNull MediaCodec c, int index) {
                        if (c == decoder) freeInputs.offer(index);
                    }

                    @Override
                    public void onOutputBufferAvailable(@NonNull MediaCodec c, int index, @NonNull MediaCodec.BufferInfo info) {
                        if (c != decoder) return;
                        c.releaseOutputBuffer(index, true);
                        if (first) {
                            first = false;
                            emit("playing", width, height);
                        }
                    }

                    @Override
                    public void onError(@NonNull MediaCodec c, @NonNull MediaCodec.CodecException ex) {
                        Log.w(TAG, "decoder error", ex);
                    }

                    @Override
                    public void onOutputFormatChanged(@NonNull MediaCodec c, @NonNull MediaFormat format) {
                    }
                }, h);
                MediaFormat f = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, width, height);
                f.setInteger(MediaFormat.KEY_LOW_LATENCY, 1);
                try {
                    codec.configure(f, target, null, 0);
                } catch (Exception lowLatencyUnsupported) {
                    codec.reset();
                    codec.configure(MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, width, height),
                            target, null, 0);
                }
                codec.start();
            } catch (Exception ex) {
                error[0] = ex;
            } finally {
                done.countDown();
            }
        });
        done.await();
        if (error[0] != null) throw error[0];
    }

    private void queuePacket(byte[] data, int offset, int length, long pts, boolean config) throws InterruptedException {
        MediaCodec codec = decoder;
        if (codec == null) return;
        Integer index = freeInputs.poll(500, TimeUnit.MILLISECONDS);
        if (index == null || codec != decoder) return;
        try {
            ByteBuffer b = codec.getInputBuffer(index);
            if (b == null || b.capacity() < length) return;
            b.clear();
            b.put(data, offset, length);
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

    private static Map<String, Object> state(String state, int width, int height) {
        Map<String, Object> m = new HashMap<>();
        m.put("state", state);
        m.put("width", width);
        m.put("height", height);
        return m;
    }

    private void emit(String state, int width, int height) {
        if (!running && !"off".equals(state)) return;
        Map<String, Object> m = state(state, width, height);
        ui.post(() -> {
            if (m.equals(lastEvent)) return;
            lastEvent = m;
            if (sink != null) sink.success(m);
        });
    }

    private void sleep(long ms) {
        try {
            Thread.sleep(ms);
        } catch (InterruptedException ignored) {
        }
    }

    private static void closeQuietly(Socket s) {
        try {
            s.close();
        } catch (IOException ignored) {
        }
    }
}
