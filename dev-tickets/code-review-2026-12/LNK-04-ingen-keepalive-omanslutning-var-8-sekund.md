# LNK-04: Ingen keepalive – TV:n återansluter var 8:e sekund när telefonen är pausad, och telefonen märker inte en försvunnen TV

> Skapad: 2026-12-10
> Status: **DONE** (PR #48, ej testad på enheter)
> Allvarlighet: **medium**
> Område: Tazama Link
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `android/app/src/main/java/com/leanbitlab/ltvL/PhoneCameraActivity.java:426` (`setSoTimeout(8000)`), `:439-441`, `:368-376`
3. `camera-app/app/src/main/java/com/jryolsn/tazama/camera/CameraService.java:322` (`setSoTimeout(0)`), `:328`, `:333-353`, `:388-392`
4. `camera-app/app/src/main/java/com/jryolsn/tazama/camera/Protocol.java:22` (`T_PING = 3`, oanvänd)

**Nästa steg:** Bestäm keepalive-formatet (förslag: TV skickar `T_PING` var 3:e s, telefonen svarar med `P_PING`/tom STATE) och skriv in det i `camera-app/PROTOCOL.md`.

## Problem

Det finns ingen keepalive i protokollet, trots att `Protocol.T_PING = 3` är definierad (används inte någonstans,
varken på telefonen eller TV:n och står inte i `PROTOCOL.md`).

**A. TV:n river anslutningen när telefonen är tyst.** TV:n läser med `s.setSoTimeout(8000)`
(`PhoneCameraActivity.java:426`). När telefonen är pausad (`applySource()` skickar bara `SOURCE paused` en gång,
`CameraService.java:388-392`), efter `endCast()` (som sätter `paused = true`), eller när kameran inte kan öppnas
(bara ett `P_ERROR`), skickar telefonen ingenting mer. Efter 8 s kastar `readLoop` `SocketTimeoutException`,
`session()` returnerar `ENDED`, och `connectLoop` återansluter efter 300 ms (`:368-376`). Resultat var ~8 s:
- TV:n visar växelvis "Starting the camera on …" och "Streaming is stopped on the phone".
- Telefonen går igenom full handskakning, tar/släpper wake lock + Wi‑Fi-lås och uppdaterar notisen
  ("Ready for the TV" → "Connected to …" → "Paused…") – ett notis-flimmer och onödig batteriförbrukning.

**B. Telefonen upptäcker inte en TV som försvunnit.** Efter handskakningen sätts `socket.setSoTimeout(0)`
(`CameraService.java:322`) och läsartråden blockerar för alltid i `readUnsignedByte()`. Om TV:n försvinner utan
FIN/RST (strömavbrott, Wi‑Fi tappat, TV:n somnar hårt) fortsätter kameran att koda tills TCP:s egen
omsändningsgräns slår till (Linux `tcp_retries2`, ~15 min); när sändbufferten är full blockerar `Connection.video()`
för alltid i `out.write`. Under tiden håller telefonen `PARTIAL_WAKE_LOCK` (upp till 6 h, `:328`) och
`WIFI_MODE_FULL_LOW_LATENCY`, kameran är på (integritetsindikatorn lyser) och statusen säger "Connected to …".

## Berörda filer

- `android/app/src/main/java/com/leanbitlab/ltvL/PhoneCameraActivity.java:368-376,426,456-500` — återanslutning och läsloop
- `camera-app/app/src/main/java/com/jryolsn/tazama/camera/CameraService.java:322-353,374-406` — telefonens läsloop och källval
- `camera-app/app/src/main/java/com/jryolsn/tazama/camera/Protocol.java:22` — oanvänd `T_PING`
- `camera-app/PROTOCOL.md` — saknar keepalive

## Så reproducerar du

1. Starta Phone camera på TV:n så bilden syns.
2. Tryck "Stop camera" i telefonens notis (ACTION_PAUSE).
3. Titta på TV:n och telefonens notis i 30 s: statusen växlar var ~8 s, `adb logcat -s PhoneCamera` visar
   `session …: java.net.SocketTimeoutException` följt av ny session.
4. För B: streama, dra ur TV:ns ström. Telefonens notis står kvar på "Connected to …" i många minuter.

## Åtgärd steg för steg

1. Protokoll: dokumentera `T_PING` (TV→telefon, tom payload) och lägg till ett svar `P_PONG = 6` (telefon→TV, tom
   payload) i `PROTOCOL.md` och `Protocol.java`. Gamla TV-versioner hoppar över okända typer (redan dokumenterat).
2. TV (`PhoneCameraActivity.session()`): efter `T_START`, schemalägg `sendRaw(T_PING, new byte[0])` var 3:e sekund
   (t.ex. `ScheduledExecutorService` eller en `ui.postDelayed`-loop som avbryts i `finally`/`onStop`).
   I `readLoop` behandla `P_PONG` som en no-op (det räcker att läsningen inte tajmar ut).
3. Telefon (`CameraService.handle()`): sätt `socket.setSoTimeout(10_000)` i stället för `0`; svara på `T_PING`
   med `conn` → `send(P_PONG, new byte[0])` (lägg en metod på `Connection`). En `SocketTimeoutException` ska
   behandlas som att TV:n försvunnit (befintlig `finally` städar).
4. Kompatibilitet: en ny telefon mot gammal TV får inga pingar → 10 s timeout river anslutningen när det är
   tyst. Antingen: aktivera timeouten först efter att första `T_PING` tagits emot, eller acceptera att gammal TV
   uppgraderas samtidigt (båda apparna versioneras ihop i `STATUS.md`).
5. Överväg att låta TV:n stanna i `readLoop` när den fått `SOURCE paused` (ingen ny `T_START` behövs).

## Acceptanskriterier

- [ ] Pausad telefon: TV:n behåller samma anslutning i minst 5 min utan återanslutning eller statusflimmer.
- [ ] TV:n strömlös: telefonen släpper kameran, wake lock och Wi‑Fi-lås inom ~15 s och visar "Ready for the TV".
- [ ] `PROTOCOL.md` beskriver keepalive och `Protocol.java` matchar.

## Så testar vi

- [ ] Manuellt på test-TV:n: stegen ovan, med `adb logcat` på båda enheterna.
- [ ] Manuellt: `adb shell dumpsys power | grep TazamaCamera` på telefonen före/efter att TV:n dragits ur.
