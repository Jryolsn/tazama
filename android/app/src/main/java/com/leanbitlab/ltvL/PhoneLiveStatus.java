package com.omeda.arc;

import android.os.SystemClock;

import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CopyOnWriteArrayList;

/**
 * What each paired phone shows ("screen", "camera"), as it told LinkWakeService in a sealed status message.
 * A phone repeats its status every minute while it is live, so an entry older than STALE_MS is gone.
 */
final class PhoneLiveStatus {
    private static final long STALE_MS = 150_000;
    private static final Map<String, Object[]> STATUS = new ConcurrentHashMap<>();
    private static final CopyOnWriteArrayList<Runnable> LISTENERS = new CopyOnWriteArrayList<>();

    private PhoneLiveStatus() {
    }

    static void set(String phoneId, String source) {
        Object[] old = source.isEmpty() ? STATUS.remove(phoneId)
                : STATUS.put(phoneId, new Object[]{source, SystemClock.elapsedRealtime()});
        if (old == null ? !source.isEmpty() : !source.equals(old[0])) {
            for (Runnable l : LISTENERS) l.run();
        }
    }

    /** "screen", "camera" or "". Any thread. */
    static String get(String phoneId) {
        Object[] s = STATUS.get(phoneId);
        if (s == null) return "";
        if (SystemClock.elapsedRealtime() - (Long) s[1] > STALE_MS) {
            STATUS.remove(phoneId);
            return "";
        }
        return (String) s[0];
    }

    static void addListener(Runnable l) {
        LISTENERS.add(l);
    }

    static void removeListener(Runnable l) {
        LISTENERS.remove(l);
    }
}
