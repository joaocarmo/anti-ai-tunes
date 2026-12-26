# Roadmap

This file lists what comes next and in which order. It also records the product decisions that each increment builds on.

- What is done for users: [CHANGELOG.md](CHANGELOG.md).
- All finished work, internal included: the closed issues.
- What is being built now: the one open issue with the `increment` label.

[CONTRIBUTING.md](CONTRIBUTING.md) explains how increments work.

## Increments

| # | Version | Goal | Status |
|---|---|---|---|
| 0 | n/a | Repository bootstrap: docs and community files | Done |
| 1 | n/a | Spike on macOS 27.0.1 (see "Spike results") | Done |
| 2 | n/a | Working model docs, this roadmap, the increment issue form | Done |
| 3 | v0.1.0 | Walking skeleton: menu-bar app that shows the current artist and title. CI with the coverage gate. Signed releases. | Done |
| 4 | v0.2.0 | Skip AI artists from the default list. "Skipped X (AI)" notification. | Done |
| 5 | v0.3.0 | **Not AI** button: allow the artist and go back to the skipped song. | Done |
| 6 | v0.3.1 | Match more credit styles (`[feat. X]`, `{feat. X}`, `featuring X`, brackets inside names) and 1-character names. | Done |
| 7 | v0.4.0 | History of played songs. Best-effort dislike, with the result recorded. "Couldn't detect the artist" notification. Daily notification cap. | Done |
| 8 | v0.4.1 | **Not AI** goes back only from the song after the skip. | Done |
| 9 | v0.5.0 | Settings: launch at login, notification cap, dislike of songs the user rated. Notification-style warning. macOS 26 or later. The new views are checked with VoiceOver. | Done |
| 10 | v0.6.0 | Action on match (skip, pause or nothing), after a delay of 0 to 60 seconds. | Done |
| 11 | v0.7.0 | Subscribed lists: add, edit and remove lists, `csv` and `lines` formats. | Done |
| 12 | v0.8.0 | Manual control: mark as AI, report upstream, list of decisions. | Done |
| 13 | n/a | History archive. Dropped: see "Decisions and alternatives". | Dropped |
| 14 | v0.9.0 | JSON lists: a path to the names, an entry cap, a count of entries without a name. | Done |
| 15 | v0.10.0 | List registries: a registry of known lists, fetched on refresh, with lists turned on or off in Settings. Ours is the default registry, and users can add or remove registries. **Use All Lists** turns on every list. | Done |
| 16 | v0.11.0 | JSON filter: an optional condition on another field of the same entry, such as `confidence == "confirmed"`. It is set in the list sheet and in registry entries. The registry then offers Ammit's confirmed entries as a curated list. | Done |
| 17 | v0.12.0 | Polish: app icon, menu-bar icon, About panel with the version. | Done |
| 18 | v0.13.0 | Check for a newer release, with an off switch (no auto-update). | Done |
| 19 | v0.14.0 | Localisation in British English (`en-GB`) and European Portuguese (`pt-PT`). | Done |
| 20 | v0.15.0 | Store the song on **Mark as AI** decisions and add it to the upstream report. | Done |
| 21 | v0.15.1 | Interface fixes: clearer labels and layout in the menu and Settings. | Done |
| 22 | v1.0.0 | Stable release, after v0.15.1 runs for a while with no open bugs. | Planned |
| 23 | later | Experimental: "Suggest Less" through UI scripting, if macOS offers a reliable control. | Idea |
| 24 | later | A different action when only rule-based lists match, such as notify only. | Idea |
| 25 | later | Auto-update: download and install a new release. First check whether a download made by the app skips the Gatekeeper prompt. | Idea |

Increment 3 shipped as v0.1.1. The v0.1.0 release has no build attached (see CHANGELOG.md).

## Product decisions

