# UI-09: Död kod och Arc-rester i UI (AppCard-highlight, CachedBlurLayer, fasta inställningar)

> Skapad: 2026-12-10
> Status: **DONE** (PR #49)
> Allvarlighet: **low**
> Område: Flutter-UI
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `lib/widgets/app_card.dart:97-121`, `:181-195`, `:271-280`, `:403-460`
3. `lib/widgets/cached_blur_backdrop.dart:41-84` (`CachedBlurLayer`), `:86-104`
4. `lib/providers/settings_service.dart:55-91` (endast för att se att getters är konstanter)

**Nästa steg:** ta bort highlight-animationen i `AppCard` (AnimationController + CurvedAnimation + highlight-mode-lyssnare).

## Problem

STATUS.md (2026-11-20) säger att de gamla utseendeinställningarna (accentfärg, fokusram, highlight-animation, m.m.) är fasta standardvärden. UI-koden bär fortfarande hela maskineriet:

1. **`AppCard`** skapar per kort en `AnimationController` (1200 ms), en `CurvedAnimation` (`app_card.dart:116-117`) och en `AnimatedBuilder` (`:272-280`) för `appHighlightAnimationEnabled`, som nu alltid är `false` (`settings_service.dart:55`). `context.select` på `(appHighlightAnimationEnabled, accentColorHex, showFocusBorders, focusBorderThickness)` (`app_card.dart:183-188`) och `Color(int.parse('FF$hex', radix: 16))` läser konstanter. Med många kort i taskbaren är det onödiga objekt och lyssnare. Samma fasta getters läses i `app_bar_focus_ring.dart:65-66`.
2. **`CachedBlurLayer`** (`cached_blur_backdrop.dart:41-84`) används ingenstans i `lib/`. `CachedBlurBackdrop` har parametrarna `imageProvider`, `imageKey`, `prebakedBlur` som ingen anropare använder (enda anrop: `taskbar.dart:233`).
3. **Inaktuell kommentar:** `cached_blur_backdrop.dart:265` hänvisar till "immersive hero background (600ms in flauncher.dart)" – den finns inte längre i `flauncher.dart`.

Obs: om UI-05 genomförs används `CachedBlurBackdrop` även av skrivbordet; ta då bara bort det som fortfarande är oanvänt.

## Berörda filer

- `lib/widgets/app_card.dart` — highlight-animation, fasta inställningar
- `lib/widgets/app_bar_focus_ring.dart:60-70`
- `lib/widgets/cached_blur_backdrop.dart:41-131`, `:265`

## Så reproducerar du

1. `grep -rn "CachedBlurLayer(" lib` → inga träffar.
2. `grep -n "appHighlightAnimationEnabled" lib/providers/settings_service.dart` → `=> false`.

## Åtgärd steg för steg

1. `AppCard`: ta bort `_animation`, `_curvedAnimation`, `_animationEnabled`, `_updateHighlightAnimation`, `_setHighlightAnimation` och grenen med `AnimatedBuilder` på rad 272-280 (behåll `_isTraditionalHighlightMode` och dess lyssnare – de används av `_shouldHighlight`, rad 415); ersätt `select` med konstanterna (eller en `static final Color`). Behåll `SingleTickerProviderStateMixin` bara om något annat behöver den. Kontrollera att fokusramens utseende är oförändrat.
2. `app_bar_focus_ring.dart`: samma förenkling.
3. Ta bort `CachedBlurLayer`/`_CachedBlurLayerState` och oanvända parametrar i `CachedBlurBackdrop` (eller vänta på UI-05).
4. Uppdatera/ta bort kommentaren på rad 265.
5. Om getters i `SettingsService` då saknar användare: notera för Flutter-kärna-granskningen (ändra inte `lib/providers` i denna ticket utan att samordna).

## Acceptanskriterier

- [ ] Ingen `AnimationController` i `AppCard` för en avstängd funktion.
- [ ] `CachedBlurLayer` borta eller använd.
- [ ] `flutter analyze` utan nya varningar; utseendet oförändrat.

## Så testar vi

- [ ] Kör befintliga tester i `test/widgets/` (app_card_contour_painter m.fl.).
- [ ] Manuellt på TV: fokus på appkort i taskbaren ser likadant ut som förut.
