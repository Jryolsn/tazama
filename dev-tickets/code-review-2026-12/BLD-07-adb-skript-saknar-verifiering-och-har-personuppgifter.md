# BLD-07: adb-skripten: ingen kontrollsumma, fel APK-fallback, IP-adresser i kommentarer

> Skapad: 2026-12-10
> Status: **DONE** (PR #49)
> Allvarlighet: **low**
> Område: Build/CI
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `tools/tv/lib.sh:70-77`, `tools/tv/newest_apk.py:11-16`, `tools/tv/migrate-from-arc.sh:5-6`, `tools/tv/setup-tv.sh:128-156`

**Nästa steg:** Börja med `newest_apk.py`: ta bort fallbacken till första APK och matcha TV-filnamnet.

## Problem

1. `download_release_apk` (`tools/tv/lib.sh:70-77`) hämtar APK med `curl -fsSL` och installerar den på TV:n utan att verifiera signatur eller kontrollsumma. Eftersom signeringsnyckeln är offentlig (BLD-01) finns ingen annan spärr än TLS mot GitHub. Lägg `apksigner verify --print-certs` före `adb install` och jämför SHA-256 mot ett publicerat `SHA256SUMS`-asset (lägg till i workflow).
2. `newest_apk.py:14-16`: `(v7a or apks)[0]` väljer första .apk om ingen `armeabi-v7a` finns, vilket i en release kan vara Tazama Link (telefon-APK) som då installeras på TV:n (se BLD-02). Dessutom ordnas `releases` av GitHub efter skapad tid, inte version; en nyligen återpublicerad äldre release vinner. Sortera på `published_at` eller versionskod.
3. `migrate-from-arc.sh:5-6` och kommentarer har hårdkodad privat IP `<tv-ip>` (testenhetens adress); byt mot `<ip>` som i README. `tools/tv/README.md:28` pekar på `https://github.com/Jryolsn/arclauncher` (gammalt repo-namn, repot heter `tazama`; `lib.sh:17-20` använder `Jryolsn/tazama`). Rätta.
4. `setup-tv.sh:149-153` inaktiverar stock-Home och setup-wizard och byter hemaktivitet; den varnar och frågar (`confirm`) men hanterar inte fallet att `am start -n "$ARC_HOME"` misslyckas innan `pm disable-user` körs (kommandot ignoreras eftersom `>/dev/null`, inget `||`/kontroll; `set -e` beror på sourcad lib). Lägg kontroll att Tazama är resolvad som HOME-kandidat före disable, annars kan TV:n stå utan hem. `restore-tv.sh` finns som räddning; nämn den i felmeddelandet.
5. Skripten skriver `tools/tv/state/<serial>/` (ej committat, bra) men `.gitignore` bör ha en explicit rad `tools/tv/state/` (kontrollera).
6. `tools/dev/env.sh` har macOS-sökvägar (`/opt/homebrew`, `~/Library/Android`) hårdkodade; fungerar inte på Linux. `dev.sh` kräver `fvm`. Dokumentera eller gör villkorligt.

## Berörda filer

- `tools/tv/lib.sh:70-77`
- `tools/tv/newest_apk.py:11-16`
- `tools/tv/migrate-from-arc.sh:5-6`
- `tools/tv/README.md:28`
- `tools/tv/setup-tv.sh:149-153`
- `tools/dev/env.sh`, `dev.sh`

## Så reproducerar du

1. Kör `python3 tools/tv/newest_apk.py true` mot en JSON där TV-APK saknas: första (Link) APK väljs.
2. `grep -rn "192.168" tools`.

## Åtgärd steg för steg

1. Fixa `newest_apk.py` (filtrera `tazama-tv-`/`armeabi-v7a`, annars exit 1 med meddelande).
2. Lägg `apksigner verify`/SHA-256-kontroll i `download_release_apk`.
3. Byt IP:n och repo-URL:en i kommentarer och README.
4. Kontrollera HOME-resolve före `pm disable-user` i `step_home`.

## Acceptanskriterier

- [ ] Inga privata IP-adresser eller gamla repo-URL:er i `tools/`.
- [ ] Skriptet vägrar installera en APK som inte är TV-APK:n.
- [ ] Hem-steget avbryts säkert om Tazama inte kan startas.

## Så testar vi

- [ ] Enhetstest för `newest_apk.py` med fixture-JSON (tom, endast Link, flera releaser).
- [ ] Torrkörning av `setup-tv.sh 6` mot emulator.
