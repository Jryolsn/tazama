package com.jryolsn.tazama.camera;

import java.io.ByteArrayOutputStream;
import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.security.KeyFactory;
import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.PrivateKey;
import java.security.PublicKey;
import java.security.spec.ECGenParameterSpec;
import java.security.spec.X509EncodedKeySpec;

import javax.crypto.KeyAgreement;
import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;

/**
 * Wire protocol shared with the TV (Tazama PhoneCameraActivity and LinkWakeService). See camera-app/PROTOCOL.md.
 * The crypto helpers must stay byte-for-byte equal to the TV's LinkCrypto.
 */
final class Protocol {
    static final int PORT = 47800;
    static final String SERVICE_TYPE = "_tazamacam._tcp";
    static final byte[] MAGIC = {'T', 'Z', 'C', '3'};
    static final byte[] WAKE_MAGIC = {'T', 'Z', 'W', '3'};

    static final int MODE_AUTH = 1;
    static final int MODE_PAIR_CODE = 2;
    static final int RESULT_OK = 0;
    static final int RESULT_DENIED = 1;

    static final String TV_AUTH = "TZC2/tv-auth";
    static final String PHONE_AUTH = "TZC2/phone-auth";
    static final String PAIR_TV = "TZC2/pair-tv";
    static final String PAIR_PHONE = "TZC2/pair-phone";
    static final String PAIR_KEY = "TZC2/pair-key";
    static final String WAKE = "TZW2/wake";

    /** Handshake limits: ids and names are short, public keys are X.509 P-256 (91 bytes). */
    static final int MAX_ID = 64;
    static final int MAX_NAME = 128;
    static final int MAX_PUBLIC_KEY = 256;
    /** TV to phone messages. */
    static final int MAX_MESSAGE = 64 * 1024;

    // TV -> phone
    static final int T_SET = 1;
    static final int T_START = 2;
    static final int T_PING = 3; // keepalive, empty

    // phone -> TV
    static final int P_FORMAT = 1;
    static final int P_STATE = 2;
    static final int P_VIDEO = 3;
    static final int P_ERROR = 4;
    static final int P_SOURCE = 5; // UTF: camera, screen, paused
    static final int P_PONG = 6; // answer to T_PING, empty

    static final int FLAG_CONFIG = 1;
    static final int FLAG_KEY = 2;

    private Protocol() {
    }

    /** HMAC-SHA256 over a label and length-prefixed fields, so a MAC made for one role never fits another. */
    static byte[] mac(byte[] key, String label, Object... fields) {
        try {
            Mac mac = Mac.getInstance("HmacSHA256");
            mac.init(new SecretKeySpec(key, "HmacSHA256"));
            update(mac, label.getBytes(StandardCharsets.UTF_8));
            for (Object f : fields) {
                update(mac, f instanceof String ? ((String) f).getBytes(StandardCharsets.UTF_8) : (byte[]) f);
            }
            return mac.doFinal();
        } catch (Exception e) {
            throw new IllegalStateException(e);
        }
    }

    private static void update(Mac mac, byte[] b) {
        int n = b.length;
        mac.update(new byte[]{(byte) (n >>> 24), (byte) (n >>> 16), (byte) (n >>> 8), (byte) n});
        mac.update(b);
    }

    static KeyPair ephemeralKeyPair() {
        try {
            KeyPairGenerator g = KeyPairGenerator.getInstance("EC");
            g.initialize(new ECGenParameterSpec("secp256r1"));
            return g.generateKeyPair();
        } catch (Exception e) {
            throw new IllegalStateException(e);
        }
    }

    /** ECDH shared secret from our private key and the other side's X.509-encoded public key. */
    static byte[] agree(PrivateKey own, byte[] otherPublic) throws IOException {
        try {
            PublicKey other = KeyFactory.getInstance("EC").generatePublic(new X509EncodedKeySpec(otherPublic));
            KeyAgreement ka = KeyAgreement.getInstance("ECDH");
            ka.init(own);
            ka.doPhase(other, true);
            return ka.generateSecret();
        } catch (Exception e) {
            throw new IOException("bad public key", e);
        }
    }

    /** Per-phone key from a code pairing. */
    static byte[] pairKey(byte[] shared, byte[] nonceP, byte[] nonceT, String tvId, String phoneId,
                          byte[] pkTv, byte[] pkPhone) {
        return mac(shared, PAIR_KEY, nonceP, nonceT, tvId, phoneId, pkTv, pkPhone);
    }

    static String readShortUtf(DataInputStream in, int max) throws IOException {
        int n = in.readUnsignedShort();
        if (n > max) throw new IOException("string too long");
        byte[] b = new byte[n];
        in.readFully(b);
        return new java.io.DataInputStream(new java.io.ByteArrayInputStream(withLength(b))).readUTF();
    }

    private static byte[] withLength(byte[] b) {
        try {
            ByteArrayOutputStream bo = new ByteArrayOutputStream(b.length + 2);
            DataOutputStream o = new DataOutputStream(bo);
            o.writeShort(b.length);
            o.write(b);
            return bo.toByteArray();
        } catch (IOException e) {
            throw new IllegalStateException(e);
        }
    }

    static byte[] readBlob(DataInputStream in, int max) throws IOException {
        int n = in.readUnsignedShort();
        if (n > max) throw new IOException("field too long");
        byte[] b = new byte[n];
        in.readFully(b);
        return b;
    }

    static void writeBlob(DataOutputStream out, byte[] b) throws IOException {
        out.writeShort(b.length);
        out.write(b);
    }
}
