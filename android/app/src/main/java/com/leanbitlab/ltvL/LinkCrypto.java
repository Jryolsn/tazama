package com.omeda.arc;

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
 * Tazama Link protocol v2 constants and crypto, shared by PhoneCameraActivity and LinkWakeService.
 * Must stay byte-for-byte equal to Protocol in camera-app (see camera-app/PROTOCOL.md).
 */
final class LinkCrypto {
    static final byte[] MAGIC = {'T', 'Z', 'C', '2'};
    static final byte[] WAKE_MAGIC = {'T', 'Z', 'W', '2'};

    static final String TV_AUTH = "TZC2/tv-auth";
    static final String PHONE_AUTH = "TZC2/phone-auth";
    static final String PAIR_TV = "TZC2/pair-tv";
    static final String PAIR_PHONE = "TZC2/pair-phone";
    static final String PAIR_KEY = "TZC2/pair-key";
    static final String WAKE = "TZW2/wake";

    static final int MAX_ID = 64;
    static final int MAX_NAME = 128;
    static final int MAX_PUBLIC_KEY = 256;

    private LinkCrypto() {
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