| Topic | Decision |
|---|---|
| Platform | Swift menu-bar app, unsandboxed, macOS 26 or later. No paid services, accounts or APIs. |
| Track detection | The `com.apple.Music.playerInfo` distributed notification. No polling. One best-effort Apple Events read of the current song at launch, because Music announces only changes. |
| Track key | Normalised `Name + Artist + Album`. A notification without `Name` only updates the player state. Repeated notifications for the same key count once. |
| Matching | Case-fold, strip diacritics, keep dots, trim and collapse spaces. Split the artist on `, `, ` & `, ` x `, ` feat. `, ` ft. ` and ` featuring `. Also read featured names from the title: after `feat.`, `ft.` or `featuring`, inside `()`, `[]` or `{}`, or to the end of the title. Keep every non-blank listed name, however short. Match the whole string or any part. |
| Verdict | An `allow` decision excludes that part. A `skip` decision or a listed name triggers the action. |
| Action on match | `skip` (default), `pause` or `nothing`, after a delay of 0 to 60 seconds (default 0). Another song or **Not AI** in the menu cancels a pending action. If the user pauses or stops the song during the delay, the action waits until the same song plays again. The app acts only while the track key still matches. |
| Dislike | Best-effort, before every skip. The app sets `disliked`, reads it back and records the result. It never claims a dislike that did not stick. By default it also dislikes songs the user favourited or disliked, so **Not AI** can clear a dislike the user set. A setting (v0.5.0) chooses whether rated songs are left alone. All of it sits behind `MusicControlling.dislikeCurrentTrack()`, so a better method later changes only the adapter. |
| Undo (**Not AI**) | Store `allow` for each matched part. Go back with `previous track`. Wait 1 second. If the song after the skip still plays, send `previous track` once more. Stop after 2 calls. The app waits a fixed 1 second. It goes back only for the most recent action, while the song after it plays. **Not AI** finds that action by its song, so an older notification for the same song undoes it too. **Not AI** for another song is only allowed. After a pause, **Not AI** plays the song again while it is still current and paused. After nothing, it only allows. **Not AI** is in the notification and the menu, because banners disappear on a timer. Clear the dislike only if it stuck. |
| No artist | A song with a name but no artist gets 1 notification: "Couldn't detect the artist for <name>". |
| Notification cap | After N notifications (default 3) for the same key on one day, the app acts silently. 0 means no cap. Counts reset at local midnight and when a decision changes. The counts come from the history rows that got a notification. |
| Lists | Subscriptions with an `https` URL and a format (`csv` with a column, `lines`, or `json` with a JSONPath (RFC 9535) such as `$.artists[*].name`, which may filter entries; the older `artists[].name` form still works). An address that ends in `.csv`, `.txt` or `.json` sets the format in the form. A list has at most 100,000 names and 32 MB. A JSON entry without a name is skipped and counted. Refresh at launch, every 24 hours and on demand, with ETag. Default list: CennoxX `SpotifyAiArtists.csv`, which the default registry turns on. A failed refresh keeps the list's names and shows why. A list that lost more than half its names counts as failed, until the user saves it unchanged, or turns a registry's list off and on. The transform command was dropped in v0.7.0: `csv`, `lines` and, from v0.9.0, `json` cover the known lists, and it would have been the app's only shell surface. |
| Registries | A registry is a JSON file (`version`, an optional `name`, `lists`) that names lists with their address, format, field, licence, attribution, homepage, tier (`curated` or `heuristic`), the lists they include, and `isEnabledByDefault`. The default registry is `lists/registry.json` in this repository. The app adds it once, and a removed registry stays removed. Users add, edit and remove registries like lists. Each list has a switch. A list is on when the user's switch (`isEnabledByUser`) says so, or, while the user never switched it, when `isEnabledByDefault` says so. **Use All Lists** records "on" for every current list, and a 2nd click changes nothing. Each address is downloaded once, with the format of the first registry that names it. A list the user added by address stays when a registry turns the same address off. A list the registry drops goes. An entry the app can't read keeps its stored version. A registry that fails or needs a newer app keeps its stored lists, and so does a new registry address until it downloads. Registries have a 1 MB cap. |
| Updates | Check only, at launch and every 24 hours, on by default, with a switch in Settings › General. GitHub's latest-release endpoint, which skips drafts and pre-releases. The menu offers **Update to Version X.Y.Z…**, which opens the latest release page. No download, so no Gatekeeper question until auto-update. |
| History | 1 row per song played, all kept in `db.sqlite`. |
| Storage | SQLite through GRDB, in `~/Library/Application Support/AntiAITunes/`. Settings in `UserDefaults`. |
| Library songs | Treated like any other song. |
| Manual decisions | **Not AI** stores `allow` for each matched part, so "A & B" with A listed allows A. **Mark as AI** stores `skip` for the whole artist string, so marking "A & B" does not cover A alone. |
| Report upstream | Opens `https://github.com/CennoxX/spotify-ai-blocker/issues/new?template=ai-artist.yml&artist_name=<name>`. For an artist marked with **Mark as AI**, `other_reason` names the song that played, so the user knows which song to look up. That form also requires Spotify artist and track URLs, which the user adds by hand. |
| Notification settings | At launch, after the permission prompt and when the app becomes active, it reads `UNNotificationSettings`. If notifications are off or `alertStyle` is not `.alert`, the menu shows a button (**Turn On Notifications…** or **Make Notifications Persistent…**) that opens `x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=<bundle id>`. |
| Launch at login | `SMAppService.mainApp`, off by default. The user turns it on in Settings. The app never registers it on its own, as Apple recommends. |
| Default list storage | v0.2.x used a JSON cache file (`default-list.json`). From v0.3.0 the list lives in `db.sqlite`, and the old file is deleted. |
| Releases | Signed with one self-signed certificate. Not notarised. |
| Localisation (v0.14.0) | `en-GB` (the development region) and `pt-PT`. The core keeps its strings in `.lproj` folders and reads them with `NSLocalizedString(_:bundle: .module, comment:)`, because `String(localized:)` is missing on Linux. The app bundle also gets `en-GB.lproj` and `pt-PT.lproj` folders with an `InfoPlist.strings` that translates `NSAppleEventsUsageDescription`. Those folders also tell macOS which languages the app supports. Without them, macOS shows the core's strings in English only. A probe on the CI runner showed: other English variants get `en-GB`, `pt-BR` and `pt` get `pt-PT`, and other languages get `en-GB`. The tables are `.strings` files: String Catalogs need Xcode, and `.stringsdict` crashes Foundation on Linux, so code picks the plural form. The core uses semantic keys, and `App/` keeps SwiftUI's English-text keys. |

