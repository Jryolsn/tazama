# CORE-05: Unsplash/Reddit-bildspel saknar timeout, kan köra överlappande hämtningar och laddar originalbilder i RAM

> Skapad: 2026-12-10
> Status: **DONE** (PR #50, kontrollera på TV)
> Allvarlighet: **medium**
> Område: Flutter-kärna
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `lib/providers/unsplash_slideshow.dart:89-122` (`next`)
3. `lib/providers/reddit_slideshow.dart:296-310` (token), `:450-520` (listning), `:560-590` (bildnedladdning), `:60-110` (val av `imageUrl`)
4. `lib/providers/wallpaper_service.dart:172-226` (`_updateSlideshowState`, `_advanceSlideshow`, `_updateRedditState`, `advanceRedditWallpaper`)

**Nästa steg:** lägg en gemensam `const _httpTimeout = Duration(seconds: 15)` och `.timeout(_httpTimeout)` på varje `_client.get/post` i båda bildspelsklasserna.

## Problem

1. **Inga timeouts.** Alla anrop i `UnsplashSlideshow.next` (rad 94, 105, 116) och `RedditSlideshow` (rad 299, 452, 470, 478, 500, 573) använder `package:http` utan `.timeout`. `http.Client` har ingen svarstimeout; en hängande TCP-anslutning (vanligt efter Wi-Fi-byte eller när TV:n vaknar från standby) gör att `Future` aldrig avslutas. Jämför `apps_service.dart:620,630` och `watch_next_service.dart:251` som har timeout.
2. **Överlappande hämtningar.** `_slideshowTimer`/`_redditTimer` är `Timer.periodic` som anropar `_advanceSlideshow()`/`advanceRedditWallpaper()` utan någon "pågår redan"-flagga. Dessutom anropar `_updateRedditState` (vid varje konfig-"ändring", se CORE-03) `advanceRedditWallpaper()` direkt. Hänger en hämtning startar nästa tick en till; flera kan ladda ner samtidigt och den som blir klar sist vinner.
3. **Originalbilder i minnet.** Reddit väljer `url_overridden_by_dest` (originalfilen, ofta 5-20 MB för wallpaper-subreddits) före `preview` (rad 85-89). Hela svaret hålls som `bodyBytes` och skrivs sedan med `writeAsBytes` – två kopior i Dart-heapen på en enhet med 1,4 GB. Ingen storleksgräns. Unsplash begär `w=1920&h=1080` och är OK.
4. Beroende av punkt 2: `lastModifiedSync()` (rad 178, 209) är synkron disk-I/O på huvudtråden (litet, men onödigt).

## Berörda filer

- `lib/providers/unsplash_slideshow.dart:89-122`
- `lib/providers/reddit_slideshow.dart:60-110, 296-310, 440-590`
- `lib/providers/wallpaper_service.dart:172-226`

## Så reproducerar du

1. Slå på Reddit-bakgrund med en subreddit som r/wallpaper.
2. Blockera trafiken mitt i en nedladdning (t.ex. dra ur routerns WAN, men behåll Wi-Fi) så att anslutningen hänger utan RST.
3. Bakgrunden byts aldrig mer förrän appen startas om; med kort intervall kan flera hängande anrop ackumuleras (syns i `adb shell dumpsys meminfo com.jryolsn.tazama`). Behöver verifieras på TV.

## Åtgärd steg för steg

1. Lägg `.timeout(const Duration(seconds: 15))` på metadata/listning/token-anrop och `.timeout(const Duration(seconds: 45))` på bildnedladdningar. `TimeoutException` fångas redan av befintliga `catch`.
2. I `WallpaperService`: lägg till `bool _slideshowBusy` och `bool _redditBusy`; returnera direkt i `_advanceSlideshow`/`advanceRedditWallpaper` om flaggan är satt, sätt/återställ i `try/finally`.
3. I Reddit: föredra största `preview.images[0].resolutions` med bredd <= 1920 (eller `source` om den är <= 2560 bred) framför `url_overridden_by_dest`; behåll direkt-URL som reserv.
4. Använd `_client.send(http.Request(...))` och strömma till `.part`-filen med en maxgräns (t.ex. 15 MB, avbryt och radera filen om den överskrids) i stället för `bodyBytes` + `writeAsBytes`.
5. Ersätt `lastModifiedSync()` med `await file.lastModified()` (metoderna kan bli `async`).

## Acceptanskriterier

- [ ] Inget nätanrop i bildspelen kan vänta längre än timeouten.
- [ ] Högst en hämtning per bildspel pågår åt gången.
- [ ] Reddit-bilder som sparas är normalt <= 2560 px breda; nedladdning avbryts över storleksgränsen.

## Så testar vi

- [ ] Enhetstest med `MockClient` som aldrig svarar (`Completer().future`) och `fakeAsync`: `next()` returnerar `null` efter timeouten.
- [ ] Enhetstest: två snabba anrop till `advanceRedditWallpaper()` ger bara ett nätanrop.
- [ ] Enhetstest för `RedditWallpaper`-parsning: preview-upplösning väljs före originalfil.
- [ ] Manuellt på TV: Reddit-bakgrund med 15 min intervall över natten; kontrollera att den fortsätter byta och att minnet är stabilt.
