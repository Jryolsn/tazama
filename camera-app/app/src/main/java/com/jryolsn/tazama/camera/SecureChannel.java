package com.jryolsn.tazama.camera;

import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;

import javax.crypto.Cipher;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.SecretKeySpec;

/**
 * Encrypted messages after the handshake (PROTOCOL.md, "Encryption"). Each direction has its own AES-256-GCM key
 * derived from the pairing key and both nonces, and a message counter as IV, so nothing repeats and a message
 * cannot be dropped, replayed or reordered without the next read failing. Must match the copy in the other app.
 */
final class SecureChannel {
    static final String PHONE_TO_TV = "TZC3/phone-to-tv";
    static final String TV_TO_PHONE = "TZC3/tv-to-phone";
    static final String WAKE = "TZW3/wake";
    private static final int TAG_BYTES = 16;

    private final SecretKeySpec sendKey;
    private final SecretKeySpec receiveKey;
    private final Cipher sendCipher;
    private final Cipher receiveCipher;
    private long sent;
    private long received;

    /** One message: type and payload. */
    static final class Message {
        final int type;
        final byte[] data;
        final int length;

        Message(int type, byte[] data, int length) {
            this.type = type;
            this.data = data;
            this.length = length;
        }
    }

    private SecureChannel(byte[] sendKey, byte[] receiveKey) {
        try {
            this.sendKey = new SecretKeySpec(sendKey, "AES");
            this.receiveKey = new SecretKeySpec(receiveKey, "AES");
            sendCipher = Cipher.getInstance("AES/GCM/NoPadding");
            receiveCipher = Cipher.getInstance("AES/GCM/NoPadding");
        } catch (GeneralSecurityException e) {
            throw new IllegalStateException(e);
        }
    }

    /** Keys for one connection, from the handshake fields. */
    static SecureChannel forPhone(byte[] key, byte[] nonceP, byte[] nonceT, String tvId, String phoneId) {
        return new SecureChannel(derive(key, PHONE_TO_TV, nonceP, nonceT, tvId, phoneId),
                derive(key, TV_TO_PHONE, nonceP, nonceT, tvId, phoneId));
    }

    static SecureChannel forTv(byte[] key, byte[] nonceP, byte[] nonceT, String tvId, String phoneId) {
        return new SecureChannel(derive(key, TV_TO_PHONE, nonceP, nonceT, tvId, phoneId),
                derive(key, PHONE_TO_TV, nonceP, nonceT, tvId, phoneId));
    }

    private static byte[] derive(byte[] key, String label, byte[] nonceP, byte[] nonceT, String tvId, String phoneId) {
        return Protocol.mac(key, label, nonceP, nonceT, tvId, phoneId);
    }

    private static byte[] iv(long counter) {
        byte[] iv = new byte[12];
        for (int i = 0; i < 8; i++) iv[11 - i] = (byte) (counter >>> (8 * i));
        return iv;
    }

    /** Writes type + payload as one encrypted frame: int length, ciphertext (with tag). Caller serializes writes. */
    void write(DataOutputStream out, int type, byte[] payload, int offset, int length) throws IOException {
        byte[] plain = new byte[1 + length];
        plain[0] = (byte) type;
        System.arraycopy(payload, offset, plain, 1, length);
        byte[] sealed;
        try {
            sendCipher.init(Cipher.ENCRYPT_MODE, sendKey, new GCMParameterSpec(TAG_BYTES * 8, iv(sent++)));
            sealed = sendCipher.doFinal(plain);
        } catch (GeneralSecurityException e) {
            throw new IOException("encrypt", e);
        }
        out.writeInt(sealed.length);
        out.write(sealed);
        out.flush();
    }

    /** Reads one frame; a frame whose payload exceeds [maxPayload] or fails to decrypt closes the connection. */
    Message read(DataInputStream in, int maxPayload) throws IOException {
        int len = in.readInt();
        if (len < 1 + TAG_BYTES || len > maxPayload + 1 + TAG_BYTES) throw new IOException("bad frame");
        byte[] sealed = new byte[len];
        in.readFully(sealed);
        byte[] plain;
        try {
            receiveCipher.init(Cipher.DECRYPT_MODE, receiveKey, new GCMParameterSpec(TAG_BYTES * 8, iv(received++)));
            plain = receiveCipher.doFinal(sealed);
        } catch (GeneralSecurityException e) {
            throw new IOException("bad frame", e);
        }
        byte[] data = new byte[plain.length - 1];
        System.arraycopy(plain, 1, data, 0, data.length);
        return new Message(plain[0] & 0xff, data, data.length);
    }

    /** Seals the wake view (full, home, status:...) with a key only this nonce uses. */
    static byte[] sealWake(byte[] key, byte[] nonce, String tvId, String phoneId, String view) {
        try {
            Cipher c = Cipher.getInstance("AES/GCM/NoPadding");
            c.init(Cipher.ENCRYPT_MODE, new SecretKeySpec(Protocol.mac(key, WAKE, nonce, tvId, phoneId), "AES"),
                    new GCMParameterSpec(TAG_BYTES * 8, new byte[12]));
            return c.doFinal(view.getBytes(StandardCharsets.UTF_8));
        } catch (GeneralSecurityException e) {
            throw new IllegalStateException(e);
        }
    }

    /** The view, or null if [sealed] was not made with [key]. */
    static String openWake(byte[] key, byte[] nonce, String tvId, String phoneId, byte[] sealed) {
        try {
            Cipher c = Cipher.getInstance("AES/GCM/NoPadding");
            c.init(Cipher.DECRYPT_MODE, new SecretKeySpec(Protocol.mac(key, WAKE, nonce, tvId, phoneId), "AES"),
                    new GCMParameterSpec(TAG_BYTES * 8, new byte[12]));
            return new String(c.doFinal(sealed), StandardCharsets.UTF_8);
        } catch (GeneralSecurityException e) {
            return null;
        }
    }
}
