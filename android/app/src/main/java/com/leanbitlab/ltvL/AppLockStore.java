package com.omeda.arc;

import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.security.spec.KeySpec;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Map;
import java.util.Set;

import javax.crypto.SecretKeyFactory;
import javax.crypto.spec.PBEKeySpec;

/**
 * App lock state: which apps are locked, the PIN (salted PBKDF2, never stored in clear), and which locked
 * app is open right now after its PIN was entered.
 */
final class AppLockStore {
    private static final String PREFS = "arc_app_lock";
    private static final String KEY_LOCKED = "locked_packages";
    private static final String KEY_PIN_HASH = "pin_hash";
    private static final String KEY_PIN_SALT = "pin_salt";
    private static final String KEY_RELOCK = "relock_minutes";
    private static final String KEY_TYPE = "lock_type";
    private static final String KEY_LENGTH = "secret_length";
    /** Hash format: absent = legacy single SHA-256, 2 = PBKDF2. */
    private static final String KEY_HASH_VERSION = "pin_hash_v";
    private static final String KEY_FAILED = "failed_tries";
    private static final String KEY_BLOCKED_UNTIL = "blocked_until";
    private static final String KEY_LOCKOUTS = "lockouts";

    private static final int HASH_V_PBKDF2 = 2;
    private static final int PBKDF2_ITERATIONS = 50_000;
    /** Wrong tries before a pause. */
    static final int MAX_TRIES = 5;
    /** Pause after each run of wrong tries, growing; the last one repeats. */
    private static final long[] LOCKOUT_MS = {30_000, 60_000, 5 * 60_000, 15 * 60_000};

    /** The secret is four digits. */
    static final String TYPE_PIN = "pin";
    /** The secret is 4-8 remote presses: U, D, L, R and O (OK). */
    static final String TYPE_PATTERN = "pattern";
    /** Locked from the start (can be unlocked): from these the lock could be switched off or Arc removed. */
    private static final String[] PROTECTED_PACKAGES = {"com.android.tv.settings", "com.android.vending"};

    /** How long an app stays open after its PIN: until it is left (the default). */
    static final int RELOCK_ON_LEAVE = 0;
    /** ... or until the TV goes to sleep. Any positive value is minutes. */
    static final int RELOCK_ON_SLEEP = -1;

    /** Locked apps whose PIN was entered, and when (elapsed realtime ms). Kept in memory only. */
    private static final Map<String, Long> unlocked = new HashMap<>();

    private AppLockStore() {
    }

    private static SharedPreferences prefs(Context context) {
        return context.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
    }

    static Set<String> lockedPackages(Context context) {
        return new HashSet<>(prefs(context).getStringSet(KEY_LOCKED, new HashSet<>()));
    }

    /**
     * The PIN screen that must come before a locked app, or null when the app may start right away.
     * Starting the app through this keeps it from flashing up before the lock screen.
     */
    static Intent gateIntent(Context context, String packageName) {
        if (packageName == null || !hasPin(context) || !isLocked(context, packageName)
                || isUnlocked(context, packageName)) {
            return null;
        }
        return new Intent(context, PinGateActivity.class)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                .putExtra(PinActivity.EXTRA_MODE, PinActivity.MODE_GATE)
                .putExtra(PinActivity.EXTRA_PACKAGE, packageName)
                .putExtra(PinActivity.EXTRA_LAUNCH, true);
    }

    static boolean isLocked(Context context, String packageName) {
        return packageName != null && lockedPackages(context).contains(packageName);
    }

    static void setLocked(Context context, String packageName, boolean locked) {
        Set<String> set = lockedPackages(context);
        if (locked) set.add(packageName); else set.remove(packageName);
        prefs(context).edit().putStringSet(KEY_LOCKED, set).apply();
    }

    static boolean hasPin(Context context) {
        return prefs(context).contains(KEY_PIN_HASH);
    }

    static int relockMinutes(Context context) {
        return prefs(context).getInt(KEY_RELOCK, RELOCK_ON_LEAVE);
    }

    static void setRelockMinutes(Context context, int minutes) {
        prefs(context).edit().putInt(KEY_RELOCK, minutes).apply();
        unlocked.clear();
    }

    static String lockType(Context context) {
        return prefs(context).getString(KEY_TYPE, TYPE_PIN);
    }

    /** Length of the stored secret, so a remote pattern can be checked as soon as it is complete. */
    static int secretLength(Context context) {
        return prefs(context).getInt(KEY_LENGTH, 4);
    }

    static void setPin(Context context, String pin) {
        setSecret(context, TYPE_PIN, pin);
    }

