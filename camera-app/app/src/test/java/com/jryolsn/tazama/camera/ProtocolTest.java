package com.jryolsn.tazama.camera;

import static org.junit.Assert.assertArrayEquals;
import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertThrows;

import org.junit.Test;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.IOException;
import java.security.KeyPair;
import java.util.Arrays;

public class ProtocolTest {
    private final byte[] key = new byte[32];
    private final byte[] nonceP = new byte[16];
    private final byte[] nonceT = new byte[16];

    public ProtocolTest() {
        Arrays.fill(key, (byte) 7);
        nonceT[0] = 1;
    }

    @Test
    public void macDiffersPerRole() {
        String[] labels = {Protocol.TV_AUTH, Protocol.PHONE_AUTH, Protocol.PAIR_TV, Protocol.PAIR_PHONE,
                Protocol.PAIR_KEY, Protocol.WAKE};
        for (int i = 0; i < labels.length; i++) {
            for (int j = i + 1; j < labels.length; j++) {
                assertFalse(labels[i] + " vs " + labels[j], Arrays.equals(
                        Protocol.mac(key, labels[i], nonceP, nonceT, "tv", "phone"),
                        Protocol.mac(key, labels[j], nonceP, nonceT, "tv", "phone")));
            }
        }
    }

    @Test
    public void macFieldsAreLengthPrefixed() {
        assertFalse(Arrays.equals(Protocol.mac(key, Protocol.WAKE, "ab", "c"), Protocol.mac(key, Protocol.WAKE, "a", "bc")));
    }

    @Test
    public void macDependsOnDirection() {
        assertFalse(Arrays.equals(
                Protocol.mac(key, Protocol.TV_AUTH, nonceP, nonceT, "tv", "phone"),
                Protocol.mac(key, Protocol.TV_AUTH, nonceT, nonceP, "tv", "phone")));
    }

    @Test
    public void pairKeyAgreesOnBothSides() throws IOException {
        KeyPair tv = Protocol.ephemeralKeyPair();
        KeyPair phone = Protocol.ephemeralKeyPair();
        byte[] pkTv = tv.getPublic().getEncoded();
        byte[] pkPhone = phone.getPublic().getEncoded();
        byte[] onPhone = Protocol.pairKey(Protocol.agree(phone.getPrivate(), pkTv), nonceP, nonceT, "tv", "phone",
                pkTv, pkPhone);
        byte[] onTv = Protocol.pairKey(Protocol.agree(tv.getPrivate(), pkPhone), nonceP, nonceT, "tv", "phone",
                pkTv, pkPhone);
        assertArrayEquals(onPhone, onTv);
        assertEquals(32, onTv.length);
    }

    @Test
    public void readShortUtfEnforcesLimit() throws IOException {
        ByteArrayOutputStream b = new ByteArrayOutputStream();
        DataOutputStream out = new DataOutputStream(b);
        out.writeUTF("Vardagsrum");
        out.writeUTF("x".repeat(65));
        DataInputStream in = new DataInputStream(new ByteArrayInputStream(b.toByteArray()));
        assertEquals("Vardagsrum", Protocol.readShortUtf(in, Protocol.MAX_ID));
        assertThrows(IOException.class, () -> Protocol.readShortUtf(in, Protocol.MAX_ID));
    }
}
