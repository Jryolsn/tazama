# BLD-05: Ospikade GitHub Actions och contents: write för alla jobb

> Skapad: 2026-12-10
> Status: **DONE** (PR #37)
> Allvarlighet: **medium**
> Område: Build/CI
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `.github/workflows/build-apk.yml:27-28,45,79-89,113-118,144-145`, `.github/workflows/lint-pr-title.yml:3-15`

**Nästa steg:** Flytta `permissions: contents: write` från workflow-nivå till `publish`-jobbet och sätt resten till `contents: read`.

## Problem

1. `permissions: contents: write` (rad 27-28) gäller alla jobb, även `tv` och `link` som kör tredjepartsaction och Gradle-beroenden på feature-grenar. En komprometterad action eller Gradle-plugin i de jobben får skrivrätt till repot (taggar, releaser). Endast `publish` behöver det.
2. Alla actions refereras med rörliga taggar: `actions/checkout@v4`, `setup-java@v4`, `subosito/flutter-action@v2`, `gradle/actions/setup-gradle@v4`, `upload/download-artifact@v4`, `amannn/action-semantic-pull-request@v5`. Rörliga taggar kan flyttas av ägaren (supply chain). Särskilt `subosito/flutter-action` och `amannn` är tredjepart.
3. `lint-pr-title.yml` använder `pull_request_target` (körs med basgrenens token och secrets). Den checkar inte ut PR-kod, så det är i dag ofarligt, men ska aldrig utökas med checkout av PR-huvudet. Lägg en kommentar. `GITHUB_TOKEN` har bara `pull-requests: read`; bra.
4. Gradle: `camera-app` bygger med `gradle-version: "8.13"` via setup-gradle utan wrapper och Gradle-dependency-verification saknas. Låg risk, men beroenden (zxing, play-services-code-scanner, AGP) hämtas obundna.
5. Release-notes hämtas från `git log -1 --format=%B` (rad ~158): commitmeddelandet från en extern PR (squash) hamnar ordagrant i releasetexten. Ingen injektion eftersom det går som argument i `--notes "$(...)"`, men länkar/@-omnämnanden i meddelandet notifierar användare.

## Berörda filer

- `.github/workflows/build-apk.yml:27-28` — token-rättigheter
- `.github/workflows/build-apk.yml:45,79-89,113-118,144-145` — action-versioner
- `.github/workflows/lint-pr-title.yml:3-15` — pull_request_target

## Så reproducerar du

1. `grep -n "uses:" .github/workflows/*.yml` visar tag-referenser, inte commit-SHA.

## Åtgärd steg för steg

1. Sätt `permissions: contents: read` på workflow-nivå, och `permissions: contents: write` under `publish:`.
2. Byt varje `uses: x@vN` till `x@<40-tecken SHA> # vN` (hämta SHA via `gh api repos/<owner>/<repo>/git/ref/tags/vN`). Lägg Dependabot för actions: `.github/dependabot.yml` med `package-ecosystem: github-actions`.
3. Kommentar i `lint-pr-title.yml`: "Checka aldrig ut PR-kod i pull_request_target".
4. Valfritt: `--notes-file` med sanerad text.

## Acceptanskriterier

- [ ] `tv`/`link` har bara `contents: read`.
- [ ] Alla actions är spikade med SHA.
- [ ] Dependabot-konfig finns.

## Så testar vi

- [ ] Kör bygget på dev; release skapas fortfarande; feature-gren bygger utan skrivrätt.
