# Changelog

All notable changes to LocReminder are documented here.
This project adheres to [Semantic Versioning](https://semver.org/).

## [2.2.1] - 2026-12-16

### Added
- **Trigger on leaving.** Choose whether a reminder fires when **Arriving** in or **Leaving** your chosen area, with exit-aware alarm and notification wording. (#21)
- **"Always" repeat mode & cleaner schedule sheet.** Split frequency (**Once** / **Daily** / **Always**) from weekday chips so an alarm can ring on every re-entry (or every exit) on the days you pick. (#20)
- **Opt-in auto-stop on exit.** Optional per-alarm switch (off by default, with confirmation prompt) that stops a ringing arrival alarm automatically if you leave the chosen area. (#20)
- **Faster map editing & aiming.** "Add alarm" now opens at the current map view center instead of jumping back to GPS, and long-pressing any alarm pin on the map opens edit mode directly. (#20)

### Changed
- **Accessibility & layout polish.** Added TalkBack labels and 48×48 dp touch targets on alarm map pins (keeping the pin tip pinned to the exact coordinate), font-scale-safe segmented controls, and safe-area handling on the schedule sheet.

## [2.2.0] - 2026-12-05

### Added
- **Custom radius up to 100 km (62.14 mi).** Tap the radius value in the location picker to enter any distance from 100 m to 100 km (up to 2 decimal places). Map zoom and background polling intervals now scale cleanly to the perimeter of large circles. (#15)
- **Regular notification mode.** Choose between a full-screen looping alarm and a standard notification per reminder. (#16)
- **Active time-of-day window & Nth arrival trigger.** Optionally limit a reminder to specific hours (including overnight windows) or trigger only on your 2nd–5th arrival in an area. Both are off by default. (#19)
- **Pause and resume background media.** Music, podcasts, and videos now pause automatically while an alarm rings and resume once you dismiss it. (#18)

### Fixed
- **Offline background freezes under Xiaomi / OEM Battery Saver.** Detects MIUI/HyperOS Battery Saver (`POWER_SAVE_MODE_OPEN`), bridges watchdog wakeups with a short wake lock, forces high-accuracy raw GPS single-shot recovery when fixes go stale, and recovers within seconds if swiped from Recents. (#17)
- **Android 14+ foreground service safety.** Explicitly passes typed foreground service flags and handles background permission revocations cleanly instead of crashing.
- **Smoother, lighter OpenStreetMap rendering.** Eliminated map rebuilds while dragging the alarm sheet, wired instant offline cache fallback, extended prefetched tile freshness to 30 days, reused keep-alive HTTP connections for search, and freed map bitmap memory when backgrounded.

## [2.1.2] - 2026-11-18

### Fixed
- **Map pins point at the right spot.** Saved alarms were drawn with the top of the pin on the location instead of its tip, so the tip sat below the real place and seemed to slide across the map when zooming. The tip now sits exactly on the alarm's location and the centre of its radius circle, at every zoom, and stays there when the map is rotated. (Reported by users.)
- **Zooming the location picker no longer moves your place.** Pinching, double-tapping or scrolling to zoom now zooms around the pin, so a place you searched for stays under it, and keeps its name. Two-finger rotation and panning are turned off on this screen, since they also shifted the spot.
- **The picker's pin sits in the middle of the map you can see.** It used to be centred on the whole screen, so it sat low against the bottom panel, or behind it on shorter phones, with half its radius circle hidden.
- **Tapping an alarm in the list shows it above the list.** With the list open, the map used to centre the alarm behind it.

### Changed
- **Simpler setup screens.** The welcome screen's button now says **Set up**, the tagline wraps cleanly on small phones and with large text, and the unit switch is labelled ("Distances in km / miles") and also appears at the end of the checklist. The checklist drops the duplicate "x of 4 done" count, has a clearer heading, and shows the "what to tap next" hint at a readable size.
- **Calmer labels.** Section headings in Settings, Reliability and About use normal sentence case instead of spaced-out capitals, and units read "km" and "miles".
- **Respects "Remove animations".** The switch between the welcome screen and the checklist is instant when the phone's animations are turned off.

## [2.1.1] - 2026-11-04

### Changed
- **New opening screen.** First-time setup is now a short welcome (logo, one line, KM/Miles toggle) followed by a single permission checklist, replacing four pages of explanation. Each permission shows one line on why it is needed, with the full explanation behind a **?** icon, and one button always asks for the next missing permission in the order Android requires.
- **Phone-specific tips only where they apply.** Hints such as *Pick "Allow all the time"* or Xiaomi's *Show on Lock screen* appear only on the step they belong to. Phones with stricter background limits (Xiaomi, Samsung, Oppo, Vivo, OnePlus, Huawei, Honor, Tecno/Infinix and others) keep a link to their lock-screen guide, and every phone is offered the optional 15-second alarm test once setup is done.

### Fixed
- **Back during setup.** The system Back gesture on the permission checklist now returns to the welcome screen instead of closing the app.
- **Setup button stuck after a settings error.** If a phone refuses to open a settings screen, the setup button no longer stays disabled.

## [2.1.0] - 2026-10-21

### Added
- **Kilometres (KM) and Miles support.** You can now switch between **KM** (km / m) and **Miles** (mi / t) in **Settings → Distance units** or directly on the welcome screen. Every distance readout on the map, alarm cards, radius slider (330 ft to 1.9 mi), travel speed warning (mph), and ongoing status notification automatically updates to match your choice.
- **Full-screen alarm setup guide for every phone brand.** Added a browsable **All phone brands** guide during setup and inside **Menu → Alarm reliability**, with clear step-by-step instructions for Xiaomi / Redmi / Poco (MIUI & HyperOS), Samsung (One UI), Oppo / Realme / OnePlus (ColorOS & OxygenOS), Vivo / iQOO (FuntouchOS & OriginOS), Huawei (EMUI / HarmonyOS), Honor (MagicOS), Tecno / Infinix / itel (HiOS & XOS), Asus (ROG UI & ZenUI), Google Pixel, Motorola, Sony, Nokia, Nothing, and other Android phones.

### Changed
- **Cleaner, simpler welcome and setup screens.** Decluttered the opening instruction pages into a compact 3-step summary and scannable setup cards so you can get started without a wall of text.

### Fixed
- **Full-screen lock-screen alarm on Redmi Note 12 4G (MIUI 14 / HyperOS) and Xiaomi phones.** Xiaomi blocks lock-screen alarms by default behind two extra settings in *Other permissions* (*Show on Lock screen* and *Display pop-up windows while running in the background*), even when standard Android permissions are allowed. LocReminder now detects when these Xiaomi permissions are off, adds a direct button that opens Xiaomi's *Other permissions* screen for LocReminder, and applies both modern and legacy lock-screen window flags so the alarm reliably wakes the screen.
- **Opening phone-specific settings on Android 11–15.** Fixed a package-visibility issue where buttons for vendor battery, autostart, and lock-screen settings could fail to open on Android 11 and newer.
- **Alarm notification channel available immediately.** Created the *Location alarms* notification channel on app startup rather than waiting for the first alarm to ring, so you can configure lock-screen and banner notification settings right away during setup.
- **Instant status notification refresh.** Disarming, deleting, or rescheduling the nearest active alarm now updates the ongoing status-bar notification immediately instead of waiting for the next GPS fix.

## [2.0.0] - 2026-09-29

### Added
- **Edit alarms.** You can now edit any saved alarm directly from its card on the home screen. Tap the edit button to adjust the destination location on the map, change the geofence radius, rename the reminder note, or modify repeat schedules without deleting and re-creating the alarm. (Suggested by @kiinami, closes [#10](https://github.com/zaifears/locreminder/issues/10)).

### Fixed
- **Stuck deletion notification.** Fixed the delete-confirmation notice getting trapped behind the bottom destination sheet. Notices are now displayed as elevated floating bars with clear dismiss swipe support and immediate visual feedback.
- **Arrival state reset on geofence update.** Arrival tracking suppression is now reset whenever an alarm's coordinates or radius are updated, ensuring that arriving at a newly edited location reliably triggers the alarm.

## [1.9.9] - 2026-09-26

### Fixed
- **Full-screen lock-screen alarms.** Ensured alarms reliably wake the screen and dismiss keyguards over secure lock screens (PIN, pattern, biometric) on Android 8 through 15.
- **Display cutouts and notches.** Added cutout handling (`shortEdges`) so the alarm screen cleanly adapts to modern notched and punch-hole displays without letterboxing.
- **Launch mode and task isolation.** Fixed `singleInstance` launch mode conflict on Samsung One UI and Xiaomi MIUI/HyperOS, isolating the alarm task with `taskAffinity=""` so it never dismisses or corrupts the main app task.
- **Predictive back gesture protection.** Registered an `OnBackInvokedCallback` on Android 13+ to prevent swipe-to-back gestures from accidentally dismissing the ringing alarm.
- **Reliable background test alarms.** Replaced in-memory timers with `AlarmManager` and a dedicated `TestAlarmReceiver` with fallback notification support, ensuring test alarms fire even after phone lock and system service restrictions.
- **Vendor-specific autostart settings.** Added support for modern Samsung One UI (One UI 3–6 via `com.samsung.android.sm`), Transsion (Tecno/Infinix/itel), and Xiaomi permissions editor shortcuts.
- **Android 14 background activity launches.** Added `ActivityOptions.MODE_BACKGROUND_ACTIVITY_START_ALLOWED` for folded alarms on Android 14+.
- **Vibration safety on budget devices.** Prevented crashes from `AbstractMethodError` on non-standard OEM vibrator implementations.
- **UI and accessibility robustness.** Added text autosizing with bounds constraints and fixed missing permission descriptions in the home screen banner.

## [1.9.7] - 2026-09-16

### Added
- **Manufacturer-specific background setup guides.** Added dedicated background
  execution guidance and autostart shortcuts for Xiaomi (MIUI/HyperOS), Samsung
  (One UI), Oppo/Realme (ColorOS), Vivo/iQOO (Funtouch/OriginOS), OnePlus
  (OxygenOS), Huawei (EMUI/HarmonyOS), Honor (MagicOS), Transsion (HiOS/XOS),
  Asus (ZenUI), Lenovo/ZTE, and more.
- **In-app alarm verification tool.** Added an alarm reliability test on the
  settings screen that fires after 15 seconds, allowing you to confirm that
  your device wakes and displays alarms when locked.

### Changed
- **Optimized background location and battery usage.** Refined foreground service
  and location polling behavior to minimize battery consumption while
  maintaining responsiveness and reliability.
- **Simplified reliability settings UI.** Clearer status indicators, natural
  language instructions, and direct deep links to vendor-specific battery and
  autostart settings.

## [1.9.6] - 2026-09-15

### Added
- **Welcoming introduction on first launch.** First-time users are now greeted
  by a dedicated introduction screen with an illustrated 3-step guide explaining
  how LocReminder works and reassuring that location data is 100% private and
  offline before beginning the Android permission walkthrough.
- **"Buy me a coffee" link.** Added a developer support link in the About
  screen pointing to `https://shahoriar.bd/thanks`.

### Fixed
- **Map tiles load reliably during fast zooms and abroad.** Fastly CDN rate
  limits triggered by rapid zooming or panning are now avoided with 150 ms
  tile debouncing, a raised minimum zoom level of 3.0, and a connection pool
  capped at 3 per host to respect OpenStreetMap guidelines. Removed the
  thundering-herd layer reset loop on tile failure, shortened offline recovery
  time from 15 minutes to 45 seconds, and unblocked address lookups so
  navigating outside the initial region immediately restores online status.
- **Landscape search overlay layout.** Search results overlay height is now
  calculated dynamically against screen insets and keyboard height, preventing
  clipping and overflow in landscape orientation.
- **TalkBack accessibility semantics.** Added dedicated button announcements to
  the top search bar and descriptive labels to the central map crosshair pin.
- **Virtualized alarm list.** The alarms sheet now uses a virtualized
  `SliverList.builder` within a `CustomScrollView`, rendering only visible
  cards for smoother scrolling.
- **Material 3 shadow alignment.** Replaced raw black alpha on the alarm sheet
  with tokenized Material 3 elevation shadows.

## [1.9.5] - 2026-09-09

### Changed
- **Place search is much better at finding things.** Typing now goes to
  Photon, an OpenStreetMap search engine built for search-as-you-type: it
  matches on a prefix, tolerates a misspelling, and can be told where you are
  looking so nearby places outrank distant ones with similar names. Nominatim,
  which handled this before, is explicit in its own documentation that it is
  not built for autocomplete — it wants a complete, correctly spelled query,
  which is not what a half-typed bus stand is. That mismatch was most of "lots
  of places don't show up".

  Nominatim has not gone anywhere. It still turns a dropped pin into an
  address, it still answers when Photon cannot be reached, and it is asked
  again when Photon finds nothing — the two indexes differ, and a second look
  costs one request in exactly the case you were already unhappy about.

  Both are free, keyless and OpenStreetMap-based. `PRIVACY.md` says what each
  one is sent.
- Searches are now biased towards the part of the map you are looking at, so
  a local place beats a better-known one with the same name somewhere else.

### Fixed
- The search box needed two taps before the keyboard appeared. The field asked
  for focus while the screen was still sliding in, and Android will not open
  the keyboard for a field that takes focus mid-animation — it handed over the
  cursor and nothing else, and your second tap asked the keyboard directly. It
  now waits for the screen to settle and then asks.
- A slow answer to an old search could arrive after a fast answer to the
  current one and replace it, so the results for "kam" could land on top of
  the results for "kamalapur".

## [1.9.4] - 2026-09-07

### Fixed
- The "watching for your destination" notification took ten seconds to appear
  after setting an alarm, so it looked as though nothing had happened —
  long enough to leave the app, come back to check, and find it there by
  then. Android 12 defers foreground-service notifications by ten seconds
  unless they look urgent, judged on having action buttons, a high-importance
  channel, or a category like a call or an alarm. This one is deliberately
  none of those, because it is a status line rather than an alert, so it was
  deferred every time. It now asks to be shown immediately, which is what the
  notification is for: it is the receipt that says the alarm is armed.

  The ringing alarm itself was never affected, on any version.

## [1.9.3] - 2026-09-07

### Added
- **The map now works without a connection.** Every tile you look at is kept
  on the phone for a month and served from there without asking the network at
  all, and when the network is unreachable even expired tiles are drawn rather
  than leaving the grey grid that made the app look broken. Setting an alarm
  also saves the streets around it straight away — normally while you still
  have the signal you used to search for the place — so the map around your
  stop is on the phone before the journey starts.

  To be clear about what changed and what did not: **arrival detection never
  needed the internet and still does not.** GNSS is a receive-only radio, and
  the arrival test compares two coordinates held on the phone. What used to
  fail offline was the picture of the map, the search box and the address
  under the pin — enough, understandably, to look like the whole app had
  stopped working.

  Settings gains an Offline maps section: how much is saved, a button to clear
  it, and a switch for saving the area around new alarms.
- The map screen says so when it goes offline, and says in the same breath
  that the alarm does not need a connection.
- The blue dot and the distance on each alarm card now update while the app is
  open, rather than freezing wherever they were when the screen was opened.
  They read the fix the watcher has already taken, so following your own
  progress costs nothing — and with the tiles missing, that distance readout is
  what tells you how far the stop still is.
- Dragging the pin somewhere with no connection shows its coordinates instead
  of "Dropped pin", so the alarm can still be placed exactly and checked
  against any other map.
- **The search box now takes coordinates**, which closes the last hole in
  setting an alarm with no connection at all. Searching by name is a question
  for a server, so it is the one part of the app that genuinely needs data;
  coordinates are already the answer that search would return. Type or paste
  `23.8103, 90.4125` — or a `geo:` link somebody shared — and the map goes
  there without a single request, even with the tiles blank around it.

  Deliberately strict about what counts: "Sector 10, Road 5" is a place name,
  not a coordinate, and still goes to the search where it belongs.

### Changed
- **Battery: nothing is watched on days nothing can ring.** A weekday commute
  alarm used to hold the GPS open all weekend for an alarm that could not fire
  until Monday. The watcher now stands down on days when every armed alarm is
  set for other days of the week, and comes back on its own.
- **Battery: the polling interval is now derived rather than tabulated.** The
  gap between fixes is safe as long as it cannot cover the distance to the far
  side of your destination circle at the speed you are travelling, so that is
  what it is set to, divided by three. Two hours into a 300 km coach journey
  the old fixed ladder was still waking the receiver every five minutes for a
  stop an hour away; it now waits a quarter of an hour there, and tightens
  continuously as you approach, reaching the same ten-second fixes for the
  final approach.
- **Battery: on Android 12 and newer the watcher asks for the cheaper location
  tier** whenever the destination is far enough that the expensive one buys
  nothing, batches fixes at the longest intervals so the processor can sleep
  between them, and listens for fixes other apps have already paid for. The
  power-saving tier that gives up on GNSS entirely is deliberately never asked
  for: it is the one that cannot work without a data connection.
- The ongoing notification is only redrawn when its text actually changes,
  rather than on every fix.

### Fixed
- On Android 12 and newer, the watcher registered on the platform's fused
  location provider without checking it was switched on. With location turned
  off at the OS level it therefore reported itself as watching, held its
  notification, and could never have rung — the "Location is off" warning that
  exists for exactly this could not appear.
- The watcher now notices when registration succeeds but no fixes ever
  arrive, and falls back to GPS and network directly. The fused provider
  prefers the network half of its blend on some builds, so with no data
  connection it could sit answering nothing at all while GPS — which needs no
  connection whatsoever — would have had a fix in seconds.

## [1.9.2] - 2026-09-02

### Fixed
- The location watcher could wait indefinitely for a fix accurate enough to confirm arrival. Under an elevated rail viaduct or a covered station platform, GPS accuracy can stay poor for as long as the phone is there, so the alarm could ring several minutes after the stop was actually reached, once the phone was back in open sky. A fix that lands inside the radius but fails the accuracy check is now trusted after a bounded wait, capped against wildly inaccurate fixes so a single bad reading still cannot trigger an early alarm.

## [1.9.1] - 2026-08-25

### Fixed
- Restores the background location watch service and persistent notification bar immediately after an app update (`MY_PACKAGE_REPLACED`), ensuring active alarms stay armed without requiring the app to be manually opened after updating.

## [1.9.0] - 2026-08-25

### Changed
- Each GitHub release now includes smaller, architecture-specific APKs
  (~18–22 MB) alongside the existing universal build (56 MB). F-Droid
  users get the right-sized APK automatically. Nothing else changed.

## [1.8.1] - 2026-08-24

### Added
- An alarm can carry a task in your own words. The label used to be whatever
  the place was called, so "Buy medicine" arrived as the name of the pharmacy.
  The picker now has a field for it, left blank with the place name as its
  hint — nothing to clear before typing, and nothing for the address lookup to
  overwrite a moment later if you were mid-sentence.
- Alarms can repeat: once, every day, or on the weekdays you choose. A
  repeating alarm stays armed after it rings, so a commute or a standing
  errand is set once rather than every morning.

  It rings once per day on each day it is set for. Leaving the area and
  coming back the same afternoon does not ring it again, and an alarm you are
  already sitting inside when its day comes round still waits until you have
  actually arrived.

### Changed
- The app is described by what it does rather than only by one use of it. It
  was "helps you wake up at the right place", which tells someone looking for
  a location-based reminder that this is not their app. It is the same
  mechanism either way.
- The About screen links to GitHub only; the author's email address and
  personal website are no longer published in the app.
- The store listing promised "errands, as a nudge" a few lines above "a real
  alarm, not a quiet notification". Both could not be true. Every alarm is a
  full alarm, errands included, and the listing now says so.

### Fixed
- Release notes are no longer truncated. Both stores cut the What's New text
  off at 500 characters without warning, and four entries were over it —
  1.8.0's worst of all, at 734. The limit is checked in the build now.

## [1.8.0] - 2026-08-23

### Fixed
- Zooming the map out quickly could leave it frozen and take the app down with
  it. flutter_map turns a pinch into a zoom with `log(scale)`, and its only
  guard is a clamp against the map's own zoom limits — which this app had
  never set, making the clamp a no-op. A fast enough gesture reports a scale
  of zero, `log(0)` is negative infinity, and that went straight into the
  camera: every projection then worked from a world of zero size, and the
  resulting NaN spread through the tile and marker maths until nothing could
  be drawn. Both maps now hold between zoom 2 and 19.
- The picker's radius circle drifted away from the centre crosshair while the
  map was being dragged, then jumped back a moment after it stopped. The
  circle was drawn at the last centre the screen had been told about, and it
  was only told once the address lookup fired. It now follows the map itself,
  so the circle and the pin never disagree about where the alarm will go.
- One unreadable saved alarm — written by an older build, or truncated by the
  system killing the app mid-write — took the whole list with it and left the
  app on its loading spinner permanently. Bad records are skipped now, and
  startup can no longer be stopped by anything it reads.
- A permission check that the platform refused to answer had the same effect,
  on the launch screen. Any single check that fails is now read as "not
  granted" instead of stopping the screen from loading.
- The alarm test on the reliability screen said "lock your phone now" even
  when scheduling the test had been refused, which is the one screen where a
  silent failure is worst. It now says what went wrong.
- Deleting an alarm, tapping Contact on the About screen with no mail app set
  up, and opening a vendor settings screen that does not exist could each
  throw where nothing was catching.
- The topographic map went blank above zoom 17 rather than blurry.
  OpenTopoMap does not publish tiles past that level, and the app had not
  said so, so it kept asking for tiles that will never exist.

### Changed
- The blue from the launcher icon is now the app's accent everywhere, in both
  light and dark themes. It was already the seed for the colour scheme, but
  Material treats a seed as a hue to harmonise rather than a colour to
  reproduce, so the blue on screen never actually matched the icon. Surfaces
  are still Material's generated tonal greys; the accent roles are now the
  icon's own blue, lightened for dark mode so it can carry text.

  It shows up on the alarm switches, the "Add alarm" button, the theme
  picker, section labels, links and the About screen's app mark. The two
  small map buttons deliberately went the other way — white with a blue
  glyph — so that only one control on the map reads as the primary action.
- Map tiles are darkened with a single filter over the whole layer instead of
  one per tile. A colour filter allocates an offscreen buffer, and doing that
  per tile meant dozens of them every frame of a pan or a pinch, at exactly
  the moment there was least headroom.
- Tile requests are capped at six connections at a time with a bounded
  connect attempt, so a flung gesture cannot put a socket in flight per tile.

## [1.7.1] - 2026-08-23

### Fixed
- Phones the app did not recognise were told they were fine. The reliability
  screen printed a fixed sentence saying the manufacturer follows Android's
  standard background rules, which is exactly what is not known about a brand
  the app has never heard of. It also hid the fallback advice, which was the
  only guidance available to those users. The real note is shown now.

### Added
- Phone-specific advice for around fifteen more manufacturers: TCL and
  Alcatel, HTC, Sharp and Kyocera, Amazon's Fire OS, the MediaTek-based
  budget brands (Ulefone, Doogee, Blackview, Cubot, Umidigi, Oukitel), and a
  group covering Walton, Symphony, Lava, Micromax, Karbonn, BLU, Wiko and
  others. Around forty-five brands are now named, up from thirty.

  The MediaTek entry matters most of the new ones. Those phones ship
  DuraSpeed, which closes background apps, sits outside Android's own battery
  settings, and is switched on by default. It cannot be found unless you know
  its name.

  Phones in the grouped entry show their own brand rather than a label
  invented to cover a dozen unrelated makers.
- Translations now need one file and no tooling. Everything the app says
  lives in `locale/<code>.yaml`, and a generator turns it into the three
  formats the app actually reads: Dart for the screens, Android resources for
  the alarm, and the F-Droid listing. Adding a language means copying
  `locale/en.yaml`, translating the right-hand side, and nothing else.

  No new dependencies, and the generator never runs during a build. Its
  output is committed and CI only checks it still matches its source, so the
  reproducible build is untouched.

  The alarm's text and the store listing have moved across, leaving no
  hardcoded user-facing text in the Android side at all. The app's own
  screens follow file by file; anything not yet moved still works exactly as
  before.
- `docs/LANGUAGE.md` lists all 305 strings in the app in one table, ready to
  be filled in by hand and turned into a language file.

## [1.7.0] - 2026-08-23

### Fixed
- With two alarms armed, the second could stay silent for the whole journey
  and then ring on the way back past it. Two separate faults each caused
  exactly that, and both are fixed.

  The first was arrival state living in memory. An alarm rings on crossing
  *into* its radius, so one set for where you are standing has to wait until
  you leave and return, and deciding that needs a record of where you have
  been. That record was two fields on the watch service. The service is
  restarted automatically if Android kills it, which aggressive battery
  managers do routinely and most of all right after a full-screen alarm takes
  over the phone. It came back with the record erased, so the next location
  fix looked like the first one ever taken, and any alarm you were already
  approaching was filed as "we started inside this one" and held back until
  the next time you left its radius. The record is now saved to disk.

  The second was a second arrival landing while the first alarm was still
  ringing. It was discarded outright, and because the alarm is only removed
  from the armed list further along, it was left armed as well: silently
  swallowed, then rung on re-entry. Arrivals now fold into the ring already
  in progress, name both stops, and restart the ten-minute cutoff from the
  newer arrival.
- Vibration was suppressed by Do Not Disturb and the silent profile. It did
  not declare itself as an alarm, so Android treated it as an ordinary
  notification buzz and muted it — leaving the phone playing the tone while
  sitting perfectly still in a pocket, which is the exact case vibration
  exists for. It now also uses the current vibrator API on Android 12 and
  above, and checks the phone has a vibrator before trying.
- Messages appeared in the middle of the map and looked stuck there. A
  floating message is laid out above whatever sits in the corner button slot,
  and that slot held a column of three buttons rather than one, which pushed
  every message a quarter of the way up the screen. Messages also queued
  behind each other, so a burst played back one at a time long after the
  action that caused it. Only one shows at a time now, at the bottom, for at
  most five seconds.
- Tapping the search bar took two taps to start typing. The first opened the
  search screen with the field unfocused, so the keyboard needed a second tap
  on a field you had in effect already tapped. It now opens ready to type.
  "Add alarm" still opens on the map, since that asks for a place rather than
  a name.

### Added
- Location checks now account for how fast you are moving. The intervals were
  based on distance alone, which assumes a speed — and on a highway coach or
  an intercity train it assumes far too low a one. At 108 km/h the app could
  travel 600 m between two checks, enough to cross a small alarm area without
  ever noticing. Where the phone reports a speed, the interval is also worked
  out from how long is left until arrival, and the tighter of the two wins.
- The alarm area now opens wider than 500 m when you set an alarm while
  already travelling fast, and says why. Above 90 km/h it starts at 1 km,
  above 50 at 500 m, above 25 at 300 m. Drag it back below that and it warns
  you the alarm may pass your stop between checks.

### Documentation
- `docs/LOCALISATION.md` records what adding a language would take: the
  inventory of every translatable string, where each has to live, and the
  parts that are not just moving text.

## [1.6.16] - 2026-08-22

### Fixed
- The saved-location pin drew as a lopsided blob rather than a teardrop. Its
  head's arc swept the wrong way round the circle: from the right tangent
  point it ran 240 degrees clockwise, which ends at the top of the head rather
  than at the left tangent, so the arc crossed the body and closing the path
  cut a straight chord across the head. It has been malformed since the pin
  was written.
- The map style and locate buttons sat inset from the screen edge. The column
  holding them centres its children, and the wide "Add alarm" button set the
  column's width, so the two small buttons were pulled inward. All three now
  align to the edge.
- The map controls stayed pinned over the alarm list once it was dragged open.
  They now follow the sheet while it is near its resting size and fade out
  past the point where the list owns the screen.

## [1.6.15] - 2026-08-22

### Fixed
- The map pin drew as two overlapping markers on some phones. Its shadow used
  `Canvas.drawShadow`, Material's elevation primitive, which rasterises
  differently per backend and lands under Impeller as a hard offset silhouette
  rather than a blur. It is now a blurred copy of the same shape, which
  renders the same everywhere.
- A map tile that failed to load stayed blank until the app was restarted, so
  switching between wifi and mobile data could not recover it: the handover
  kills requests in flight and nothing tried again. Tiles now retry, with a
  widening delay, and failed ones are evicted so returning to an area fetches
  them afresh. 429 is deliberately not retried, since OpenStreetMap's tile
  policy treats it as a request to back off.

### Added
- Humanitarian, Topographic and Cycle map styles alongside the standard one,
  remembered per device and shared by both map screens.

> No satellite view, and the style sheet says why. Every provider of satellite
> imagery is a closed service, so offering one would mean depending on
> something users cannot inspect, for a feature a location alarm does not
> need.

## [1.6.14] - 2026-08-21

### Changed
- Releases are compiled inside F-Droid's own buildserver container, at the
  same paths F-Droid uses. Matching versions individually was not enough:
  with the NDK, CMake, Flutter, build path, package cache and locked
  dependencies all provably identical, one library still differed. Sharing
  the image removes the remaining variables, the operating system and its
  libraries among them, in one step rather than one release at a time.

## [1.6.12] - 2026-08-21

### Changed
- Releases are built with `PUB_CACHE` inside the project rather than in the
  home directory, matching where F-Droid puts it. `libdartjni.so` is the one
  library compiled from sources that live in the package cache, and the one
  file that would not reproduce. Everything else was already aligned: the
  logs on both sides show the same NDK r28c, the same CMake 3.22.1, the same
  Flutter, the same build path and the same locked dependencies.

## [1.6.11] - 2026-08-21

### Changed
- The Android NDK version is pinned explicitly rather than left to whatever
  Flutter defaults to, and the build environment points at that same copy.
  F-Droid's rebuild of 1.6.10 matched byte for byte everywhere except
  `libdartjni.so`, the one library compiled from native source by Dart's
  build-hook mechanism. That hook takes its toolchain from the environment
  rather than from Gradle's `ndkVersion`, and the two build machines offer
  different defaults, so the same source could go through different
  compilers.

## [1.6.10] - 2026-08-21

### Fixed
- `pubspec.lock` had drifted badly out of step with `pubspec.yaml`. It still
  named geolocator and google_maps_flutter, both dropped in 1.6.0 along with
  Play Services, while missing flutter_map, latlong2, url_launcher,
  package_info_plus and shared_preferences, which the app actually uses.
  Nothing caught it because the build ran a plain `pub get`, which resolves
  whatever it likes and rewrites the file in place, so the stale copy was
  never read. Builds now enforce the lockfile, which pins every dependency
  to an exact version and makes two builds of the same commit resolve
  identically.

## [1.6.9] - 2026-08-21

### Changed
- The Flutter version used to build releases is pinned rather than tracking
  whatever the stable channel happens to be that week. This is what makes the
  build reproducible: F-Droid rebuilds the app from source and compares the
  result byte for byte, and a compiler that changes underneath would make the
  two differ for no visible reason.

Once reproducible builds are verified, F-Droid can publish this project's own
signed APK instead of re-signing with its key, which means the GitHub and
F-Droid builds become interchangeable and you can move between them without
uninstalling.

## [1.6.8] - 2026-08-21

### Added
- A Free Palestine banner at the end of the About screen, linking to
  Revolutionary Papers. It sits on a light card rather than directly on the
  surface, because the artwork is dark ink on a transparent background and
  would otherwise be close to invisible in dark mode.

No change to how alarms work in this version.

## [1.6.7] - 2026-08-21

### Added
- Every tagged release is scanned by VirusTotal before the GitHub Release is
  created, so a build that looks like malware is never published. The verdict,
  a link to the full report and the APK's SHA-256 go into the release notes, a
  [scan log](docs/SECURITY-SCAN.md) and a README badge. The hash is carried
  alongside the verdict throughout: a clean report proves something about a
  file, and only the hash proves it was the one you downloaded.

No change to the app itself in this version.

## [1.6.6] — 2026-08-21

### Fixed
- Releases are signed with a real key. `build.gradle.kts` falls back to
  debug signing when no keystore is configured, so that a fresh clone can
  still run `flutter build apk --release` — but nothing checked whether CI
  was taking that path, and it was: no signing secrets had ever been set,
  so every release through 1.6.5 was signed with Android's debug key.
  That key ships identically with every SDK install, so it identified
  nobody and let anyone sign an update Android would accept in place.
  Tagged builds now fail if a signing secret is missing, and read the
  certificate back out of the finished APK to prove the debug key was not
  used.

> **Upgrading from an earlier GitHub build requires uninstalling it
> first.** Android refuses updates signed with a different key. Saved
> alarms will be lost. This does not affect F-Droid, which signs its own
> builds.

## [1.6.5] — 2026-08-20

### Fixed
- An alarm armed while location was switched off never watched anything.
  `requestUpdates()` found no enabled provider and returned early, but
  the service still reported itself as watching, so the watchdog saw a
  healthy watcher and never retried — and with no listener registered,
  the provider-enabled callback could not fire when location came back.
  The service sat in the foreground claiming to watch while nothing
  could trigger. "Alive" and "actually receiving fixes" are now tracked
  separately, the watchdog restarts on either, the provider callbacks
  are implemented, and the state is visible instead of silent.
- Coarse fixes could ring the alarm kilometres early: arrival compared
  raw distance and ignored `Location.accuracy` — already being read and
  then discarded — so a cell-tower fix good to ~2 km satisfied a 200 m
  radius. A fix must now be precise enough to place you inside the
  radius, floored at 500 m, since a missed stop is worse than an early
  one.
- "Centre on my location" read only the platform's cached fix, which is
  null after a reboot or fresh install — the button did nothing, with no
  feedback — and otherwise could be hours out of date. It now requests a
  real fix, falls back to the cache after 8 s, shows progress, and
  explains failure.

### Changed
- The blue dot draws its actual accuracy, instead of a fixed-size circle
  implying a precision it may not have at the same scale as the radius
  people choose.
- AGP's dependency-metadata block is no longer stamped into the APK. It
  is encrypted to a Google key, so it is unreadable and unreproducible
  by anyone else — unwanted in a package that is otherwise entirely free
  software, and something F-Droid's scanner inspects.
- The Nominatim `User-Agent` reports the real version; it had been
  hardcoded to 1.0 since well before 1.6.x.
- The README download button points at the GitHub Release asset rather
  than a copy committed into the repository, which kept a ~53 MB binary
  in history per release and could not be counted.

## [1.6.4] — 2026-08-20

### Fixed
- 1.6.3 narrowed the keep rule for Flutter's deferred-components manager,
  which dropped 1 of the 6 flagged Play Core classes but missed 5:
  `FlutterPlayStoreSplitApplication` — a separate Flutter class that
  extends Play Core's `SplitCompatApplication` and directly constructs
  a `PlayStoreDeferredComponentManager` in its startup code — was still
  matched by the general keep rule, which kept it and everything it
  reaches. This app's manifest never uses that class, so it's now
  excluded too.

## [1.6.3] — 2026-08-20

### Fixed
- 1.6.2's fix for the Play Core classes didn't work: they're compiled
  directly into Flutter's own engine artifact, not pulled in as a
  separate dependency, so excluding a Gradle dependency group had
  nothing to act on. The real cause was a blanket ProGuard keep rule for
  `io.flutter.**`, which forced R8 to preserve Flutter's unused
  deferred-components manager — and, with it, the Play Core classes its
  fields and methods are typed with. That rule now carves the manager
  out explicitly, so R8 is free to drop it and everything it pulled in.

## [1.6.2] — 2026-08-20

### Fixed
- The release build carried real, unused Google Play Core classes,
  pulled in transitively by Flutter's own embedding artifact to support
  optional dynamic-feature delivery. A `-dontwarn` rule kept R8 from
  erroring on the dangling reference but never stopped Gradle from
  bundling the actual classes, which F-Droid's non-free-code scanner
  flags regardless of whether the app calls them. The dependency group
  is now excluded outright so nothing from it enters the build.

## [1.6.1] — 2026-08-20

### Fixed
- The About screen still said the app "uses Android's built-in geofencing",
  which stopped being true in 1.6.0 when geofencing was removed. It now
  describes what the app actually does and notes it carries no Google
  services.
- Device setup guidance had drifted: the native side flagged Meizu, Asus
  and LeEco as needing extra steps while the UI had none to show them, so
  those users saw a warning with only generic advice. Vendor names, steps
  and notes now come from a single table, so that cannot recur.
- Mixed British and American spellings of "optimization" across screens;
  now consistently American, matching Android's own English settings
  labels so the wording matches what users are hunting for.

### Added
- Honor listed separately from Huawei — its menus diverged after the split.
- Guidance for Meizu (Flyme), Asus (ZenUI), and Lenovo / ZTE / LeEco.
- Stock-Android manufacturers (Google, Motorola, Sony, Nokia, Nothing,
  Fairphone) are now recognised by name and told no extra setup is needed.

## [1.6.0] — 2026-08-19

### Changed
- **Removed all Google Play Services dependencies.** Location now uses the
  platform `LocationManager`, which on Android 12+ exposes the same fused
  provider natively. The `geolocator` package was also dropped, since it
  pulled Play Services in transitively.
- Play Services geofencing was removed rather than replaced. It was already
  the least reliable path — deferred by Doze on exactly the devices that
  need help most — and the foreground watcher was doing the real work.

### Added
- Works on devices with no Google services at all: post-2019 Huawei/Honor
  (HMS), and de-Googled ROMs such as LineageOS, /e/OS and GrapheneOS.
- Eligible for F-Droid, which rejects or flags non-free dependencies.

## [1.5.0] — 2026-08-15

### Added
- **Custom alarm sounds.** Pick any system ringtone, or an audio file of
  your own (mp3, m4a, ogg, wav, flac), with a preview button.
- Separate vibration toggle.
- F-Droid publication metadata, privacy policy and changelog.

### Fixed
- A custom sound that later becomes unreadable — file deleted, SD card
  removed, permission revoked — now falls back to the default alarm tone
  instead of leaving the alarm silent.

## [1.4.0] — 2026-08-15

### Added
- **Alarm reliability screen.** Detects the phone's manufacturer and shows
  the exact settings path for that model (Xiaomi autostart, Samsung
  never-sleeping apps, Oppo/Vivo/OnePlus/Huawei equivalents), with a deep
  link to the vendor screen.
- **Alarm self-test** that rings the real alarm after 15 seconds so it can
  be verified from a locked screen.
- **Watchdog** that restarts the location watcher if a vendor power manager
  kills it, and warns the user if even that is blocked.
- **Approach geofence** — a wide outer ring that wakes the watcher for the
  final approach, allowing much lazier polling on long journeys.

### Changed
- Material 3 pass across the app: consistent radii, elevation, touch
  targets, floating snackbars and predictive back.

## [1.3.0] — 2026-08-15

### Fixed
- **Alarms did not fire in the background.** Geofence transitions were
  being deferred by Doze and App Standby until the app was next opened,
  so the alarm stayed silent for an entire journey and then rang on
  launch. Added a foreground location service that keeps the process out
  of that idle state and detects arrival itself; Play Services geofencing
  is retained as a backup path.
- Battery optimisation is now a required permission rather than a
  suggestion, since it directly causes the deferral above.
- Map pins were anchored by their centre rather than their tip, so they
  appeared offset from the geofence circle.
- The app version shown in About was hardcoded and had drifted.

## [1.2.0] — 2026-08-15

### Fixed
- **The geofence receiver required a permission the sender could not
  hold**, which silently dropped every geofence broadcast. Alarms could
  never have fired.
- Service restarts with a null intent rang a phantom alarm for a
  destination the user never set.
- Geofences fired immediately when registered inside their own radius.
- Nothing stopped an unattended alarm; it now auto-stops after 10 minutes.

### Added
- Permission-loss banner, live distance to each alarm, undo on delete,
  tappable pins.

## [1.1.0] — 2026-08-15

### Added
- Destination search via OpenStreetMap Nominatim, replacing blind map
  tapping, with a centre-crosshair picker and live reverse geocoding.
- Navigation drawer with Settings and About.
- Light, dark and system themes.
- Four full-screen permission explanations shown before each request.

### Changed
- Replaced Google Maps with OpenStreetMap, removing the API key and
  billing account requirement entirely.

## [1.0.0] — 2026-08-15

### Added
- Initial release: native Android geofencing, foreground alarm service
  with looping audio on the alarm channel, full-screen lock-screen alarm,
  and geofence restoration after reboot.

[1.6.1]: https://github.com/zaifears/locreminder/releases/tag/v1.6.1
[1.6.0]: https://github.com/zaifears/locreminder/releases/tag/v1.6.0
[1.5.0]: https://github.com/zaifears/locreminder/releases/tag/v1.5.0
[1.4.0]: https://github.com/zaifears/locreminder/releases/tag/v1.4.0
[1.3.0]: https://github.com/zaifears/locreminder/releases/tag/v1.3.0
[1.2.0]: https://github.com/zaifears/locreminder/releases/tag/v1.2.0
[1.1.0]: https://github.com/zaifears/locreminder/releases/tag/v1.1.0
[1.0.0]: https://github.com/zaifears/locreminder/releases/tag/v1.0.0
