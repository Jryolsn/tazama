# HA-06: Notislyssnaren försöker om ogiltig token för evigt och märker inte ändrad adress/token

> Skapad: 2026-12-10
> Status: **DONE** (PR #47)
> Allvarlighet: **medium**
> Område: Home Assistant/mediapanel
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `lib/home_assistant/notices.dart:154-227` (`HaNoticeListener._loop` och `_session`)
3. `lib/home_assistant/notices.dart:38` (`signature`)

**Nästa steg:** Jämför kommentaren på `notices.dart:186` ("or HA connection edited") med vad `signature` faktiskt innehåller på rad 38.

## Problem

Granskat: lyssnaren startas bara en gång (`quick_panel.dart:64`), snabbpanelens motor skapas bara en gång (`QuickPanelActivity.warmUp`, `if (engine != null) return engine;`) och huvudmotorn startar ingen lyssnare. Dubbla websockets uppstår alltså **inte**. Däremot finns dessa livscykelfel:

1. **`auth_invalid` behandlas som ett vanligt avbrott.** `notices.dart:210-211` avslutar sessionen, och `_loop` försöker igen efter 10, 20, 40 ... 120 s, för evigt. Varje försök med fel/återkallad token loggas i HA som misslyckad inloggning och skapar en *persistent notification* ("Login attempt or request with invalid authentication") i HA:s gränssnitt. Har användaren satt `http: login_attempts_threshold` blir TV:ns IP **bannad** (`ip_bans.yaml`), och då slutar även panelen, kamerorna och dashboarden fungera. Felet syns inte heller i launcherns UI.
2. **Ändrad adress eller token upptäcks inte.** `signature` är `'$enabled|${sensors.join(',')}|$listenForEvents'`. Watchern (`:187-191`) läser om `url`/`token` men jämför bara `signature`, så en ny HA-adress eller ny token tas i bruk först när den gamla anslutningen dör av sig själv (kan vara dagar). Kommentaren på rad 186 lovar motsatsen.
3. **Svar på prenumerationer ignoreras.** `result`-meddelanden (`success: false`, t.ex. ogiltig `subscribe_trigger` eller token utan behörighet) hanteras inte; sessionen hänger då kvar "ansluten" utan att någonsin ge notiser.
4. **Onödig Keystore-läsning var 20:e s.** Både watchern och tomgångsloopen (`:157-161`) kör `ha.refreshConfig()`, som gör två `FlutterSecureStorage.read` (dekryptering via EncryptedSharedPreferences/Keystore) var 20:e sekund dygnet runt, även när notiser är avstängda. Liten men konstant kostnad på den svaga CPU:n.

## Berörda filer

- `lib/home_assistant/notices.dart:38` — `signature`
- `lib/home_assistant/notices.dart:154-173` — återanslutningsloop/backoff
- `lib/home_assistant/notices.dart:186-227` — session, watcher, meddelandehantering
- `lib/home_assistant/home_assistant_service.dart:166-170` — `refreshConfig()`

## Så reproducerar du

1. Aktivera notiser med en sensor. Återkalla tokenen i HA (Profil > Säkerhet).
2. Vänta några minuter: HA visar upprepade "Login attempt failed"-notiser från TV:ns IP.
3. Byt HA-adress i launcherns inställningar till en annan instans: notiserna kommer fortfarande från den gamla tills den startas om.

## Åtgärd steg för steg

1. Låt `_session()` returnera ett utfall (t.ex. enum `ok`, `authInvalid`, `dropped`). Vid `auth_invalid`: vänta inte med backoff utan gå till ett vänteläge som bara lämnas när `ha.token` (eller `url`) ändras (jämför i 20 s-pollningen). Försök aldrig igen med samma token.
2. Ta med anslutningen i signaturen som sessionen jämför mot, t.ex. `final connSig = '${ha.url}|${ha.token.hashCode}';` och avsluta sessionen i watchern när `settings.signature` **eller** `connSig` ändras.
3. Hantera `type: 'result'`: om `success != true` för ett id som hör till en prenumeration, avsluta sessionen (backoff gäller) och logga `error.message` med `debugPrint`.
4. Lägg en tidsgräns på autentiseringsfasen (t.ex. 10 s från connect till `auth_ok`) så att en server som accepterar socketen men aldrig svarar inte håller sessionen öppen.
5. Minska Keystore-läsningar: läs bara om `prefs` i watchern och jämför en billig markör (t.ex. en `home_assistant_config_rev`-int i prefs som `setUrl`/`setToken`/`disconnect` ökar) innan `refreshConfig()` körs.

## Acceptanskriterier

- [ ] Med ogiltig token görs högst ett autentiseringsförsök per tokenändring.
- [ ] Ny URL/token tas i bruk av notislyssnaren inom ~20 s.
- [ ] `result` med `success: false` leder till återanslutning med backoff, inte en tyst död session.
- [ ] Ingen `FlutterSecureStorage.read` per 20 s när inget har ändrats.

## Så testar vi

- [ ] Enhetstest med en lokal `HttpServer` som uppgraderar till WebSocket och svarar `auth_invalid`: verifiera att lyssnaren inte ansluter igen inom t.ex. 5 min fejkad tid (`fake_async`).
- [ ] Manuellt: återkalla token -> kontrollera HA:s logg/notiser i 10 min. Byt adress -> trigga sensor på nya instansen inom 30 s.
