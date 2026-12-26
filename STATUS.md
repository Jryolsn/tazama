# Status

_Last updated: 2026-12-26_

Project state at a glance. Work in progress is planned in `dev-tickets/` (map: `dev-tickets/INDEX.md`);
how to work in this repo: `AGENT.md`.

## Now
- Recent apps and one app menu (2026-12-26): Android 14 lets an app end only its own processes
  (`killBackgroundProcesses` does nothing to others, so VPN guard's block mode can't end apps either). The accessibility
  service records apps that come to the front (`RecentApps.java`, cleared on reboot) and closes apps through TV Settings
  (`AppCloser.java`: opens the app's page, presses "Force stop" and "OK" under a dark cover; labels read from the
  Settings app). UI: desktop widget "Recent apps" (OK opens a panel: open, close one, close all), quick panel item
  "Apps" (close the open app, recent apps), and "Close app" in the shared app menu (`lib/widgets/app_menu.dart`).
  Not yet tested on the TV.
- Releases and CI (2026-12-12, code review BLD-02/03/04/06, CORE-04/07): TV and Tazama Link get separate releases
  (`v*` / `link-v*`), Link only when `camera-app/` changed. Every device needs Obtainium filters from
  `docs/releases.md`. A `check` job (analyze + test) gates releases; publish is serialized, re-runnable and never
  lets an older run become newest. DB migrations v1-v10 are now tested (fixed v1 upgrade crash), the database opens
  in a background isolate.
- Signing (2026-12-12): CI adds a private key (GitHub secrets) on top of the public sideload key via a v3 lineage,
  so devices update in place and then reject the old key. Owner runs `tools/signing/create-release-key.sh` once;
  rollout steps in `docs/signing.md`. Actions pinned by SHA, only `publish` has write access.
- CI lint (2026-12-12): PR-title check moved from `pull_request_target` (blocked by GitHub since 2026-12-02,
  every run was "startup failure") to `pull_request`. New "Lint workflows" job + `tools/ci/lint-workflows.sh` (actionlint).
- Link protocol v2 (2026-12-12, code review LNK-01/02/05/07): code pairing no longer sends the TV key; it runs ECDH
  and gives the phone its own key (`pkey.<phoneId>` on the TV), and the TV only tries the code with phones that
  advertise `pair=1`. Both sides now prove the key (labelled MACs, `TZC2`/`TZW2`), handshakes are pooled with a
  5 s deadline, and message sizes are capped. v1 is rejected, so the TV app and Tazama Link must be updated together;
  the first v2 start replaces the old TV key and every phone must pair again (QR or code). Not yet tested on the TV.
- Web shortcuts (2026-11-28): Settings > Web shortcuts adds a website as an app with its own name (package name
  `tazama.web.<id>`, stored as JSON in `web_shortcuts`, merged into the app sync in `AppsService`, site icon fetched
  to `web_icons/`). Opens in `WebShortcutActivity` (own `:web` process and WebView data dir): D-pad pointer, OK clicks,
  hold OK = key mode, Back = back/close, hold Back = close, fullscreen video (OK play/pause, Left/Right seek 10 s).
  Private by default: history, cookies, cache and site data cleared on leave; "Stay signed in" (`web_shortcuts_keep_data`)
  keeps cookies and site storage only. Hide, lock and Require VPN work; lock and VPN are checked when the shortcut opens
  (MainActivity), and VPN coverage is Tazama's own (Tazama must be in a per-app VPN's list). Optional desktop site per
  shortcut. Not yet tested on the TV.
- One home layout (2026-11-21): the Rows/Orbit/Aurora layouts, the Watch Next row and the dock are gone.
  Bottom: taskbar with one category row at a time (button on the left picks the category, saved as
  `taskbar_category_id`). Above: desktop with pages of widgets (`lib/desktop/`, stored as JSON in
  `desktop_pages`), 4x2 grid per page, sizes 1x1, 2x1, 2x2, 4x1, 4x2. Widgets: clock, camera (media panel camera
  cards), Home Assistant entity (from the chosen panel entities), app shortcut, Continue watching (latest item).
  Dashboard editing (2026-11-24): the clock takes no focus outside edit mode. A discreet pencil at the bottom right
  of the desktop opens edit mode (holding OK no longer edits): OK on a widget = move/size/remove, OK on an empty cell
  adds a widget there, toolbar = Add widget, Set as home, Style, Delete page (one page always stays), Done; Back also
  exits. Past the first or last page a "+" spot creates a new page, so pages grow in both directions. The home page
  (house in the page dots, `desktop_home_page`) shows at start and on Home (`onNewIntent` -> `com.jryolsn.tazama/home`).
  Widget style for all pages: border on/off, background Glass/Blur/None (`desktop_widget_border`,
  `desktop_widget_background`), also in Settings > Home screen. Left/Right at a page edge turns the page.
  Removed settings: home layout, Watch Next show/card size, hide status bar in grid, category row/grid choice.
  Ideas for later: more widget types (Now playing, weather, HA groups), Watch Next as a multi-item widget.
- Cleanup of unused Arc/FLauncher leftovers (2026-11-20): removed the duplicate `me.efesser.flauncher` Java
  sources, upstream screenshots and store listings, Spanish/Turkish, Back-on-home actions, Watch Next
  "Immersive mode" and "Hide programs without image", and the old look options (accent color, focus border,
  highlight animation, blur and dock toggles, date/time format, Wi-Fi usage). These are now fixed defaults.
  Background and screensaver settings share one page; "Screen and sleep" is now just "Brightness".
  Kept for later decisions: Unsplash/Reddit wallpapers, self-updater (compiled out).