## List sources

Checked on 13 December 2026, for the JSON format and the registry.

| List | File | Names | Already on CennoxX | Licence | Notes |
|---|---|---|---|---|---|
| CennoxX[^2] | `SpotifyAiArtists.csv`, column `artist` | 11,465 | n/a | MIT | The default list. Its README names loved.music, Zoundhub and eye-wave as sources. |
| loved.music[^3] | `ai-artists.csv`, column `artist` | 2,210 | 2,208 | Data CC BY 4.0, attribution "loved.music" with a link to <https://loved.music> | Reviewed by hand. |
| Ammit[^4] | `extension/data/blocklist.json`, path `$.artists[?@.confidence == 'confirmed'].name` | 24,516 | 12,321 | GPL-3.0 | Checked again on 17 December 2026, after the build of 15 December. 16.3 MB. 108,538 entries, mostly YouTube channels without a name. Of the 25,050 entries with a name, 12,322 are `heuristic`, mostly from mankidev. Since v0.11.0 the registry keeps only the 12,728 `confirmed` entries (12,717 names, 555 not on CennoxX), as a curated list. |
| mankidev[^5] | `data/blocklist.json`, path `$.artists[*].name` | 13,671 | 1,936 | MIT | YouTube Music channels, scored by rules. Updated daily. |
| Zoundhub[^6] | none | n/a | n/a | MIT | The repository has no data file. |
| eye-wave[^7] | `ai-list.txt` | n/a | through CennoxX | GPL-3.0 | CennoxX includes it. |

## Spike results (macOS 27.0.1)

The spike ran on 18 November 2026 with streamed songs only.

- **Track data.** `playerInfo` has `Name`, `Artist`, `Album`, `Genre`, `Composer`, `Total Time` and `Player State`. It has no persistent ID and no store URL. `Total Time` can change for the same song.
- **Track IDs.** A streamed `current track` is a `URL track`. AppleScript gives it a `persistent ID`, a `database ID` and an `id`, but they last only until Music quits. Music numbers songs in the order they play, and gives the same song new IDs after a restart. None is an Apple Music catalogue ID, so they cannot identify a song or find its Spotify link. Checked on 24 December 2026.
- **Skip and back.** `next track` works. `previous track` first restarts the song if it has played for a few seconds. A second call then goes back.
- **Dislike.** `set disliked of current track to true` gives no error. Reading it back returns `false`, and the song's menu still offers "Suggest Less". Music ignores it.
- **Suggest Less.** It is not in the menu bar. It is only in the Now Playing bar and on each song row. The accessibility tree shows the row buttons ("More") only while the row is on screen. It shows no Now Playing button, and the Mini Player exposes none. A full-screen Music window is not visible to the accessibility API.
- **Accessibility permission.** On macOS 27 it is under Privacy & Security › Device Control and Data Access.
- **Launch read.** `get {name, artist, album} of current track` returned the streamed song. Reports say this failed on macOS 26.0, so the read stays best-effort.

