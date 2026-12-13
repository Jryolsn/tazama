# AND-05: Metodkanalen gör tung I/O och bildkodning på huvudtråden (ANR-risk)

> Skapad: 2026-12-10
> Status: **DONE** (PR #46)
> Allvarlighet: **medium**
> Område: TV-app native
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `android/app/src/main/java/com/leanbitlab/ltvL/MainActivity.java:126-269` (hela `setMethodCallHandler`), `:299-383` (`getApplications`), `:949-979` (`loadContentUriImage`), `:1019-1132` (MediaStore)

**Nästa steg:** Inför en delad `ExecutorService` i `MainActivity` och flytta `getApplications`, `getApplicationBanner`, `getApplicationIcon`, `getWatchNextItems`, `loadContentUriImage` och MediaStore-anropen dit.

## Problem

Flutters `MethodChannel`-hanterare körs på Android-huvudtråden. Följande anrop gör blockerande arbete där:

- `getApplications` (rad 299-383): skapar en ny `newFixedThreadPool(4)` vid varje anrop och **väntar** sedan på huvudtråden med `completionService.take()` tills alla appars ikoner/banners har ritats och komprimerats (`buildAppMap`). Parallelliseringen hjälper inte UI:t – huvudtråden står still under hela insamlingen (sekunder på "boreal" med många appar). Om `queryIntentActivities` kastar blir `tvActivitiesInfo`/`nonTvActivitiesInfo` `null` och rad 326 ger NPE.
- `getApplicationBanner`/`getApplicationIcon` (rad 405-444): rita drawable + PNG-komprimering per anrop, på huvudtråden.
- `getWatchNextItems` (rad 764-872): ContentProvider-fråga mot TvProvider (cross-process) på huvudtråden.
- `loadContentUriImage` (rad 949-979): läser en godtycklig `content://`- eller `file://`-URI **utan storleksgräns** in i en `ByteArrayOutputStream` på huvudtråden. URI:n kommer bl.a. från Watch Next-raders `poster_art_uri` (data från andra appar) och användarvalda bakgrundsbilder; en stor fil ger både ANR och OOM på 1,4 GB-enheten.
- `getMediaStoreImages`/`Videos`/`VideoThumbnail` (rad 1019-1132): MediaStore-frågor och `ThumbnailUtils.createVideoThumbnail` (avkodar video) på huvudtråden.

Under tiden fryser Flutter-plattformstråden: fjärrkontrolltryck hanteras inte, och Android visar ANR efter 5 s.

## Berörda filer

- `android/app/src/main/java/com/leanbitlab/ltvL/MainActivity.java:126-269` — dispatch
- `android/app/src/main/java/com/leanbitlab/ltvL/MainActivity.java:299-444` — appar, ikoner, banners
- `android/app/src/main/java/com/leanbitlab/ltvL/MainActivity.java:764-872, 949-979, 1019-1132` — Watch Next, bilder, media

## Så reproducerar du

1. Test-TV med 40+ appar installerade. Kör `adb shell am force-stop com.jryolsn.tazama` och starta Tazama.
2. Mät med `adb logcat | grep -E "Choreographer|Skipped"`: "Skipped N frames" vid start och när Watch Next-raden laddas.
3. Välj en mycket stor bild (>50 MB) som bakgrund via dokumentväljaren: UI fryser (behöver verifieras på TV).

## Åtgärd steg för steg

1. Lägg till `private final ExecutorService io = Executors.newFixedThreadPool(2);` och `private final Handler main = new Handler(Looper.getMainLooper());` i `MainActivity`; stäng `io` i `onDestroy`.
2. Hjälpmetod: `private void async(MethodChannel.Result r, java.util.concurrent.Callable<Object> work)` som kör `work` på `io` och svarar med `main.post(() -> r.success(value))` resp. `r.error("native", e.toString(), null)`.
3. Använd `async` för `getApplications`, `getApplicationBanner`, `getApplicationIcon`, `getWatchNextItems`, `loadContentUriImage`, `getMediaStoreImages`, `getMediaStoreVideos`, `getMediaStoreVideoThumbnail`.
4. I `getApplications`: återanvänd `io` (eller en egen pool som skapas en gång) i stället för `newFixedThreadPool(4)` per anrop; hantera `null` från de två första jobben (tom lista).
5. I `loadContentUriImage`: avvisa `file://`-schemat, sätt ett tak (t.ex. 20 MB) och avbryt läsningen över taket; returnera `new byte[0]`.
6. Kontrollera att Dart-sidan (`lib/flauncher_channel.dart`) redan `await`:ar svaren – inga Dart-ändringar ska behövas.

## Acceptanskriterier

- [ ] Inga av de listade anropen kör ContentResolver-, PackageManager-ritning eller fil-I/O på huvudtråden.
- [ ] `getApplications` skapar ingen ny trådpool per anrop.
- [ ] `loadContentUriImage` läser max taket och vägrar `file://`.
- [ ] Inga "Skipped frames"-varningar > 30 vid kallstart på "boreal" orsakade av dessa anrop.

## Så testar vi

- [ ] Manuellt på test-TV:n: kallstart, öppna Watch Next, byt bakgrund, öppna mediaväljaren – inget frys, alla bilder visas.
- [ ] `adb shell am start -W` före/efter för att jämföra uppstartstid.
- [ ] Avinstallera en app medan apphämtningen pågår – ingen krasch.
