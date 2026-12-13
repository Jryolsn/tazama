package com.omeda.arc;

import android.content.SharedPreferences;
import android.util.Base64;

import java.security.SecureRandom;
import java.util.ArrayList;
import java.util.List;

/**
 * Keys in the "phone_camera" prefs: tv_key (given to phones by the QR code) and pkey.&lt;phoneId&gt; (one per phone
 * that paired with the code, from ECDH). Used by PhoneCameraActivity and LinkWakeService.
 */
final class LinkKeys {
    /** Protocol v1 sent tv_key in plain text during code pairing, so a key from before v2 counts as leaked. */
    private static final int KEY_VERSION = 2;

    private LinkKeys() {
    }

    /** Replaces a v1 tv_key and forgets every paired phone (they must pair again). No-op before the first pairing. */
    static synchronized void migrate(SharedPreferences p) {
        if (p.getString("tv_id", null) == null || p.getInt("key_version", 1) >= KEY_VERSION) return;
        SharedPreferences.Editor e = p.edit()
                .putString("tv_key", Base64.encodeToString(random(32), Base64.NO_WRAP))
                .putInt("key_version", KEY_VERSION);
        forget(p, e);
        e.commit();
    }

    /** Creates tv_id and tv_key if missing. */
    static synchronized void ensureIdentity(SharedPreferences p) {
        migrate(p);
        if (p.getString("tv_id", null) != null && p.getString("tv_key", null) != null) return;
        StringBuilder sb = new StringBuilder();
        for (byte b : random(8)) sb.append(String.format("%02x", b));
        p.edit().putString("tv_id", sb.toString())
                .putString("tv_key", Base64.encodeToString(random(32), Base64.NO_WRAP))
                .putInt("key_version", KEY_VERSION)
                .commit();
    }

    static byte[] tvKey(SharedPreferences p) {
        String k = p.getString("tv_key", null);
        return k == null ? null : Base64.decode(k, Base64.NO_WRAP);
    }

    /** Keys the phone may hold, most likely first: its own from a code pairing, then the QR code's tv_key. */
    static List<byte[]> keysFor(SharedPreferences p, String phoneId) {
        List<byte[]> keys = new ArrayList<>();
        String own = p.getString("pkey." + phoneId, null);
        if (own != null) keys.add(Base64.decode(own, Base64.NO_WRAP));
        byte[] tv = tvKey(p);
        if (tv != null) keys.add(tv);
        return keys;
    }

    static void savePhoneKey(SharedPreferences p, String phoneId, byte[] key) {
        p.edit().putString("pkey." + phoneId, Base64.encodeToString(key, Base64.NO_WRAP)).apply();
    }

    /** The phone scanned the QR code again, so its own key is gone. */
    static void dropPhoneKey(SharedPreferences p, String phoneId) {
        if (p.contains("pkey." + phoneId)) p.edit().remove("pkey." + phoneId).apply();
    }

    /** Forgets all phones and their keys. */
    static synchronized void forgetPhones(SharedPreferences p) {
        SharedPreferences.Editor e = p.edit();
        forget(p, e);
        e.apply();
    }

    private static void forget(SharedPreferences p, SharedPreferences.Editor e) {
        e.remove("phones").remove("last_id").remove("last_host").remove("last_port");
        for (String k : p.getAll().keySet()) if (k.startsWith("pkey.")) e.remove(k);
    }

    private static byte[] random(int n) {
        byte[] b = new byte[n];
        new SecureRandom().nextBytes(b);
        return b;
    }
}