## Decisions and alternatives

| Topic | Chosen | Rejected | Why |
|---|---|---|---|
| Packaging | SwiftPM executable and shell scripts | Xcode project, XcodeGen, swift-bundler | Plain-text build files that agents in a Linux sandbox can read and check. XcodeGen adds a tool everywhere. swift-bundler's last release is from 2022. |
| Universal build | One `swift build` per architecture, merged with `lipo` | One build with 2 `--arch` flags | Same build mode as `swift test`. Swift 6.4 builds every architecture into the same folder, so each thin binary is copied out first. |
| Signing | One self-signed certificate | Developer ID and notarisation, ad hoc | No paid membership. Ad hoc signatures change with every build, so macOS asks for permissions again. |
| Releases | Tag push creates a draft with assets, then publish | Upload after publishing | The repo uses immutable releases, which lock assets on publish. |
| CI steps | Shell steps for the keychain and `gh` for releases | Apple-Actions/import-codesign-certs, softprops/action-gh-release | GitHub's own signing guide uses the same commands. Fewer third-party actions handle secrets or a write token. |
| Action pinning | `actions.lock` from `gh actions-lock` | SHA pins in workflow files | GitHub's recommendation. It also covers transitive actions. |
| CI image | `xcode-27` runner with Xcode 27.2 | `macos-26` with Xcode 26.6 | Newest toolchain, same Swift (6.4.2) as the sandbox, so `swift format` agrees. The image is generally available since 15 October 2026.[^11] `macos-26` is the fallback. |
| Coverage gate | `scripts/coverage.sh` inside the required `test` check | GitHub Code Quality's coverage rule | Code Quality is paid per committer and needs a Cobertura report. |
| Dislike | AppleScript attempt with read-back | Apple Music API ratings, UI-scripted "Suggest Less" | The API needs a paid membership. The UI control is not reliably reachable (see the spike). |
| Test doubles | Hand-written fakes with one shared event log | Mockable and other macro libraries | Tests can check call order, with no dependency. Revisit above about 6 ports. |
| Persistence in v0.2.0 | JSON cache file | GRDB now | GRDB arrives with decisions in v0.3.0. GRDB on Linux is unofficial. |
| Query layer | Raw SQL through GRDB now. GRDB's query interface (`Codable` records, `enum Columns`) for all of `Store` at once, when the first query with dynamic filters or sorting arrives (v0.8.0 or later). Migrations stay SQL. | Point-Free's StructuredQueries and SQLiteData | Every query already runs in a test, so a wrong column fails `swift test`. The query interface comes with GRDB, so it adds no dependency. StructuredQueries is pre-1.0 and needs `swift-syntax`. SQLiteData has no Linux CI, adds about 10 packages, and reads the database from views, outside `Store`. |
| JSON filter | A filter inside the path, in RFC 9535 (JSONPath) syntax: `$.artists[?@.confidence == 'confirmed'].name`. The app's own parser for a subset, in a separate `JSONPath` target, checked by the JSONPath Compliance Test Suite. The older `artists[].name` form stays. | A separate filter field and column; SwiftPath or Sextant; a separate repository | A path needs no migration, and a changed path already counts as an edit. v0.10.0 rejects RFC paths, so it keeps its stored copy of a changed entry, while a separate key would be ignored and the whole of Ammit would download as curated. SwiftPath has 1 maintainer and adds non-RFC syntax. Sextant follows the older Goessner dialect and adds 4 packages. A separate repository waits for a 2nd consumer. The target keeps the parser apart from the app code, because the 2 change for different reasons. |
| Format detection | The address's file extension sets the form's format | The response's content type | GitHub serves CSV and JSON files as `text/plain` or `application/octet-stream`. |
| mankidev address | `raw.githubusercontent.com/.../main/data/blocklist.json` | `releases/latest/download/blocklist.json` | Same file. The raw address answers with an ETag from the host the default list uses. The release address redirects twice. |
| User switch | `isEnabledByUser`, nil until the user switches, and kept when the registry's default changes | The registry's default always wins (uBlock Origin), or the user's switch is cleared when it equals the default (Firefox prefs) | The user's choice should hold on every refresh. A list the user never switched still follows the registry. Firefox keeps the same 2 values per setting.[^8] uBlock Origin applies a changed default to every user.[^9] |
| A list the registry drops | The app drops it, even if the user turned it on | Keep it as the user's own list (uBlock Origin)[^9] | A registry can withdraw a bad list. |
| A registry's change to a list | Acts as an edit: the names go until the next download | Keep the old names until the new list downloads | Needs 2 rows per list during the change. Address changes are rare. |
| Registry signatures | None. `https` only. | Signed registries, as Flatpak pins a GPG key per remote[^10] | Registries hold data, not code. uBlock Origin and Pi-hole fetch lists over `https` without signatures. Adding a registry is the user's act of trust. |
| Default registry copy | Fetched only. A new database holds its default list. | A copy inside the app, as uBlock Origin ships | An offline first launch still runs with the CennoxX entry. A copy needs a SwiftPM resource and changes to `bundle.sh`. |
| `includes` storage | A JSON array in `TEXT` | A join table | `STRICT` tables have no array type, and the app reads it whole. |
| History storage | All rows in `db.sqlite` | An archive file for rows beyond the newest 1,000 | History grows by about 5 MB a year at 50 songs a day, and its only query uses an index. An archive does not limit disk use. It would make a History window read 2 files, and it needs a transaction across 2 files, which rules out WAL. If size or privacy matters later, a retention setting or **Clear History** limits what the app keeps. |