    static void setSecret(Context context, String type, String pin) {
        boolean first = !hasPin(context);
        byte[] salt = new byte[16];
        new SecureRandom().nextBytes(salt);
        String saltHex = hex(salt);
        prefs(context).edit()
                .putString(KEY_PIN_SALT, saltHex)
                .putString(KEY_PIN_HASH, pbkdf2(saltHex, pin))
                .putInt(KEY_HASH_VERSION, HASH_V_PBKDF2)
                .putString(KEY_TYPE, type)
                .putInt(KEY_LENGTH, pin.length())
                .apply();
        if (first) {
            for (String pkg : PROTECTED_PACKAGES) setLocked(context, pkg, true);
        }
    }

    static boolean checkPin(Context context, String pin) {
        SharedPreferences p = prefs(context);
        String salt = p.getString(KEY_PIN_SALT, null);
        String expected = p.getString(KEY_PIN_HASH, null);
        if (salt == null || expected == null) return false;
        boolean legacy = p.getInt(KEY_HASH_VERSION, 1) != HASH_V_PBKDF2;
        String actual = legacy ? sha256(salt, pin) : pbkdf2(salt, pin);
        boolean ok = MessageDigest.isEqual(
                expected.getBytes(StandardCharsets.UTF_8), actual.getBytes(StandardCharsets.UTF_8));
        if (ok && legacy) {
            // Upgrade the stored hash now that the PIN is known.
            p.edit().putString(KEY_PIN_HASH, pbkdf2(salt, pin)).putInt(KEY_HASH_VERSION, HASH_V_PBKDF2).apply();
        }
        return ok;
    }

    /** Milliseconds left of the pause after too many wrong tries, or 0. Survives process death. */
    static long blockedForMs(Context context) {
        SharedPreferences p = prefs(context);
        long until = p.getLong(KEY_BLOCKED_UNTIL, 0);
        long left = until - System.currentTimeMillis();
        long max = LOCKOUT_MS[LOCKOUT_MS.length - 1];
        if (left > max) {
            // The clock was moved back: do not lock out for longer than the longest pause.
            p.edit().putLong(KEY_BLOCKED_UNTIL, System.currentTimeMillis() + max).apply();
            return max;
        }
        return Math.max(0, left);
    }

    /** Counts a wrong secret. Returns the pause that starts now, or 0 if there are tries left. */
    static long recordFailure(Context context) {
        SharedPreferences p = prefs(context);
        int tries = p.getInt(KEY_FAILED, 0) + 1;
        if (tries < MAX_TRIES) {
            p.edit().putInt(KEY_FAILED, tries).commit();
            return 0;
        }
        int lockouts = p.getInt(KEY_LOCKOUTS, 0);
        long wait = LOCKOUT_MS[Math.min(lockouts, LOCKOUT_MS.length - 1)];
        p.edit()
                .putInt(KEY_FAILED, 0)
                .putInt(KEY_LOCKOUTS, lockouts + 1)
                .putLong(KEY_BLOCKED_UNTIL, System.currentTimeMillis() + wait)
                .commit();
        return wait;
    }

    static void clearFailures(Context context) {
        prefs(context).edit().remove(KEY_FAILED).remove(KEY_LOCKOUTS).remove(KEY_BLOCKED_UNTIL).apply();
    }

    /** True if this locked app may show now, because its PIN was entered and that is still valid. */
    static synchronized boolean isUnlocked(Context context, String packageName) {
        Long at = unlocked.get(packageName);
        if (at == null) return false;
        int minutes = relockMinutes(context);
        if (minutes > 0 && android.os.SystemClock.elapsedRealtime() - at > minutes * 60_000L) {
            unlocked.remove(packageName);
            return false;
        }
        return true;
    }

    static synchronized void unlock(String packageName) {
        unlocked.put(packageName, android.os.SystemClock.elapsedRealtime());
    }

    /** Another app came to the front: in "until I leave the app" mode, everything locks again. */
    static synchronized void onAppLeft(Context context, String newForeground) {
        if (relockMinutes(context) != RELOCK_ON_LEAVE) return;
        unlocked.keySet().removeIf(pkg -> !pkg.equals(newForeground));
    }

    /** The TV went to sleep: lock everything again in every mode. */
    static synchronized void relockAll() {
        unlocked.clear();
    }

    private static String pbkdf2(String salt, String pin) {
        try {
            KeySpec spec = new PBEKeySpec(pin.toCharArray(), salt.getBytes(StandardCharsets.UTF_8),
                    PBKDF2_ITERATIONS, 256);
            return hex(SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256").generateSecret(spec).getEncoded());
        } catch (Exception e) {
            throw new IllegalStateException(e);
        }
    }

    /** Legacy format, only read to migrate existing PINs. */
    private static String sha256(String salt, String pin) {
        try {
            MessageDigest digest = MessageDigest.getInstance("SHA-256");
            return hex(digest.digest((salt + ":" + pin).getBytes(StandardCharsets.UTF_8)));
        } catch (Exception e) {
            throw new IllegalStateException(e);
        }
    }

    private static String hex(byte[] bytes) {
        StringBuilder sb = new StringBuilder();
        for (byte b : bytes) sb.append(String.format("%02x", b));
        return sb.toString();
    }
}
