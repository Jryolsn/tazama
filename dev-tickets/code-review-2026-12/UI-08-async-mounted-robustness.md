# UI-08: Saknade mounted-kontroller och try/finally i asynkrona UI-flöden (skrivbord, AppCard, taskbar)

> Skapad: 2026-12-10
> Status: **DONE** (PR #49)
> Allvarlighet: **low**
> Område: Flutter-UI
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `lib/desktop/desktop_widgets.dart:50-79` (`activateDesktopItem`)
3. `lib/widgets/app_card.dart:125-136` och `:153-166` (post-frame-callbacks)

**Nästa steg:** lägg `try/finally` runt `openFullscreen` i `activateDesktopItem` så att `busy` alltid återställs.

## Problem

Samlade robusthetsbrister, var för sig ovanliga men lätta att åtgärda:

1. **`busy` kan fastna på true** – `desktop_widgets.dart:56-59`:
   ```dart
   busy.value = true;
   await openFullscreen(context, StreamView(...));
   busy.value = false;
   ```
   Kastar `openFullscreen` stannar alla kamerawidgetar (de visar inte bild när `busy`) och OK på kamera gör inget förrän appen startas om. Stängs skrivbordet (dispose av `_busy`, `desktop.dart:85`) medan helskärmen är öppen kastar `busy.value = false` på en disposad `ValueNotifier`. Samma för `haStates.value = ...` efter `await` (rad 64-66).
2. **`AppCard` post-frame-callbacks utan `mounted`** – `app_card.dart:125-136` och `:153-166` anropar `Provider.of(context)` och `setState` i en post-frame-callback utan `if (!mounted) return;`. Om kortet byggs och tas bort i samma frame (lazy `ListView` som städar bort barn under layout) blir det "Looking up a deactivated widget's ancestor" (behöver verifieras på TV).
3. **`AppCard._loadAppImage` race** – `app_card.dart:142-147` startar en ny laddning när `packageName` ändras men den äldre laddningen kan bli klar sist och skriva över bilden. (Raderna är keyade på `packageName` i `category_row.dart:73`, så sällsynt i dag.)
4. **`setState` efter `await` utan `mounted`** – `taskbar.dart:84-86` (`_switchCategory` → `_showLabel`), `desktop.dart:502-507` (`_move` → `_goToPage`), `desktop.dart:547-557` (`_add` efter `addItemAt`/`addItem` → `_goToPage`), `app_card.dart:627-633` (`_showPanel`).
5. **`launcher_section_panel_page.dart:348-371`** skriver över `FocusScope.of(context).onKeyEvent` och återställer den aldrig; closuren använder `_textFieldFocusNode` som disposas i `dispose` (rad 316-321, dessutom `super.dispose()` före egna dispose-anrop).

## Berörda filer

- `lib/desktop/desktop_widgets.dart:50-79`
- `lib/desktop/desktop.dart:500-558`
- `lib/desktop/taskbar.dart:82-91`
- `lib/widgets/app_card.dart:113-177`, `:310-333`, `:626-634`
- `lib/widgets/settings/launcher_section_panel_page.dart:316-371`

## Så reproducerar du

1. Punkt 1: svårt manuellt; simulera med ett widgettest där `openFullscreen` kastar.
2. Övriga: syns som undantag i loggen vid snabba tryck (Up/Down i taskbaren + Home) – behöver verifieras på TV.

## Åtgärd steg för steg

1. `activateDesktopItem`: `busy.value = true; try { await openFullscreen(...); } finally { busy.value = false; }` och skicka med en `bool Function() isMounted` (eller kontrollera `context.mounted`) innan `busy`/`haStates` skrivs efter `await`.
2. `AppCard`: lägg `if (!mounted) return;` först i båda post-frame-callbacks; i `_loadAppImage` spara `final package = widget.application.packageName` och ignorera resultatet om `widget.application.packageName != package`.
3. Lägg `if (!mounted) return;` efter varje `await` i `_switchCategory`, `_move`, `_add`, `_showPanel`.
4. `launcher_section_panel_page.dart`: spara tidigare `onKeyEvent` och återställ i `dispose`, eller ersätt med en `Focus(onKeyEvent: ...)` runt textfältet; anropa `super.dispose()` sist.

## Acceptanskriterier

- [ ] Inga `setState`/`Provider.of` efter dispose i de nämnda flödena.
- [ ] `busy` återställs även när helskärmsvyn kastar.

## Så testar vi

- [ ] Widgettest: `activateDesktopItem` med kamera där `openFullscreen` kastar → `busy.value == false`.
- [ ] Manuellt: snabba Up/Down i taskbaren och Home direkt efter; inga undantag i `adb logcat`.
