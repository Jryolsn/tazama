# LNK-06: Livscykel-kantfall i Link-servrarna – läckt port/NSD-registrering, ingen omstart efter nätfel, fel socket stängs

> Skapad: 2026-12-10
> Status: **DONE** (PR #48, ej testad på enheter)
> Allvarlighet: **low**
> Område: Tazama Link
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `android/app/src/main/java/com/leanbitlab/ltvL/LinkWakeService.java:79-91,102-116`
3. `camera-app/app/src/main/java/com/jryolsn/tazama/camera/CameraService.java:150-184,230-249,404-428`
4. `android/app/src/main/java/com/leanbitlab/ltvL/PhoneCameraActivity.java:172-185,516-531`

**Nästa steg:** Skapa och bind `ServerSocket` i `onCreate()` (på en bakgrundstråd men innan `running` släpps), så att `onDestroy()` alltid har en referens att stänga.

## Problem

Fem mindre fel i samma område, alla verifierade i koden men sällsynta i praktiken:

1. **`server` skapas i accept-tråden** (`CameraService.java:232`, `LinkWakeService.java:104`) och fältet är inte
   `volatile`. Om tjänsten förstörs innan tråden hunnit binda (t.ex. användaren trycker "Turn off" direkt efter
   start) ser `onDestroy()` `server == null`. Tråden binder sedan porten, registrerar NSD
   (`registerNsd` / `register()`) och blockerar i `accept()` för alltid: port 47800/47801 hålls kvar, en
   "spök"-tjänst annonseras via mDNS, och nästa `CameraService`-instans i samma process faller tillbaka till
   `bind(0)` (`CameraService.java:235-237`) med slumpad port, vilket gör TV:ns sparade `last_port` inaktuell.
2. **`LinkWakeService` registrerar NSD efter `onDestroy()`.** Väntan `while (running && tv_id == null) Thread.sleep(2000)`
   (`:107`) avslutas när `running` blir false, men `register()` (`:108`) körs ändå. `nsd`/`registration` skrivs
   från bakgrundstråden och läses i `onDestroy()` utan synkronisering.
3. **Ingen omstart efter nätfel.** Kastar `bind()`/`accept()` ett `IOException` loggas det bara
   (`LinkWakeService.java:113-115`; `CameraService.java:244-248` visar "Network error: …"). Tjänsten fortsätter
   som förgrundstjänst utan lyssnare tills processen startas om – telefonen kan inte väcka TV:n och TV:n kan inte
   ansluta, utan att något syns för användaren på TV:n.
4. **`PhoneCameraActivity.sendRaw()` stänger fel socket** vid skrivfel: `closeQuietly(socket)` (`:529`) läser
   fältet vid felets tidpunkt. En köad skrivning från en tidigare session som misslyckas kan stänga den *nya*
   sessionens socket. Dessutom stänger `onStop()` bara `socket` (`:176-177`), som sätts först efter handskakningen
   (`:427`); lämnar man vyn mitt i handskakningen skickas ändå `T_SET`/`T_START` och telefonen startar kameran
   en kort stund.
5. **Förgrundstypen sänks aldrig efter cast.** `startCast()` uppgraderar till
   `FOREGROUND_SERVICE_TYPE_CAMERA | FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION` (`CameraService.java:409-410`),
   men `endCast()`/`showCamera()` anropar aldrig `startForeground(..., TYPE_CAMERA)` igen, så tjänsten deklarerar
   mediaProjection utan aktiv projektion resten av livstiden.

## Berörda filer

- `android/app/src/main/java/com/leanbitlab/ltvL/LinkWakeService.java:79-91,102-116` — onDestroy/acceptLoop
- `camera-app/app/src/main/java/com/jryolsn/tazama/camera/CameraService.java:150-184,230-249,404-450` — onDestroy/acceptLoop/cast
- `android/app/src/main/java/com/leanbitlab/ltvL/PhoneCameraActivity.java:172-185,396-453,516-531` — onStop/session/sendRaw

## Så reproducerar du

1. (1) Tryck "Turn off" i Tazama Link-notisen inom ~50 ms efter att tjänsten startat (svårt manuellt; enklast
   med en debug-knapp eller `adb shell am startservice -a …STOP` direkt efter start). `adb shell ss -ltn | grep 4780`
   visar porten kvar.
2. (3) Starta TV:n med Wi‑Fi avslaget så att något går fel vid bind, eller döda nätet under `accept()`;
   `adb shell ss -ltn | grep 47801` visar ingen lyssnare fast notisen "Tazama Link – Ready for your phone" finns.
   Behöver verifieras på TV (wildcard-socket överlever normalt nätbyte).

## Åtgärd steg för steg

1. Båda tjänsterna: gör `server`, `nsd`, `registration` `volatile` (eller skydda med `synchronized`). I acceptLoop,
   kontrollera `running` direkt efter `bind()` och efter väntan på `tv_id`; om `!running`, stäng sockeln och
   returnera utan att registrera NSD. I `onDestroy()`, avbryt även tråden (`acceptThread.interrupt()`).
2. Nätfel: kör acceptLoop i en yttre `while (running)` med backoff (2 s → 30 s) som stänger gammal socket,
   avregistrerar NSD och binder om.
3. `PhoneCameraActivity.sendRaw()`: fånga sessionens socket i lambdan (skicka in `Socket s` tillsammans med `o`, eller
   spara paret i ett objekt) och stäng just den. Spara handskakningssockeln i ett `volatile Socket pending` som
   `onStop()` också stänger, och kontrollera `running` innan `T_SET`/`T_START` skickas.
4. `endCast()`/`showCamera()`: anropa `startForeground(1, notification(...), ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA)`
   när projektionen släppts (på huvudtråden via `new Handler(Looper.getMainLooper())` om det krävs).

## Acceptanskriterier

- [ ] "Turn off" direkt efter start lämnar ingen port eller mDNS-tjänst kvar.
- [ ] Efter ett bind-/accept-fel lyssnar tjänsten igen inom 30 s.
- [ ] Ett skrivfel i en gammal session påverkar aldrig en ny session.
- [ ] Efter avslutad cast är förgrundstypen bara `camera` (`adb shell dumpsys activity services com.jryolsn.tazama.camera`).

## Så testar vi

- [ ] Manuellt: punkterna ovan med `adb shell ss -ltn` och `dumpsys activity services`.
- [ ] Manuellt: öppna Phone camera och tryck Back inom 1 s upprepade gånger – telefonens kamera ska inte tändas.
