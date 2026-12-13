# UI-05: Skrivbordets "Blur"-stil kör levande BackdropFilter per widget varje frame

> Skapad: 2026-12-10
> Status: **DONE** (PR #46)
> Allvarlighet: **medium**
> Område: Flutter-UI
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `lib/desktop/desktop.dart:864-890` (`_WidgetFrame.build`, `BackdropFilter.grouped`), `:766-769` (`BackdropGroup`)
3. `lib/widgets/cached_blur_backdrop.dart:28-40` (projektets egen motivering till att undvika levande blur)

**Nästa steg:** profilera skrivbordet med stilen Blur och en kamerawidget i `--profile` på boreal och notera raster-tiden per frame.

## Problem

Widgetbakgrunden `DesktopWidgetBackground.blur` ritas som

```dart
BackdropFilter.grouped(
  filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
  child: ColoredBox(color: fill),
)
```

i varje widget-ram, inuti en `AnimatedScale` (fokus 1.03) och `ClipRRect`. En `BackdropFilter` cachas inte: rastret läser om och suddar bakgrunden i varje frame som ritas. `BackdropGroup` delar bara bakgrundsläsningen, inte blur-passet per widget. Det ritas nya frames hela tiden på skrivbordet:

- kamerawidgetar (`_Camera`, `desktop_widgets.dart:150-175`) visar levande video,
- videobakgrund (`flauncher.dart:174-180`),
- fokusanimationen (`AnimatedScale` + `AnimatedContainer` med `BoxShadow blurRadius 18`) vid varje D-pad-tryck.

Med upp till 8 widgetar på en sida blir det 8 blur-pass med sigma 12 per frame på en svag GPU (boreal), samtidigt som projektet redan har `CachedBlurBackdrop` just för att slippa detta (kommentaren i `cached_blur_backdrop.dart:28-36`). Risk: tappade frames och hackig D-pad-navigering när Blur är valt. Exakt kostnad behöver verifieras på TV.

## Berörda filer

- `lib/desktop/desktop.dart:840-905` — `_WidgetFrame`
- `lib/desktop/desktop.dart:766-769` — `BackdropGroup`
- `lib/widgets/cached_blur_backdrop.dart` — befintlig cachad blur (snapshot + blit)

## Så reproducerar du

1. Settings > Home screen: widgetbakgrund = Blur.
2. Lägg till 4–8 widgetar, minst en kamera, gärna videobakgrund.
3. `flutter run --profile`, öppna performance overlay, flytta fokus mellan widgetar: titta på raster-tråden.

## Åtgärd steg för steg

1. Byt `BackdropFilter.grouped` mot den cachade varianten: `CachedBlurBackdrop(sigma: 12, child: ColoredBox(color: fill))` (samma snapshot-teknik som taskbaren; `_BlurBlit` blittar rätt utsnitt baserat på skärmposition).
2. Kontrollera att `_BlurBlit` hanterar `AnimatedScale`/`SlideTransition` vid sidbyte (den räknar position via `localToGlobal`; under skalning blir utsnittet något förskjutet – acceptabelt eller lägg blur-lagret utanför `AnimatedScale`).
3. För videobakgrund returnerar `CachedBlurBackdrop.buildLiveBlur` ingen blur alls – bestäm om Blur då ska falla tillbaka till Glass-färgen (rimligast på svag GPU).
4. Överväg att ta bort `boxShadow` med `blurRadius 18` på fokus eller ersätta med en billigare ring (se `settings_theme.dart:9` som redan undviker skuggor).

## Acceptanskriterier

- [ ] Ingen `BackdropFilter` i trädet för skrivbordswidgetar när en statisk bakgrund används.
- [ ] Blur-stilen ser i princip likadan ut som i dag.
- [ ] Raster-tiden per frame på boreal med 8 widgetar och Blur är jämförbar med Glass.

## Så testar vi

- [ ] Widgettest: pumpa `Desktop` med `widgetBackground = blur` och verifiera `find.byType(BackdropFilter)` = 0.
- [ ] Manuellt på boreal: performance overlay före/efter, D-pad över alla widgetar.
