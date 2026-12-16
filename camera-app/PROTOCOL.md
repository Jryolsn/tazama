# Phone camera protocol (v3)

Phone (Tazama Link) listens on TCP, normally port 47800, and advertises `_tazamacam._tcp` with TXT `id` = phone id
and, while a typed pairing code is waiting, `pair=1`. Nothing in mDNS says whether the phone casts or streams; that
goes sealed to the paired TVs only (see Status). If 47800 is taken the phone uses another port, so the TV
takes the port from mDNS (it remembers the last one only as a fallback). The TV (Tazama `PhoneCameraActivity`)
connects. Big-endian, strings are Java `writeUTF`.

Version 3 (`TZC3`/`TZW3`) encrypts every message after the handshake and seals the wake, so the network sees
neither the picture nor what the phone does. Version 2 replaced v1 (`TZC1`/`TZW1`), which sent the TV key in plain
text during code pairing and used the same MAC in every direction. Each version rejects the others, so the TV app
and Tazama Link must come from the same release. The handshake MAC labels below still say `TZC2`.

## MAC
`MAC(key, label, f1, f2, ...)` = HMAC-SHA256 over the label and each field, each prefixed with its length as a
4-byte int (strings as UTF-8). The label names the role, so a MAC made for one role is never accepted in another:

| Label | Key | Fields |
| --- | --- | --- |
| `TZC2/tv-auth` | phone key | nonceP, nonceT, tvId, phoneId |
| `TZC2/phone-auth` | phone key | nonceT, nonceP, phoneId, tvId |
| `TZC2/pair-tv` | code (6 digits, UTF-8) | nonceP, nonceT, tvId, phoneId, pkTv |
| `TZC2/pair-phone` | code | nonceT, nonceP, phoneId, tvId, pkPhone, pkTv |
| `TZC2/pair-key` | ECDH secret | nonceP, nonceT, tvId, phoneId, pkTv, pkPhone |
| `TZC3/phone-to-tv` | phone key | nonceP, nonceT, tvId, phoneId (AES key, phone to TV) |
| `TZC3/tv-to-phone` | phone key | nonceP, nonceT, tvId, phoneId (AES key, TV to phone) |
| `TZW3/wake` | phone key | nonce, tvId, phoneId (AES key for the sealed wake) |

The phone key is either the TV key from the QR code
`tazamacam://pair?v=1&id=<tvId>&k=<base64url tvKey>&n=<tvName>` or, after code pairing, a key for that phone
only (`TZC2/pair-key`). The TV keeps both and tries the phone's own key first.

## Handshake
1. Phone: `"TZC3"`, nonceP[16], phoneId, phoneName.
   The TV drops the connection if phoneId is not the id it found in mDNS (or remembered) for that address.
2. TV: mode byte, nonceT[16], tvId, tvName, then
   - mode 1 (auth): `MAC(key, "TZC2/tv-auth", ...)`.
   - mode 2 (code): pkTv (short length + X.509 P-256 public key, ephemeral), `MAC(code, "TZC2/pair-tv", ...)`.
     The TV sends mode 2 only to a phone that advertises `pair=1`.
3. Phone: result byte (0 ok, 1 denied; denied closes the connection), then on ok:
   - mode 2 only: pkPhone (short length + X.509), `MAC(code, "TZC2/pair-phone", ...)`. Both sides derive the
     phone key from the ECDH secret. The phone stores it and drops the code.
   - `MAC(key, "TZC2/phone-auth", ...)`. The TV checks it before it shows any video or remembers the phone.

Code pairing rules on the phone: the code is valid for 3 minutes; after 3 wrong codes it is dropped and must be
typed again; a code never replaces a key the phone already has for that tvId (remove the TV first, or scan the QR
code, which may replace it).

Limits: ids at most 64 bytes, names 128, public keys 256. The whole handshake must finish within 5 seconds.
Each side handles at most 2 handshakes at a time with 4 waiting; further connections are closed at once.

