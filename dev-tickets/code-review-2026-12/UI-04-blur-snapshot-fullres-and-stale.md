# UI-04: Taskbarens blur-snapshot avkodar bakgrunden i full upplösning och kan fastna på gammal bakgrund

> Skapad: 2026-12-10
> Status: **DONE** (PR #35)
> Allvarlighet: **medium**
> Område: Flutter-UI
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `lib/widgets/cached_blur_backdrop.dart:158-230` (`_build`, `_resolveImage`), `:233-260` (stale-kontrollen i `build`)
3. Jämför med `lib/flauncher.dart:185-188` där själva bakgrunden visas via `ResizeImage(..., height: screen*dpr)`

**Nästa steg:** i `_build`, läs in `ResizeImage(provider, width: pxWidth, height: pxHeight, policy: ResizeImagePolicy.fit)` i stället för `provider` direkt.

## Problem

**1. Dubbel avkodning i full upplösning.** `CachedBlurBackdrop` (används av taskbaren, `lib/desktop/taskbar.dart:233`) bygger en suddig snapshot på max 960x540 px, men källbilden hämtas med

```dart
final provider = customImageProvider ?? service.wallpaper;   // FileImage(...)
source = await _resolveImage(provider);                        // ImageConfiguration() utan storlek
```

`service.wallpaper` är en ren `FileImage` (`lib/providers/wallpaper_service.dart:278-292`). Bakgrunden själv visas via `ResizeImage` (annan cache-nyckel), så samma fil avkodas en gång till – i originalstorlek. Ett 12 MP-foto (slideshow, Reddit, egen bild) blir ~48 MB RGBA bara för att skalas ner till 960x540, och bilden ligger kvar i `ImageCache` tills den trängs ut. På boreal (1,4 GB RAM) är det en onödig topp vid varje bakgrundsbyte (slideshow byter regelbundet).

**2. Race: revisionen läses efter `await`.** `_build` fångar `provider` i början men sätter `_builtRevision = service.wallpaperRevision` (och `_builtGradientId`, `_builtSigma`, `_builtCustomKey`) i `setState` *efter* avkodningen. Byts bakgrunden medan en build pågår ignoreras den nya begäran (`if (_building) return;`), och när den gamla builden blir klar markeras den som byggd för den *nya* revisionen. `stale` blir då false och taskbaren visar blur av den gamla bakgrunden tills nästa byte.

**3. Fel ger ändlöst nytt försök.** Om `_resolveImage` misslyckas (fil borttagen) kastar `_build`, inget sätts, och varje ombyggnad schemalägger ett nytt försök. Inte en frame-loop, men onödigt arbete vid varje rebuild.

## Berörda filer

- `lib/widgets/cached_blur_backdrop.dart:158-230` — snapshot-bygget
- `lib/widgets/cached_blur_backdrop.dart:241-255` — stale-logiken
- `lib/desktop/taskbar.dart:233` — enda användaren

## Så reproducerar du

1. Sätt en stor egen bakgrundsbild (t.ex. 4000x3000 foto) eller slideshow med korta intervall.
2. Kör `flutter run --profile` och titta på minnet i DevTools (Memory/Images) vid bakgrundsbyte: två avkodningar av samma fil, en i full storlek.
3. Race: byt bakgrund två gånger snabbt (eller låt slideshow byta medan en stor bild avkodas) – taskbarens blur kan visa förra bilden (behöver verifieras på TV).

## Åtgärd steg för steg

1. I `_build`: fånga `final revision = service.wallpaperRevision; final gradientId = ...; final builtSigma = sigma; final key = customImageKey;` **före** första `await` och använd de fångade värdena i `setState`.
2. Läs in källan som `ResizeImage(provider, width: pxWidth, height: pxHeight, policy: ResizeImagePolicy.fit)` (bakgrunden ritas med `BoxFit.cover`, så välj `fit` eller beräkna den mindre sidan så att cover-beskärningen fortfarande har tillräckligt med pixlar; 960x540 räcker för en blur med sigma 5).
3. Efter en avslutad build: om `service.wallpaperRevision != revision` (eller annat ändrats), schemalägg en ny build direkt i stället för att vänta på nästa rebuild.
4. Fånga fel från `_resolveImage` och spara t.ex. `_failedRevision = revision` så att samma revision inte provas om vid varje rebuild; fall tillbaka till gradienten.

## Acceptanskriterier

- [ ] Källbilden till blur avkodas aldrig större än ca 960x540.
- [ ] Byte av bakgrund under pågående build ger till slut blur av den nya bakgrunden.
- [ ] En saknad bakgrundsfil ger inte upprepade avkodningsförsök.

## Så testar vi

- [ ] Widgettest: falsk `WallpaperService` som byter `wallpaperRevision` medan en `Completer`-styrd `ImageProvider` laddar; verifiera att en andra build körs och att slutlig `_builtRevision` motsvarar den nya.
- [ ] Manuellt på boreal: stor bakgrundsbild, profilera minne vid byte före/efter.
