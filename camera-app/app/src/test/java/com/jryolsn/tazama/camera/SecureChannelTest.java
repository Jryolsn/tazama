package com.jryolsn.tazama.camera;

import static org.junit.Assert.assertArrayEquals;
import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.fail;

import org.junit.Test;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.IOException;
import java.util.Arrays;

public class SecureChannelTest {
    private static final byte[] KEY = new byte[32];
    private static final byte[] NP = new byte[16];
    private static final byte[] NT = new byte[16];

    static {
        Arrays.fill(KEY, (byte) 7);
        Arrays.fill(NP, (byte) 1);
        Arrays.fill(NT, (byte) 2);
    }

    @Test
    public void phoneToTvRoundTrip() throws IOException {
        SecureChannel phone = SecureChannel.forPhone(KEY, NP, NT, "tv", "phone");
        SecureChannel tv = SecureChannel.forTv(KEY, NP, NT, "tv", "phone");
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        DataOutputStream out = new DataOutputStream(bytes);
        byte[] video = {9, 8, 7, 6, 5};
        phone.write(out, 3, video, 1, 3);
        phone.write(out, 6, new byte[0], 0, 0);
        DataInputStream in = new DataInputStream(new ByteArrayInputStream(bytes.toByteArray()));
        SecureChannel.Message a = tv.read(in, 1024);
        assertEquals(3, a.type);
        assertArrayEquals(new byte[]{8, 7, 6}, Arrays.copyOf(a.data, a.length));
        SecureChannel.Message b = tv.read(in, 1024);
        assertEquals(6, b.type);
        assertEquals(0, b.length);
    }

    @Test
    public void tamperedOrReplayedFramesFail() throws IOException {
        SecureChannel phone = SecureChannel.forPhone(KEY, NP, NT, "tv", "phone");
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        phone.write(new DataOutputStream(bytes), 5, new byte[]{1, 2, 3}, 0, 3);
        byte[] frame = bytes.toByteArray();

        byte[] tampered = frame.clone();
        tampered[tampered.length - 1] ^= 1;
        expectFailure(SecureChannel.forTv(KEY, NP, NT, "tv", "phone"), tampered);

        // The same frame twice: the second has the wrong counter.
        byte[] twice = new byte[frame.length * 2];
        System.arraycopy(frame, 0, twice, 0, frame.length);
        System.arraycopy(frame, 0, twice, frame.length, frame.length);
        SecureChannel tv = SecureChannel.forTv(KEY, NP, NT, "tv", "phone");
        DataInputStream in = new DataInputStream(new ByteArrayInputStream(twice));
        tv.read(in, 1024);
        try {
            tv.read(in, 1024);
            fail("replay accepted");
        } catch (IOException expected) {
        }

        // Its own direction does not decrypt as the other.
        expectFailure(SecureChannel.forPhone(KEY, NP, NT, "tv", "phone"), frame);
    }

    @Test
    public void wakeOpensOnlyWithTheSameKeyAndNonce() {
        byte[] sealed = SecureChannel.sealWake(KEY, NP, "tv", "phone", "status:screen");
        assertEquals("status:screen", SecureChannel.openWake(KEY, NP, "tv", "phone", sealed));
        assertNull(SecureChannel.openWake(KEY, NT, "tv", "phone", sealed));
        byte[] other = KEY.clone();
        other[0] = 1;
        assertNull(SecureChannel.openWake(other, NP, "tv", "phone", sealed));
    }

    private static void expectFailure(SecureChannel tv, byte[] frame) {
        try {
            tv.read(new DataInputStream(new ByteArrayInputStream(frame)), 1024);
            fail("bad frame accepted");
        } catch (IOException expected) {
        }
    }
}
