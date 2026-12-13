# BLD-03: versionCode via run_number och släpp-race mellan dev och main

> Skapad: 2026-12-10
> Status: **DONE** (PR #52)
> Allvarlighet: **medium**
> Område: Build/CI
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `.github/workflows/build-apk.yml:27-35,50-55,140-166`

**Nästa steg:** Lägg en kontroll i `publish` som vägrar publicera om en nyare release redan finns, och gör `gh release create` idempotent.

## Problem

1. `versionCode = 5000 + GITHUB_RUN_NUMBER` (rad 55) är gemensam för dev och main (samma workflow, samma räknare), så den ökar monotont mellan körningar. Bra: Obtainium kan inte tvingas till nedgradering av koden. Men ordningen är körningens startordning, inte slutförandeordning. `concurrency`-gruppen är per `github.ref` (rad 32-34), så en dev-körning och en main-körning går parallellt; körning N+1 kan publicera före N. Då blir "senaste release" (GitHub sorterar på skapad tid) en release med LÄGRE versionCode än den förra. Obtainium föreslår den som uppdatering och Android avvisar installationen som nedgradering ("App not installed") tills nästa körning.
2. Inom en gren: `cancel-in-progress: false` på dev/main ger kö med högst en väntande körning; en tredje push ersätter den väntande, så det kan saknas release för en commit (godtagbart, men dokumentera).
3. `gh release create "v$VERSION"` (rad 156) kraschar om taggen redan finns, t.ex. vid "Re-run failed jobs" efter att release redan skapats men prune-steget fallerat. Samma run_number återanvänds vid omkörning, så versionCode är samma och taggen finns.
4. `VERSION_BASE: "1.3"` är hårdkodad medan `pubspec.yaml` har `version: 1.2.1+4128`; versionName i CI kommer från `--build-name`, så pubspec är bara vilseledande (se BLD-08).
5. Namnschema: dev `1.3.N-dev`, main `1.3.N`. Obtainium jämför versionsträngar; byte från dev-spår till main-spår på samma enhet ger en sträng som inte är "nyare" trots högre kod. Gäller bara om en enhet byter spår (behöver verifieras).

## Berörda filer

- `.github/workflows/build-apk.yml:32-34` — concurrency per ref
- `.github/workflows/build-apk.yml:50-55` — versionsschema
- `.github/workflows/build-apk.yml:150-166` — publicering och prune

## Så reproducerar du

1. Pusha till dev och main inom några sekunder så att dev-körningen (längre kö) slutar efter main. Jämför releaselistans ordning mot versionCode.

## Åtgärd steg för steg

1. Använd en gemensam concurrency-grupp för publiceringen: flytta `publish` till egen `concurrency: { group: release, cancel-in-progress: false }` så att releaser skapas seriellt i körningsordning (GitHub garanterar inte ordning, så kombinera med steg 2).
2. I `publish`: hämta senaste release (`gh release list --limit 1 --json tagName`) och avbryt med tydligt meddelande om dess versionCode (läs från tagnamnet N) är högre än denna körnings N, eller publicera med `--latest=false` för dev (prerelease) och `--latest` bara för main.
3. Gör `gh release create` idempotent: `gh release view "v$VERSION" && gh release upload "v$VERSION" dist/*.apk --clobber || gh release create ...`.
4. Skriv i `PROJECT.md` att versionCode = 5000 + run_number och aldrig får byta schema nedåt.

## Acceptanskriterier

- [ ] Omkörning av misslyckad publish-job lyckas utan manuell tagradering.
- [ ] En main-release kan inte hamna "före" en nyare dev-release i Obtainiums senaste-lista för huvud-TV (följer bara releaser, ej prereleases).
- [ ] versionCode ökar alltid med run_number.

## Så testar vi

- [ ] Kör workflow med `workflow_dispatch` på dev två gånger och re-run publish; se att ingen fel uppstår.