## Beyond the roadmap

- A History window: one row per song with the action taken, and buttons for **Not AI**, **Mark as AI** and **Report upstream**. It reads `db.sqlite`.
- A REST API on top of the core package. The package has no UI imports so that a server can use it.
- Other ways to reach the app. Today the app is only a menu bar extra, with no Dock icon and no other window. Apple's guidelines say that people, not the app, should decide whether the menu bar extra shows. They also suggest a second way to reach the app's functions, such as a Dock menu.[^1] The app follows neither yet.

[^1]: Apple, Human Interface Guidelines, "The menu bar", section "Menu bar extras". <https://developer.apple.com/design/human-interface-guidelines/the-menu-bar>
[^2]: CennoxX, "spotify-ai-blocker", README section "Data Sources" and `LICENSE` (MIT). <https://github.com/CennoxX/spotify-ai-blocker>
[^3]: loved.music, "loved-music-ai-artists", `LICENSE` (data CC BY 4.0, code MIT). <https://github.com/gounetmusic/loved-music-ai-artists/blob/main/LICENSE>
[^4]: CappyT, "Ammit", `LICENSE` (GPL-3.0) and `extension/data/blocklist.json`. <https://github.com/CappyT/ammit>
[^5]: mankidev, "aimusic-blocklist", `LICENSE` (MIT) and `data/blocklist.json`. <https://github.com/mankidev/aimusic-blocklist>
[^6]: xoundbyte, "zoundhub", `LICENSE.md` (MIT). <https://github.com/xoundbyte/zoundhub>
[^7]: eye-wave, "spotify-ai-blocklist", `LICENSE` (GPL-3.0). <https://github.com/eye-wave/spotify-ai-blocklist>
[^8]: Mozilla, libpref docs, `modules/libpref/docs/index.md`: "If a user value is set to the same value as the default value, the user value is removed, unless the pref is marked as *sticky*". <https://github.com/mozilla/gecko-dev/blob/master/modules/libpref/docs/index.md>
[^9]: uBlock Origin, `src/js/storage.js`, the `assets.json-updated` branch and `getAvailableLists`. <https://github.com/gorhill/uBlock/blob/master/src/js/storage.js>
[^10]: Flatpak, `flatpak remote-add` manual, `--gpg-import`. <https://github.com/flatpak/flatpak/blob/main/doc/flatpak-remote-add.xml>
[^11]: GitHub Changelog, "Xcode 27 runner image generally available", 15 October 2026. <https://github.blog/changelog/2026-10-15-xcode-27-runner-image-generally-available/>