- Media panel (hold Home) replaces the HA-only panel: user-added cards (RTSP camera without HA, Home Assistant),
  order/rename/remove, side and width (Settings > Media panel, `lib/media_panel/`). Existing HA users get an HA card
  automatically. Next: move Phone camera here, "Now playing" card, more card types.
- Phone camera: Tazama Link phone app (camera-app/) streams the phone camera to the TV over Wi-Fi
  (H.264, low latency), paired by QR code; remote controls camera, zoom, light, quality. Replaces the adb prototype.
  Not yet tested on the TV.
- Tazama Link shows only the actions that fit the current state (pair, off, ready, camera, paused, casting), also in
  its notification. Show camera / Cast screen wake a sleeping TV (screen on, CEC turns the set on).
- Tazama Link UX pass (2026-12-26): status card with one primary action and quiet secondary ones, service errors
  (network, cast start, wake) shown in the card instead of only the notification, a "Pairing…" state with Cancel
  after typing a code (and a message if no TV answers), camera permission that was denied for good opens app settings,
  "Recommended" rows for background/overlay access, casting settings as switches, pairing hint names the real TV
  path (Settings › Tazama Link › Open camera view), "Show full screen" goes to the TV being cast to.
- Link protocol v3 (2026-12-16): every message after the handshake is AES-256-GCM encrypted (key per direction and
  connection), the wake is sealed and the phone's live status goes sealed to paired TVs instead of mDNS TXT.
  TV app and Tazama Link must be updated together.
- Tazama Link cast and phone lock (2026-12-16): Android 15 QPR1+ stops a cast when the phone locks and needs new
  consent for each cast. While casting, Link keeps the phone screen on (dimmed, setting) so the timeout does not lock
  it. A lock still pauses the cast: the TV stays connected and says why, and after unlock Link opens the cast dialog
  (with "Display over other apps") or posts a notification, one tap to continue. A cast always sends the wake.
  A paired phone that is casting or showing its camera tells its paired TVs (sealed status message); the home status bar then shows
  "Phone casting" / "Phone camera", which opens Phone camera again (PhoneLiveWatcher, PhoneLiveService).
- Phone desktop widget (2026-12-16): live picture of a phone's screen cast (PhonePreview.java decodes into a Flutter
  texture, lib/desktop/phone_preview.dart); OK opens it full screen. A cast now wakes the TV to the widget by default
  (wake protocol `view` field); Tazama Link has a setting for full screen and a "Show full screen on the TV" button.
  Outside edit mode the Phone widget has no frame or label and draws nothing until a cast plays (then only the
  picture, in its own shape); Link sends its status as soon as a cast starts so the widget connects by itself.
- Split off from the Arc Launcher fork (Jryolsn/arclauncher) into this repository as **Tazama**.
- New application id `com.jryolsn.tazama`: TVs need a one-time install of Tazama and removal of the old
  `com.jryolsn.arc` (settings, PIN, home and accessibility setup must be redone).
- Icon and banner are a first placeholder (amber eye on dark).
- TV tuning pass at 960x540 dp (the real TV canvas): 48 dp side margins, rows scroll to the screen edge,
  focus glow no longer clipped, Orbit/Aurora clocks shrink to fit, Watch Next sizes S/M/L = 0.6/0.78/1.0.

## Next
- Clean style (2026-11-16, replaces the earlier space look): graphite default background, white accent,
  Inter font, 10 dp card corners, compact settings rows, subtle focus glow. All customization stays.
- TV notices: compact card with a Material icon per sensor type (no emoji); automations can pass `icon`.
- Settings redesign (same PR): floating panel, pill rows, rounded icons, groups Home screen /
  Appearance / TV and system, Quick panel page removed (feature kept). Categories get size S-XL,
  live preview, per-category title and app-name switches; "Edit <category>" in the app menu.
- Watch next: sharper images and more card sizes.
- Home Assistant module (lib/home_assistant/): full-screen settings (Connection, Controls grouped by
  area with search/type filter, Arrange, Dashboard, Panel), opened from Settings or the HA panel.
  Camera tiles stream live as soon as the panel opens (setting: or only the focused one). Per camera an optional
  direct RTSP address (encrypted, Settings > Home Assistant > Cameras) is played first via video_player (ExoPlayer RTSP,
  low delay, G.711/AAC sound); HA's HLS stream is the fallback.
  Notices: Settings > Home Assistant > Notices. The quick panel engine (always loaded) keeps a websocket to HA and
  shows an emoji+text overlay (accessibility service) when chosen binary sensors turn on, or on a `tazama_notify`
  event fired from an HA automation (message, title, emoji, seconds).
  Media players show cover, title, progress, volume (Left/Right).- Home Assistant: URL + long-lived token in encrypted storage.
  Hold Home = HA panel over any app (chosen entities: toggle, scenes, sensors, camera snapshots,
  Left/Right dims lights, optional own dashboard in a WebView signed in with the token).
  Hold Back = quick panel (short Back unchanged). Customizable: order, names, side, width,
  hold Home opens dashboard, camera refresh. Not yet tested on a TV.
- Migration on the test TV, then the main TV.
- Point Obtainium at Jryolsn/tazama (filters: `docs/releases.md`).
- Rewrite flauncher_test for the taskbar home: `test/flauncher_test.dart` is skipped since it drives the old
  row/grid home.

## Known
- Feature details and TV setup: README and `tools/tv/`.
