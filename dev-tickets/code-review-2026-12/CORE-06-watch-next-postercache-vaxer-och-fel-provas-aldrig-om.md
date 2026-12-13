# CORE-06: Watch Next – postercachen växer utan gräns och misslyckade affischer prövas aldrig igen

> Skapad: 2026-12-10
> Status: **DONE** (PR #50, kontrollera på TV)
> Allvarlighet: **medium**
> Område: Flutter-kärna
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `lib/providers/watch_next_service.dart:37-41` (cacher), `:76-81` (`_init`, 5-minuterstimer), `:110-157` (`forceRefresh`, `refreshItems`), `:218-275` (`ensurePosterLoaded`, `_loadPosterImage`)

**Nästa steg:** lägg till en hjälpfunktion `_prunePosterCache()` som körs i slutet av `refreshItems` och behåller bara nycklar som `getPosterUriForItem` ger för aktuella `_allRawItems`.

## Problem

1. **Obegränsad minnescache.** `_posterCache` (`Map<String, Uint8List>`, rad 37) fylls av `_loadPosterImage` och genererade platshållare, men töms bara i `forceRefresh` (rad 111), som enbart anropas från inställningssidan. Var 5:e minut (rad 79) och vid varje återkomst till launchern (`flauncher.dart:85`) hämtas listan igen; nya avsnitt/filmer ger nya backdrop-URL:er (ofta 100-500 kB JPEG var) medan gamla ligger kvar. En launcher körs i veckor utan omstart, så cachen växer kontinuerligt på en enhet med 1,4 GB.
2. **Misslyckade affischer är permanent misslyckade.** Varje fel (inklusive timeout) lägger URI:n i `_failedPosters` (rad 263-267), och `ensurePosterLoaded` (rad 219) samt `getPosterUriForItem` (rad 61) hoppar sedan över den för alltid. När TV:n startar före Wi-Fi är uppe misslyckas alla HTTP-affischer och raden visar platshållare tills användaren hittar "uppdatera" i inställningarna eller startar om appen.
3. **Arbete i bakgrunden.** Timern fortsätter medan användaren tittar i en annan app: var 5:e minut anrop till `getWatchNextItems` över kanalen och nya postnedladdningar, trots att ingen ser raden. Varje uppdatering ger dessutom 3-4 `notifyListeners()` (`checkPermission`, start, `_applyFilterAndNotify`, `finally`), vilket bygger om raden flera gånger. Varje ändring i `SettingsService` (vilken som helst) kör `_applyFilterAndNotify` (rad 72-74).

## Berörda filer

- `lib/providers/watch_next_service.dart:37-41, 60-64, 76-157, 218-275`
- `lib/flauncher.dart:84-86` — refresh vid `resumed`

## Så reproducerar du

1. Starta om TV:n och öppna launchern innan Wi-Fi hunnit ansluta (eller slå av Wi-Fi, öppna launchern, slå på Wi-Fi).
2. Watch Next-raden visar platshållare; de byts aldrig mot riktiga bilder trots att nätet nu fungerar.
3. För punkt 1: låt TV:n stå med appar som uppdaterar Watch Next i flera dagar och följ `dumpsys meminfo` (behöver verifieras på TV).

## Åtgärd steg för steg

1. Efter lyckad `refreshItems`: beräkna `live = _allRawItems.map(getPosterUriForItem/placeholder-nyckel).toSet()` och ta bort alla andra nycklar ur `_posterCache` och `_failedPosters`.
2. Ersätt `Set<String> _failedPosters` med `Map<String, DateTime>`; betrakta en URI som misslyckad bara i t.ex. 10 minuter. Rensa hela kartan när `NetworkService` går från offline till online (lyssna på den eller exponera en `retryFailedPosters()` som `FLauncher` anropar).
3. Stoppa `_refreshTimer` när appen går till `paused` och starta den igen vid `resumed` (refresh görs redan där) – lägg `pause()/resume()` på tjänsten och anropa från `didChangeAppLifecycleState` i `flauncher.dart`.
4. Slå ihop notifieringarna: `checkPermission` ska bara notifiera om `_hasPermission` ändrats; i `_onSettingsChanged` jämför de två Watch Next-inställningarna med föregående värden innan filtrering.

## Acceptanskriterier

- [ ] `_posterCache` innehåller aldrig fler poster än antalet aktuella objekt (+ platshållare).
- [ ] En affisch som misslyckats laddas automatiskt när nätet kommer tillbaka eller efter karenstiden.
- [ ] Inga `getWatchNextItems`-anrop när launchern ligger i bakgrunden.

## Så testar vi

- [ ] Enhetstest med mockad `FLauncherChannel`: två uppdateringar med helt olika objekt -> cachen innehåller bara den andra uppsättningen.
- [ ] Enhetstest: misslyckad hämtning, därefter `retryFailedPosters()` -> ny hämtning görs.
- [ ] Manuellt på TV: starta med Wi-Fi av, slå på Wi-Fi, gå tillbaka till hemskärmen – affischerna ska dyka upp inom ett par sekunder.