Known limits:
- The code is 6 digits, so a MAC keyed with it can be brute-forced offline in well under a second. A device on the
  network that advertises `pair=1` while the TV shows the pairing screen, or that impersonates the TV towards a
  phone with a typed code, can therefore pair. The window is the pairing screen and the 3 minutes a code is valid.
  Closing it needs a PAKE (e.g. SPAKE2) or QR-only pairing. The QR code never crosses the network.
- The amount and timing of traffic still show that something is streamed, though not what.

## Encryption
After the handshake every message is one frame: `length int`, then AES-256-GCM of `type byte + payload` with a 16-byte
tag (`length` counts the tag). Each direction has its own key (`TZC3/phone-to-tv`, `TZC3/tv-to-phone`, from the key
the handshake proved and both nonces, so new per connection) and IV = 4 zero bytes + a 64-bit message counter that
starts at 0. A frame that fails to decrypt, or is bigger than the limit, closes the connection.

## Messages
Types and payloads, each sent as one encrypted frame. Unknown types are skipped.

TV to phone (at most 64 KiB):
- 1 SET: key, value. Keys: `facing` (back, front, next), `size` (WxH), `fps`, `bitrate`, `zoom` (in, out, ratio),
  `torch` (on, off, toggle), `exposure` (up, down, -2..2 EV), `rotation` (auto, 0, 90, 180, 270),
  `stabilization` (on, off), `focus` (auto, far).
- 2 START: open the camera and stream.
- 3 PING: empty. Sent every 3 seconds after START.

Phone to TV (VIDEO at most 4 MiB, others at most 64 KiB):
- 1 FORMAT: width int, height int (configure the decoder).
- 2 STATE: rotation int, facing, torch bool, hasTorch bool, zoom float, maxZoom float, exposure int, size, fps int.
- 3 VIDEO: flags byte (1 config, 2 key frame), ptsUs long, H.264 Annex B data. `length = 9 + len(data)`, so
  `length >= 9`.
- 4 ERROR: message.
- 5 SOURCE: `camera`, `screen` or `paused` (sent before the stream changes; `screen` streams use the same FORMAT/VIDEO
  messages, STATE has facing `screen`).
- 6 PONG: empty, the answer to PING.

Closing the socket stops the camera.

When the phone locks during a cast, Android stops the screen capture. The phone sends SOURCE `paused` and an ERROR
that says the phone is locked, keeps the connection and casts again (SOURCE `screen`) once the user unlocks and
allows a new cast.

Keepalive: the TV pings every 3 seconds and drops the connection after 8 seconds without any message, so a
paused phone (which sends nothing else) keeps its connection. Once a TV has pinged, the phone closes the
connection after 10 seconds without a ping and frees the camera. A TV that never pings (older versions) is not
timed out by the phone.

## Wake and status (phone to TV)
The TV (LinkWakeService) listens on TCP 47801 and advertises `_tazamatv._tcp`, service name `TazamaTV-<tvId>`.
TV sends `"TZW3"`, nonce[16]. The phone checks the magic and gives up on anything else, then sends phoneId (UTF,
at most 64 bytes) and a sealed view (short length + AES-256-GCM, key `MAC(key, "TZW3/wake", nonce, tvId, phoneId)`,
zero IV, 16-byte tag). The TV answers 0 if phoneId is paired and the view opens with one of its keys, otherwise 1.
Views:
- `full`: open Phone camera (which then connects to the phone as above).
- `home`: show the home page with the Phone widget when there is one, otherwise as `full`. The widget connects like
  Phone camera, only to a phone whose status is `screen`.
- `status:screen`, `status:camera`, `status:`: what the phone shows now (nothing for the last). No waking. The phone
  sends it to every paired TV when it changes and every minute while it is not empty; the TV forgets it after
  150 seconds. `camera` lasts 10 minutes after the TV leaves; a cast waiting for the phone to be unlocked is not live.
Same limits as the handshake (5 seconds, 2 at a time).
If the TV is asleep it turns the screen on first (HDMI-CEC then wakes the TV set). The phone tries the TV's last
known address before mDNS and retries both for up to 20 seconds, since a waking TV can be slow to answer.
