# HA-10: Småfel i URL-hantering och felvisning för Home Assistant

> Skapad: 2026-12-10
> Status: **DONE** (PR #47)
> Allvarlighet: **low**
> Område: Home Assistant/mediapanel
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `lib/home_assistant/home_assistant_service.dart:187-218` (`normalizeUrl`, `setUrl`)
3. `lib/home_assistant/settings/home_assistant_screen.dart:318-330`

**Nästa steg:** Mata in `homeassistant.local:81a` i `normalizeUrl` i ett test och se `FormatException`.

## Problem

Samlade mindre fel:

1. **`Uri.parse` kastar ohanterat i `setUrl`.** `normalizeUrl` (`:195`) anropar `Uri.parse` utanför `try`. Indata som `homeassistant.local:81a` eller `http://[fe80::1` ger `FormatException`; i `home_assistant_screen.dart:326` fångas den inte, så inget händer och inget felmeddelande visas.
2. **Inklistrad webbläsar-URL med sökväg.** `https://ha.example.com/lovelace/0` sparas med sökvägen kvar, så alla anrop blir `.../lovelace/0/api/config` och användaren får bara "Server answered 404". Sökvägen bör tas bort (HA stöder inte sökvägsprefix) eller ge ett tydligt fel.
3. **Rått undantag som felmeddelande.** `testConnection` sätter `_error = e.toString()` (`:282-284`), t.ex. `HandshakeException: Handshake error in client (OS Error: CERTIFICATE_VERIFY_FAILED ...)` vid självsignerat https-certifikat, eller `SocketException: Failed host lookup: 'homeassistant.local'` när `.local` (mDNS) inte kan slås upp. Översätt till begripliga texter ("Certifikatet godtas inte", "Hittar inte homeassistant.local, prova IP-adressen").
4. **`fetchRegistry` tolkar utanför `try`.** `home_assistant_service.dart:386-413` gör `as String`/`as List` efter `_websocket`; en oväntad post (t.ex. `area_id` null) kastar, och `home_assistant_screen.dart:84` (`Future.wait`) lämnar `_loading = true` för alltid (oändlig spinner).
5. **Dashboard utan felhantering.** `dashboard.dart` har ingen `NavigationDelegate`: när HA inte svarar visas Chromiums felsida, och sidan kan navigera till godtyckliga externa adresser (länkar i kort) utan väg tillbaka förutom Back.
6. **`tazama_notify` utan övre gräns.** `seconds` från automationen används rakt av (`notices.dart:239`); native begränsar bara nedåt (`ArcAccessibilityService.java:189`, `Math.max(2, seconds)`). `seconds: 100000` lägger en notis över TV:n i dygn. Clampa till t.ex. 2-120. Ett flöde av `tazama_notify` har heller ingen cooldown (varje ny ersätter den förra, så det blir flimmer men ingen stapling).

## Berörda filer

- `lib/home_assistant/home_assistant_service.dart:187-218, 279-285, 380-414`
- `lib/home_assistant/settings/home_assistant_screen.dart:80-91, 318-330`
- `lib/home_assistant/dashboard.dart:40-44`
- `lib/home_assistant/notices.dart:229-243`

## Så reproducerar du

1. Ange serveradress `homeassistant.local:81a` -> inget händer, inget fel.
2. Ange `https://<din-ha>/lovelace/0` -> "Server answered 404".
3. Skicka `event: tazama_notify, data: {message: x, seconds: 100000}` -> notisen försvinner inte.

## Åtgärd steg för steg

1. `normalizeUrl`: använd `Uri.tryParse`; returnera `null`/kasta en egen `FormatException` som `setUrl` fångar och lägger i `_error` + `_state = unreachable`. Ta bort `path`, `query` och `fragment` (`uri.replace(path: '', query: null, fragment: null)`), men behåll schema/port.
2. `testConnection`: mappa `HandshakeException`, `SocketException` (host lookup), `TimeoutException` till korta engelska UI-texter (UI-strängar i appen är på engelska).
3. Flytta tolkningen i `fetchRegistry` in i `try` (eller fånga i `_load` på inställningssidan och sätt `_loading = false` i `finally`).
4. Dashboard: `setNavigationDelegate(NavigationDelegate(onWebResourceError: ..., onNavigationRequest: ...))` som visar en egen felvy med "Försök igen" och blockerar navigering bort från HA-ursprunget.
5. `notices.dart:239`: `.clamp(2, 120)` på `seconds`; valfritt en enkel global cooldown (t.ex. 1 s) för `tazama_notify`.

## Acceptanskriterier

- [ ] Ogiltig adress ger ett synligt fel i inställningarna, inget ohanterat undantag.
- [ ] URL med sökväg normaliseras till bas-URL.
- [ ] Felmeddelanden är begripliga för vanliga fel (cert, DNS, timeout).
- [ ] Inställningssidan fastnar aldrig i laddning.
- [ ] Notislängd begränsas till högst 120 s.

## Så testar vi

- [ ] Utöka `test/home_assistant/` med enhetstester för `normalizeUrl`: `homeassistant.local`, `1.2.3.4:8123/`, `https://x/lovelace/0`, `x:81a`, `http://[fe80::1`.
- [ ] Manuellt på TV: stegen under "Så reproducerar du".
