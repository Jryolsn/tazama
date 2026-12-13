# CORE-03: Bakgrunden byggs om i onödan – videobakgrund startar om varje minut och vid varje inställningsändring

> Skapad: 2026-12-10
> Status: **DONE** (PR #35)
> Allvarlighet: **high**
> Område: Flutter-kärna
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `lib/providers/wallpaper_service.dart:105-137` (`_redditConfig`, `_onSettingsChanged`), `:228-236` (`_updateTimerState`), `:266-300` (`_updateWallpaper`)
3. `lib/flauncher.dart:175-192` (nyckel `ValueKey("background_video_${wallpaperRevision}")`), `lib/widgets/cached_blur_backdrop.dart:204,250`

**Nästa steg:** skriv ett enhetstest i `test/providers/wallpaper_service_test.dart` som räknar `wallpaperRevision` före/efter ett `notifyListeners()` från `SettingsService` som inte rör bakgrunden – det ska vara oförändrat (misslyckas idag).

## Problem

`wallpaperRevision` används som widget-nyckel för både bildbakgrunden och `WallpaperVideoBackground` (`flauncher.dart:180,188`) och som cache-nyckel i `CachedBlurBackdrop`. Varje ökning river alltså videospelaren/bilden och bygger om den suddiga bakgrunden. Två fel gör att den ökar hela tiden:

**A. Videobakgrund startar om varje minut.** I `_updateWallpaper` (rad 297):

```dart
if (_wallpaper != newWallpaper || videoFile != null || force) {
  _wallpaper = newWallpaper;
  _wallpaperRevision++;
  notifyListeners();
}
```

När en video är aktiv är villkoret alltid sant. Med tidsstyrd bakgrund på körs `_updateWallpaper()` av `Timer.periodic(1 min)` (rad 230), så `WallpaperVideoBackground` får ny nyckel, ny `VideoPlayerController` och spelas om från början varje minut (avkodning + minnestopp på en enhet med 1,4 GB). Dessutom körs 3-6 `existsSync()` på huvudtråden per anrop.

**B. Varje inställningsändring räknas som ändrad Reddit-konfiguration.** `_redditConfig` är en record som innehåller `_settingsService.redditSubreddits`, och `SharedPreferences.getStringList` returnerar en ny lista vid varje anrop. Records jämför `List` med identitet, så `_redditConfig != _lastRedditConfig` (rad 124) är alltid sant. Följd: varje `SettingsService.notifyListeners()` (vilken inställning som helst, inklusive `setUnsplashAuthor`/`setRedditWallpaperInfo` som bakgrundstjänsten själv skriver) ger `_updateWallpaper(force: true)` -> ny revision -> video/blur byggs om; och om Reddit är på startas `_redditTimer` om efter 3 s debounce, så intervallet nollställs.

Behöver verifieras på TV: hur synligt omstarten av videon är (svart blink / hopp till början).

## Berörda filer

- `lib/providers/wallpaper_service.dart:105-137` — konfig-record och lyssnare
- `lib/providers/wallpaper_service.dart:228-236` — minuttimer
- `lib/providers/wallpaper_service.dart:266-300` — `_updateWallpaper`
- `lib/flauncher.dart:175-192` — nycklar på bakgrundswidgets

## Så reproducerar du

1. Inställningar -> bakgrund: välj en videobakgrund och slå på tidsstyrd bakgrund.
2. Stå på hemskärmen i 2-3 minuter: videon börjar om från början varje minut.
3. Alternativt: ändra valfri orelaterad inställning (t.ex. accentfärg) och se att videon startar om.

## Åtgärd steg för steg

1. I `_updateWallpaper`: håll reda på aktiv videofil (`File? _activeVideo`) och öka revisionen bara när `videoFile?.path != _activeVideo?.path`, när bildleverantören ändras, eller när `force` är satt av något som faktiskt bytt fil (slideshow/Reddit/ny vald bild).
2. Ta bort `videoFile != null` ur villkoret.
3. Gör Reddit-konfigurationen jämförbar: lagra subreddits som `redditSubreddits.join('\n')` (sträng) i recorden, eller använd `listEquals` i en egen jämförelse.
4. Låt `_onSettingsChanged` bara anropa `_updateWallpaper(force: true)` när någon av bakgrundsrelaterade värden faktiskt ändrats.
5. Valfritt: cacha `existsSync()`-resultaten (filerna ändras bara via `_saveImageBytes`/väljarna), så minuttimern inte gör disk-I/O på huvudtråden.

## Acceptanskriterier

- [ ] Med videobakgrund + tidsstyrning ökar `wallpaperRevision` bara när dag/natt-filen faktiskt byts.
- [ ] Ändring av en inställning som inte rör bakgrunden ändrar inte `wallpaperRevision` och startar inte om `_redditTimer`.
- [ ] Byte av Reddit-subreddits/sortering ger fortfarande ny hämtning (efter debounce).

## Så testar vi

- [ ] Enhetstest: `SettingsService.notifyListeners()` utan bakgrundsändring -> oförändrad revision.
- [ ] Enhetstest: med videofil och tidsstyrning, anropa minuttick två gånger -> oförändrad revision.
- [ ] Manuellt på TV: videobakgrund + tidsstyrning, låt stå 5 min; videon ska loopa utan omstart. Ändra accentfärg; videon ska inte starta om.
