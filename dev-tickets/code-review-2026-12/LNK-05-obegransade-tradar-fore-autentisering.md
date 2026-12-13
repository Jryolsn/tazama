# LNK-05: En tråd per inkommande anslutning före autentisering – vem som helst på nätet kan tömma minnet i launchern och i Tazama Link

> Skapad: 2026-12-10
> Status: **DONE** (PR #36)
> Allvarlighet: **medium**
> Område: Tazama Link
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `android/app/src/main/java/com/leanbitlab/ltvL/LinkWakeService.java:102-116` (acceptLoop) och `:146-178` (handle)
3. `camera-app/app/src/main/java/com/jryolsn/tazama/camera/CameraService.java:230-249` (acceptLoop) och `:280-300` (handskakning)
4. `android/app/src/main/java/com/leanbitlab/ltvL/PhoneCameraActivity.java:456-475` (readLoop, 32 MiB-gräns)

**Nästa steg:** Ersätt `new Thread(() -> handle(s))` i `LinkWakeService.acceptLoop()` med en begränsad pool (t.ex. `ThreadPoolExecutor` med 2 trådar och kö 4, `DiscardPolicy` som stänger sockeln) och en total deadline per handskakning.

## Problem

Båda servrarna startar en ny plattformstråd för **varje** accepterad TCP-anslutning, innan något är autentiserat:

```java
while (running) {
    Socket s = server.accept();
    new Thread(() -> handle(s), "LinkWakeClient").start();   // LinkWakeService.java:109-111
}
```

`CameraService.java:240-243` gör samma sak. Timeouten är `setSoTimeout(5000)`, vilket gäller **per läsning**, inte
per handskakning. En klient som skickar en byte var 4:e sekund i `readUTF()` (upp till 65 535 byte) håller en tråd
i många timmar. Det finns ingen gräns för antal samtidiga anslutningar och ingen begränsning per IP.

Konsekvenser:
- **TV:n:** `LinkWakeService` saknar `android:process` och kör därför i launcherns process (Flutter-motorn,
  1,4 GB RAM-enheten). Varje tråd kostar ~1 MB virtuell stack + kernelresurser; några tusen öppna anslutningar
  från vilken värd som helst på LAN:et (eller en app på samma nät) ger `OutOfMemoryError: pthread_create`
  och kraschar launchern – hemskärmen startas om i loop så länge attacken pågår.
- **Telefonen:** samma sak för `CameraService` (port 47800), som dessutom genererar `SecureRandom` och skriver
  telefonens id och modellnamn till varje anslutning (informationsläcka i sig, men det är dokumenterat beteende).
- **TV:n som klient:** `PhoneCameraActivity.readLoop()` tillåter `len` upp till 32 MiB och allokerar
  `new byte[len]` för icke-video-meddelanden (`:472`) samt växer `buf` till 32 MiB för video (`:467`). Eftersom TV:n
  inte autentiserar telefonen (se LNK-02) kan en falsk `_tazamacam._tcp`-tjänst skicka några sådana paket och
  pressa launcherns heap. FORMAT/STATE/SOURCE/ERROR är alla under 1 KiB i praktiken.

Ingen av detta kräver nyckeln; det räcker att vara på samma nät. Gäller även gäst-Wi‑Fi utan klientisolering.

## Berörda filer

- `android/app/src/main/java/com/leanbitlab/ltvL/LinkWakeService.java:102-116,146-178` — väcknings-servern
- `camera-app/app/src/main/java/com/jryolsn/tazama/camera/CameraService.java:230-249,280-322` — kameraservern
- `android/app/src/main/java/com/leanbitlab/ltvL/PhoneCameraActivity.java:456-475` — längdgräns i TV:ns läsloop

## Så reproducerar du

1. Från en dator på samma nät (ersätt IP):
   ```sh
   python3 -c "import socket,time;s=[socket.create_connection(('192.168.1.50',47801)) for _ in range(3000)];time.sleep(600)"
   ```
2. Följ `adb logcat | grep -i -E 'pthread_create|OutOfMemory|FATAL'` och `adb shell ps -T -p $(pidof com.jryolsn.tazama) | wc -l`.
3. Förväntat i dag: trådantalet växer okontrollerat; vid tillräckligt många anslutningar kraschar processen
   (behöver verifieras på TV – exakt gräns beror på `ulimit`/minne).

## Åtgärd steg för steg

1. `LinkWakeService`: inför `ExecutorService handshakes = new ThreadPoolExecutor(1, 2, 30, SECONDS, new ArrayBlockingQueue<>(4), r -> new Thread(r, "LinkWakeClient"), (r, ex) -> {/* stäng sockeln */})`.
   Avvisade anslutningar stängs direkt. Stäng poolen i `onDestroy()`.
2. Lägg en total deadline per handskakning: spara `long deadline = now + 5000` och sätt
   `s.setSoTimeout((int) Math.max(1, deadline - now))` före varje läsning, eller schemalägg `s.close()` efter 5 s.
3. Begränsa `phoneId` i väckningen: läs längden själv (`readUnsignedShort`) och avvisa > 64 byte innan resten läses.
4. Samma pool/deadline i `CameraService.acceptLoop()`/`handle()`. Efter lyckad autentisering flyttas
   anslutningen till en egen läsartråd som i dag (högst en aktiv TV åt gången, så det är begränsat).
5. `PhoneCameraActivity.readLoop()`: separata gränser – video högst t.ex. 4 MiB (`len - 9`), övriga typer högst
   64 KiB (samma som telefonen tillämpar åt andra hållet, `CameraService.java:336`). Kontrollera även `len >= 9`
   för `P_VIDEO` explicit (i dag ger negativt `n` ett `IndexOutOfBoundsException` som råkar fångas).
6. Dokumentera gränserna i `camera-app/PROTOCOL.md`.

## Acceptanskriterier

- [ ] 3000 parallella tomma anslutningar mot 47801 och 47800 ger högst ett fåtal extra trådar och ingen krasch.
- [ ] En klient som droppar en byte var 4:e s kopplas ner efter högst ~5 s.
- [ ] Normal väckning och kameraanslutning fungerar som tidigare.
- [ ] TV:n avvisar icke-video-meddelanden > 64 KiB.

## Så testar vi

- [ ] Manuellt: python-skriptet ovan mot TV:n och telefonen, följ trådantal och logcat.
- [ ] Manuellt: väck TV:n från telefonen under pågående "attack" – ska fungera när poolen har lediga platser.
