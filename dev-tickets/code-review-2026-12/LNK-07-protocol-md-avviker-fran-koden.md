# LNK-07: PROTOCOL.md avviker från koden och en gammal scrcpy-kommentar ligger kvar i manifestet

> Skapad: 2026-12-10
> Status: **DONE** (PR #36)
> Allvarlighet: **low**
> Område: Tazama Link
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `camera-app/PROTOCOL.md` (hela, 39 rader)
3. `camera-app/app/src/main/java/com/jryolsn/tazama/camera/Protocol.java:19-29`
4. `android/app/src/main/AndroidManifest.xml:128`

**Nästa steg:** Uppdatera `camera-app/PROTOCOL.md` med punkterna nedan (ren dokumentationsändring, ingen kod behöver ändras för punkt 1–4).

## Problem

`PROTOCOL.md` är det enda kontraktet mellan två appar som släpps separat, men stämmer inte helt med koden:

1. **`T_PING = 3`** finns i `Protocol.java:22` men varken dokumenteras eller används på någon sida. Antingen tas
   den bort eller specificeras (se LNK-04, som föreslår keepalive).
2. **Längdgränser saknas.** Telefonen avvisar TV→telefon-meddelanden > 65 536 byte och kopplar ner
   (`CameraService.java:336`); TV:n avvisar telefon→TV > 32 MiB (`PhoneCameraActivity.java:462`). En framtida
   SET med lång payload, eller en implementation på annan plattform, vet inte om detta.
3. **`length` för VIDEO** inkluderar flaggbyte + pts (`size + 9`, `CameraService.java:542`). Dokumentet säger bara
   "type byte, length int, payload" och "flags byte, ptsUs long, data", vilket är rätt men lätt att missförstå;
   skriv explicit att `length = 9 + len(data)` och att `length >= 9`.
4. **Port:** dokumentet säger att telefonen lyssnar på 47800, men `CameraService.acceptLoop()` faller tillbaka
   till en slumpad port om 47800 är upptagen (`CameraService.java:235-237`). TV:n hittar den via mDNS men sparar
   `last_port`; dokumentera att porten ska tas från mDNS.
5. **Väckning:** dokumentet säger inte att telefonen ska verifiera `"TZW1"`; i dag gör den inte det
   (`TvWaker.java`, se LNK-02). Dokumentera kravet när LNK-02 åtgärdas.
6. **Manifestkommentar:** `android/app/src/main/AndroidManifest.xml:128` säger
   "streams a phone's camera over adb (scrcpy server)", vilket är en kvarleva – vyn använder i dag Tazama Link över
   TCP/mDNS. Vilseledande för nästa session som letar efter adb-kod.

## Berörda filer

- `camera-app/PROTOCOL.md` — protokollbeskrivning
- `camera-app/app/src/main/java/com/jryolsn/tazama/camera/Protocol.java:22` — oanvänd `T_PING`
- `camera-app/app/src/main/java/com/jryolsn/tazama/camera/CameraService.java:235-237,336,542` — port-fallback, gräns, VIDEO-längd
- `android/app/src/main/java/com/leanbitlab/ltvL/PhoneCameraActivity.java:462` — TV:ns gräns
- `android/app/src/main/AndroidManifest.xml:128` — inaktuell kommentar

## Så reproducerar du

1. Jämför `PROTOCOL.md` rad för rad med `Protocol.java`, `CameraService.handle()`/`Connection` och
   `PhoneCameraActivity.session()`/`readLoop()`.

## Åtgärd steg för steg

1. `PROTOCOL.md`, avsnitt Messages: lägg till en rad om maxlängder (TV→telefon ≤ 64 KiB; telefon→TV: video ≤ X,
   övriga ≤ 64 KiB – samordna med LNK-05) och att för långa meddelanden stänger anslutningen.
2. Beskriv `VIDEO`: `length = 9 + data.length`.
3. Lägg `T_PING` (och ev. `P_PONG`) under respektive riktning, eller ta bort konstanten om LNK-04 löses på annat sätt.
4. Under rubriken: "Porten är normalt 47800 men kan vara en annan; använd porten från mDNS."
5. Ändra manifestkommentaren till t.ex. `<!-- Phone camera: shows the Tazama Link phone app's camera/screen over the LAN (camera-app/PROTOCOL.md). Own tile in the TV's app list. -->`.

## Acceptanskriterier

- [ ] Varje konstant i `Protocol.java` finns beskriven i `PROTOCOL.md` (eller är borttagen).
- [ ] Längdgränser och port-fallback är dokumenterade.
- [ ] Ingen kvarvarande scrcpy/adb-referens för Phone camera i manifestet.

## Så testar vi

- [ ] Granskning: läs `PROTOCOL.md` och jämför mot koden enligt listan ovan.
- [ ] Bygg TV-appen (`./gradlew :app:assembleDebug` i `android/`) – endast en kommentar ändras, ska inte påverka.

## Utfall

2026-12-12, PR #36: `T_PING` togs bort i stället för att dokumenteras.
