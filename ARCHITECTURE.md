# Architecture

This file describes how Anti-AI Tunes is built and the rules the code must follow. It follows the ARCHITECTURE.md format: a short map of the code plus the rules that rarely change.[^1] Find code with symbol search. This file names types without links, because links go stale.

Update this file when an invariant or a boundary changes.

## Bird's-eye view

The Music app posts a distributed notification, `com.apple.Music.playerInfo`, whenever the track changes. The app turns it into a `PlayerEvent`. It normalises the artist and splits collaborations into parts. Then it checks each part against the subscribed AI lists and the user's own decisions.

On a match, the app runs the configured action through Apple Events. The default action is to skip the track. Before the skip, the app tries to dislike the track and reads the result back. On macOS 27, Music ignores this for streamed songs, so the history records whether it stuck. The app records a row in its history and posts a notification with a **Not AI** button. That button undoes the action and allows the artist from then on.

```text
Music.app --playerInfo--> MusicObserverAdapter --PlayerEvent--> MatchCoordinator
                                                                   |-- Verdict (Track.artistParts(), listed artists, decisions)
                                                                   |-- MusicControlling --Apple Events--> Music.app
                                                                   |-- Notifying --> notification with "Not AI"
                                                                   '-- Store --> SQLite (history, decisions)

SourceRefresher --HTTP + ETag--> RegistryFile --> Store (registries, their lists and the user's switches)
                |-- sync: 1 source per address that is on
                '--HTTP + ETag--> SourceFormat (csv, lines or json) --> Store (listed artists)

UpdateChecker --HTTP--> GitHub's latest release (tag_name) --> menu item
```

## Codemap

### `AntiAITunesCore` (Swift package)

All logic lives here. It has no UI code.

- `Normalizer`: case-folds, strips diacritics, trims and collapses whitespace. Keeps dots.
- `Track.artistParts()`: normalises the artist and splits it on `, `, ` & `, ` x `, ` feat. `, ` ft. ` and ` featuring `. Also reads featured names from the title, after `feat.`, `ft.` or `featuring`: inside `()`, `[]` or `{}` up to the matching bracket, or without a bracket up to the end. Brackets inside a name stay in it.
- `Verdict`: the parts that are on a list or marked as AI, and not allowed.
- `Decision`: the user's choice about 1 normalised name: AI (**Mark as AI**) or Not AI (**Not AI**), with the name as Music showed it and the date. It gives the Artists pane its text, and for AI the address of the CennoxX form that suggests the artist for the community list, with `artist_name` filled in.
- `PlayerEvent` and `Track`: parse the `playerInfo` dictionary and the launch read. A message without `Name` is a state-only event. `Track.key` joins the normalised `Name`, `Artist` and `Album`, because streamed songs carry no persistent ID.
- `NowPlaying`: applies events to the current state and reports when a different song starts, so repeats count once.
- `MatchCoordinator`: the core flow. It owns `NowPlaying` and checks each song once, the first time it plays. It records 1 `play` row per song. It sends Apple Events only while `MusicControlling.isRunning` is true.
  - **Action.** On a match, it runs the action from `AppSettings` (skip, pause or nothing) and notifies. Before a skip it tries the dislike. When the settings leave rated songs alone, the dislike call leaves a song the user favourited or disliked as it is.
  - **Notifications.** A song without an artist and without a match gets a notification that says so. A play gets at most 1 notification. A song gets at most the `AppSettings` cap on one local day (default 3, 0 means no limit), counted from its `play` rows. The cap counts from local midnight, or from the newest decision on the matched parts when that is later. The calendar for the local day is passed in.
  - **Latest song.** It acts on the key of the latest `playerInfo` it has received (invariant 6). After a click or a list change, a newer `playerInfo` may still wait in the queue. So before a skip, the dislike script checks the song, and when another song plays the app does nothing. A pause has no such check.
  - **Delay.** With a delay, it keeps the match as `pending` and sleeps through `TimeSource`. After the delay it acts only if the song still has the matched key and plays. A pause or a stop holds the action until the same song plays again. Another song, **Not AI**, or a recheck that no longer matches cancels it. The menu offers **Not AI** for the pending match through `undoable`.
  - **Rechecks.** A recheck does not repeat an action that already ran on the current play. A new play of the same song is checked again. With no list names and no marks, a check cancels a pending action.
  - **Decisions.** It keeps the user's decisions in memory and in `Store`, so they also hold for the session when the database cannot open. **Mark as AI** marks the whole artist of the song the menu shows, then checks the current song again, so a song still playing gets the action, even after **Not AI** on the same play. Removing a decision also checks the current song again.
  - **Not AI.** It allows every matched part. It finds the action to undo by track key, so a menu item from before the delay ended still undoes the action. For the most recent skip, and only while the song after it plays, it also sends `previous track`, waits 1 second, and sends it once more if the song after the skip still plays. The first call may only restart the current song. If the dislike stuck, it clears it the next time the skipped song plays while the app runs, for any skip, because the call acts on the current song. After a pause, **Not AI** plays the song again while it is still current and paused. After nothing, it only allows.
- `Skip` and `MatchAction`: the track key, matched parts, their display names (1 per part) and action (skip, pause or nothing) of a match, and the notification payload that brings them back to **Not AI**, even after a relaunch.
- `CSVNames`: parses a `csv` body (RFC 4180) and returns the normalised names in a named column. Drops blank names.
- `JSONNames`: parses a `json` body and returns the normalised names at a path. A path is a JSONPath query (RFC 9535)[^18] that `JSONPath` reads, such as `$.artists[*].name` or `$.artists[?@.confidence == 'confirmed'].name`. The older form, such as `artists[].name`, joins keys with `.` and writes `[]` for `[*]`, so stored paths need no migration. A path that starts with `$` is read as JSONPath, so an older path whose first key starts with `$` no longer works. A path needs at least 1 `[*]` or filter. `JSONNames` runs the path without its last name and reads that name from each entry. An entry without a string name, or with a blank one, is skipped and counted. An entry that a filter leaves out is not counted. When the part of the path before the first `[*]` or filter selects no array or object, the list has no such field. A body that is not JSON fails with its own error.
- `SourceFormat`: `csv` (a named column, through `CSVNames`), `lines` (1 name per line) or `json` (a path, through `JSONNames`). `lines` keeps every non-blank line, including lines that start with `#`, because real artist names do. It drops a leading byte order mark. Every format rejects a body that starts with `<!doctype` or `<html`, in any case, as a web page. A file extension (`.csv`, `.txt`, `.json`) maps to a format. The list form switches to it when an edit changes the extension, and keeps the user's choice otherwise.
- `Source`: a subscribed list with its address, format, field (the CSV column or JSON path), names, the count of entries without a name, ETag, and the times the names last changed and the host last answered. `isAddedByUser` is false for a list that a registry's switch added.
- `Registry` and `RegistryList`: a registry is a JSON file that names lists (`lists/registry.json` is the default one). Each list has an ID, name, address, format, field, licence, attribution, homepage, tier (`curated` or `heuristic`), the IDs of lists in the same registry it already includes, and `isEnabledByDefault`. The registry owns all of it. The user's switch is `isEnabledByUser`, nil while the list follows the registry. A list is on when `isEnabledByUser ?? isEnabledByDefault` is true. `RegistryFile.parse` reads file version 1. The registry's name is optional, and the Lists pane shows the host without it. It skips an invalid entry and returns its ID, and the first of 2 entries with the same ID or address counts. A newer version and a file without valid lists fail. `RegistryForm` holds the registry sheet's address. `lists/registry.schema.json` describes the file format as a JSON Schema, for registry authors and their editors. CI checks the default registry against it, and a test checks that its formats, tiers and required keys match what `RegistryFile.parse` reads.
- `SourceRefresher`: downloads every list with `If-None-Match` at launch, every 24 hours and on **Refresh Now**. It never runs 2 refreshes of all lists at once. It calls `onChange` only when a list's names change. It downloads only `https` addresses, even from a hand-edited database. When the database cannot open, it keeps the default list in memory, so matching still works. The `HTTPClient` adapter has a 15-second idle timeout, so a host that hangs does not hold up the other lists for long.
  - **Caps and failures.** A download has a 32 MB cap, and a list a cap of 100,000 names. Entries without a name don't count towards the name cap. Any failure keeps the list's stored names and records why, in memory, for the Settings window and the menu. It also rejects a list over the name cap, and a list that lost more than half its names. The user accepts the smaller list by saving a list they added unchanged, or by turning a registry's list off and on. Turning a list on downloads it again and accepts it, even when another registry's switch keeps its address on.
  - **Registries.** `refreshAll` first downloads each registry, with a 1 MB cap, then matches the lists to the switches (`sync`), then downloads the lists. A registry that fails, or that needs a newer app, keeps its stored lists, so the lists still download. A download carries the user's switches over to the lists with the same ID. An entry the app can't read, such as one with a typo or a newer format, keeps its stored version, so it removes no list. The registry then keeps no ETag, so a newer app downloads the whole file and reads the entry. A new registry address keeps the registry's lists until it downloads.
  - **`sync`.** It keeps 1 `source` row per address that is on, with the format and field of the first registry that names it. A list the user added counts for its address, and a switch never removes it. When the user removes it, or edits it to another address, while a registry turns its address on, the registry's list takes over the address. A removed list keeps its names when the registry reads it with the same format and field. Otherwise it goes, and the registry's version downloads. A registry's change to a list's format or field acts as an edit. A list that no registry turns on any more goes, even if the user turned it on. A switch, **Use All Lists**, and adding, editing or removing a registry also run `sync`, then download the new lists. **Use All Lists** records "on" as the user's choice for every current list.
  - **Lists pane.** `sections` gives the Lists pane: each registry with its lists, then the lists the user added. `removal(for:)` says whether the selected row can be removed and edited: a registry's list has only its switch.
  - **Changes during a download.** A download for a list that the user edited or removed meanwhile is dropped. Each download reads the list's current ETag, so a refresh of all lists never sends an ETag from before an edit.
  - **Forms.** It also adds, edits and removes lists. `SourceForm` holds the list sheet's fields, and `problem(_:)` says why a form cannot be saved: the address must be `https` with a host, a CSV list needs a column, a JSON list needs a valid path, and each address appears once. While the database cannot open, no form can be saved. An edit drops the list's names until its next download. A save without changes only downloads the list again, and accepts a list that lost more than half its names. The form lowercases the scheme and host, so the same list in other capitals counts as a duplicate.
- `UpdateChecker`: asks GitHub's latest-release endpoint for the newest published release at launch and every 24 hours, while `AppSettings` allows it. It reads only `tag_name` and compares versions by number. It reads no pre-release suffix, and release builds drop it from the version, so a user on a pre-release is not told about the release with the same numbers. A failed check keeps the last result. It gives the menu item's label, and the item opens a fixed address.
- `Store`: the GRDB database (`db.sqlite`), its migrations and all queries. "Data" describes the migrations. If the file cannot open, it saves nothing, and the menu says that changes are not saved.
- `AppSettings`: the user's settings, saved through `SettingsStorage` (`UserDefaults` in the app, memory in tests): the last Settings pane, the action on a match and its delay (0 to 60 seconds, in steps of 5), the notification cap (0 means no limit), whether songs the user favourited or disliked are disliked, and whether the app checks for updates. It also reads and sets the login item. It never registers the login item on its own: only the user turns it on, following Apple's guidance.[^16] When the system waits for the user's approval, or the change fails, it gives a note for the Settings window.
- `MenuState`: the view model. Views only render it. It offers **Mark as AI** for the current song, unless the artist is blank or already marked, or **Not AI** applies to the song. It also labels the notification button from `NotificationAccess`: **Turn On Notifications…** or **Make Notifications Persistent…**, which opens the app's page in Notification settings.
- `localized`: reads the core's string table (`Resources/<language>.lproj/Localizable.strings`) through `Bundle.module`. See "Localisation".
- Ports: `MusicControlling`, `Notifying`, `TimeSource`, `HTTPClient` and `LoginItem`. These protocols are the only way the package reaches the system. `MusicControlling` sends `next track`, `previous track`, `pause` and `play`. `HTTPBody.collect` enforces the response size cap for the `HTTPClient` adapter. `MusicControlling.dislikeCurrentTrack(name:artist:album:includeRated:)` dislikes the current song only if it is still the matched one, and returns the read-back as text, or nil on failure. Without `includeRated`, it leaves a song the user favourited or disliked alone and returns "rated". When another song plays, it returns "other song". It reads the rating only then, so the default path does not depend on it. `Dislike` maps the read-back to `.accepted`, `.ignored` or `.failed`, and "rated" to nil. A better dislike method later changes only the adapter.

### `JSONPath` (Swift package target)

A JSONPath query (RFC 9535)[^18] in a subset: the root `$`, name selectors (`.key`, `['key']`), the wildcard (`.*`, `[*]`) and a filter that compares 1 member of each child with a string, `[?@.key == 'text']`. It rejects any other query, including valid queries outside the subset. `[*]` and filters visit array elements and object member values, and strings compare by Unicode scalars, as the RFC says. It shares its types with `AntiAITunesCore` through `package` access and has no public API. It knows nothing of artists: `JSONNames` adds the older path form and the count of entries without a name. Its tests run the JSONPath Compliance Test Suite:[^19] every invalid query must fail, every accepted query must give the expected nodes, and the number of accepted queries is pinned, so a parser that rejects too much fails.

### `App/` (SwiftPM executable target `AntiAITunes`)

Thin adapters and views. The folder is excluded from coverage as a whole. `Package.swift` adds this target only on macOS, so the core package also builds and tests on Linux. There is no Xcode project: `scripts/bundle.sh` assembles and signs `AntiAITunes.app` from the binary, `Support/Info.plist`, `Support/AntiAITunes.entitlements`, the images and string tables in `Support/`, and the core's resource bundle.

- `AntiAITunesApp`: the `MenuBarExtra` and the Settings scene. `AppModel` wires the adapters into the package. The menu also offers **Not AI** for the pending match or the last action, because notification banners disappear on a timer.[^10]
- `MusicObserverAdapter`: subscribes to `com.apple.Music.playerInfo` through `DistributedNotificationCenter`.
- `MusicControllerAdapter`: implements `MusicControlling` with pre-compiled `NSAppleScript`. It also reads the current song at launch.
- `NotifierAdapter`: implements `Notifying` with `UNUserNotificationCenter`. It asks for permission at launch. As the notification delegate, it registers the **Not AI** action, shows notifications while the app is in front, and forwards the action. `AppModel` creates it in `App.init`, because Apple requires the delegate before the app finishes launching.[^9]
- `URLSessionHTTPClient` and `SystemClock`: implement `HTTPClient` and `TimeSource`.
- Views: the menu and the Settings window, with General, Lists and Artists panes. The Lists pane shows each registry as a row, with its lists and their switches indented under it, then the lists the user added. **+** offers **Add List…** and **Add Registry…**. The window reopens on the last pane viewed, and **Edit Lists…** in the menu opens the Lists pane.[^17] The Artists pane lists the decisions, removes one after a confirmation, and opens the report form in the browser with **Report…**. `MainAppLoginItem` adapts `SMAppService.mainApp` to the `LoginItem` port.[^2]

### Data

- `db.sqlite`: lists (`source`, `listedArtist`), registries (`registry`, `registryList`), decisions (`decision`) and history (`play`). The daily notification cap counts `play` rows, so it has no table of its own.

All files live in `~/Library/Application Support/AntiAITunes/`. Versions before 0.3.0 kept the default list in `default-list.json`. `Store` deletes that file.

Migrations:

- `v3` adds `format` and `csvColumn` to `source`. Existing lists get the column `artist`. A new database gets the default list once, so a list the user removed stays removed.
- `v4` adds `decision.label`, the name as Music showed it. Older decisions have none and show the normalised name.
- `v5` rebuilds `source` to allow the `json` format, with `field` in place of `csvColumn`, and adds `skipped`. Versions before 0.9.0 cannot read the lists afterwards.
- `v6` adds the registry tables, `source.isAddedByUser` and, once, the default registry with its CennoxX list. When the CennoxX list exists, the registry takes it over. When the user removed it, the registry's list starts off, so it stays removed.
- `v7` adds `decision.trackName` and `decision.trackAlbum`, the song that played on **Mark as AI**. It fills them on older AI decisions from the latest play up to the decision, when that play has the marked artist.

Removing a registry removes its lists and the user's switches for them (`ON DELETE CASCADE`). `registryList.includes` is a JSON array in `TEXT`, because `STRICT` tables have no array type and the app reads it whole.

Schema conventions:

1. Table and column names are English, singular and camelCase. Every table has an explicit primary key. A single-column key is an `INTEGER PRIMARY KEY` named `id`.[^11]
2. Unique values have a unique index. Relations use foreign keys, and child keys are indexed.[^11][^12]
3. Every table is `STRICT`.[^13] Closed value sets use `CHECK (x IN (…))`, listing only values the roadmap names.
4. Dates are UTC `TEXT` in GRDB's format, `YYYY-MM-DD HH:MM:SS.SSS`. Names are stored normalised, so comparisons are binary. History rows also keep the song's name, artist and album as Music shows them, and decisions keep the name, and the song on **Mark as AI**, as Music shows them.
5. `WITHOUT ROWID` only for composite keys with small rows.[^14]
6. Migrations are SQL strings that never use app types. A shipped migration never changes. Later needs add tables, columns or indexes.[^15]

## Invariants

MUST and MUST NOT have the meaning given in BCP 14 (RFC 2119 and RFC 8174).[^3][^4] They have this meaning only in capitals.

1. `AntiAITunesCore` and `JSONPath` MUST NOT import AppKit, SwiftUI or UserNotifications.
2. Code in `App/` MUST NOT contain logic. A branch that does more than forward a nil belongs in the package, with a test.
3. Package line coverage MUST be 100%, with no exclusions inside the package.
4. The app MUST NOT launch Music.app. Every Apple Event is sent only while Music.app is running.
5. Song changes MUST come from the `playerInfo` notification. The app MUST NOT poll Music with Apple Events. One best-effort read of the current song at launch is allowed, because Music announces only changes. That read can fail for songs outside the library on some macOS versions.[^5]
6. An action MUST run only if the matched track key equals the key of the latest `playerInfo`. This check MUST NOT use Apple Events.
7. A dislike attempt MUST run before `next track`. Otherwise it lands on the wrong track. The app MUST NOT report a dislike unless the read-back returns `true`.
8. A failed refresh MUST NOT delete existing data.
9. Code outside `Store` MUST NOT touch the database. Code outside `SourceRefresher` and `UpdateChecker` MUST NOT touch the network. The app MUST NOT start processes.
10. Time MUST come from `TimeSource`. Tests MUST NOT sleep.
11. A shipped migration MUST NOT change. Schema changes add a new migration.
12. The app MUST NOT use paid services, accounts or APIs.

## Boundaries

- **Package and system.** The package reaches the system only through the ports in the codemap and `SettingsStorage`. Tests use hand-written fakes that log every call to one shared event log, so a test can check call order.
- **Package and database.** `Store` owns the schema and every query. Other types get plain values.
- **Package and network.** `SourceRefresher` and `UpdateChecker` are the only network clients. `UpdateChecker` asks GitHub for the latest release. `SourceRefresher` downloads registries and lists. It sends `If-None-Match` and treats `304` as "no change". It accepts only `https` addresses.
- **App and package.** Adapters translate system types into package types and back. Views read `MenuState` and call package methods.

## Cross-cutting concerns

### Errors

Apple Event failures are best-effort, and the flow continues. A failed dislike is recorded as `failed` in its `play` row and still skips. When the dislike script finds another song, the app neither skips nor records an action. A rated song that the settings leave alone gets a null `dislike`. The other Apple Events report no error. Refresh failures keep the previous rows and show the error on the source.

### Time

All timers, delays and dates come from `TimeSource`. The notification cap counts per local calendar day.

### Persistence

GRDB handles the database and migrations. Lists and decisions are cached in memory, and updated with every write. History keeps every row.

### Testing

Every feature in the package ships with unit tests. CI fails below 100% line coverage. Faults such as a read-only directory or a failed download are injected, never waited for.

`RandomInputTests` sends random text to the readers of downloaded lists and song titles. It checks that no text stops the app, gives a blank name or changes a quoted CSV field. The text differs on every run. The test log shows `firstSeed`, which repeats a run.

Fixtures use real songs, with the artist, title and album as Apple Music shows them. The Velvet Sundown, "Dust on the Wind" (*Floating on Echoes*), is on the default list and plays the AI artist. System Of A Down, "Chop Suey!" (*Toxicity*), plays the human artist. A test never lists a real human artist as AI. When no real data fits, it uses a clearly fictional name.

### Security

The app is unsandboxed, because it sends Apple Events to Music.app. It declares `NSAppleEventsUsageDescription`[^6] and, with the hardened runtime, the `com.apple.security.automation.apple-events` entitlement.[^7] Downloaded lists are the main input from outside. The app reads them only as text or JSON data and runs no command on them. The 32 MB download cap bounds the work of parsing a list. The 100,000-name cap, checked after parsing, bounds the size of a list the app keeps. Registries are the other input from outside, with a 1 MB cap. Their JSON paths go through a parser that counts brackets and never recurses, so a long path can't exhaust the stack. Whoever controls a registry decides what the app downloads, for every list that is on and every list left at its default. A change to `lists/registry.json` therefore changes every install, so each one comes in its own PR. Registries hold data, not code, and the app fetches them over `https` without signatures, as filter-list tools do. Adding a registry is the user's choice to trust it. The update check reads only the tag of GitHub's latest release, with a 1 MB cap. The menu item opens a fixed address, so text from the response never becomes a link. **Report…** opens the CennoxX form in the user's browser. The app itself sends nothing there, and the user submits the form.

### Localisation

The app speaks British English (`en-GB`, the development region) and European Portuguese (`pt-PT`). Numbers and dates use `.formatted()`, so they follow the user's region.

- **The core** keeps its strings in `Sources/AntiAITunesCore/Resources/<language>.lproj/Localizable.strings` and reads them through `localized`, with semantic keys such as `menu.waiting`. Arguments are `%@` placeholders, filled with text that is already formatted. Sentences are whole, with positional placeholders where there are 2, so a translation can reorder them.
- **`App/`** keeps SwiftUI's default: each literal is a `LocalizedStringKey` whose key is the English text, looked up in `Support/<language>.lproj/Localizable.strings` through `Bundle.main`. Only `pt-PT` needs that table. A literal that is never translated, such as `https://`, uses `Text(verbatim:)`. Strings from the core reach views as `String`, which SwiftUI shows as they are.
- **`InfoPlist.strings`** in `Support/` translates `NSAppleEventsUsageDescription`. The `.lproj` folders in the app bundle also tell macOS which languages the app has. Without them, macOS shows the core's strings in English only.
- **The core's resource bundle** goes in `Contents/Resources`. Its accessor, generated by Swift Build, looks there first and stops the app when it finds no bundle. `bundle.sh` checks that the binary has that accessor, and verifies the signature.
- **The tables are `.strings` files in UTF-8.** Apple's String Catalog needs Xcode's tools, and the core builds on Linux. `.stringsdict` crashes Foundation on Linux (Swift 6.4.2), so code picks the plural form: `.one` for 1 and `.other` for the rest, which is the CLDR rule for whole numbers in both languages.[^20] A language with other plural rules needs `.stringsdict` first.
- **Translator comments** sit in the `en-GB` tables, because no tool extracts them from the code.
- **Tests** run in `en-GB` on Linux, whatever `LANG` says, and on macOS set to Portuguese, because the test runner has no `pt-PT` folder. They assert the English text. A missing `en-GB` key shows the key, and those tests fail. A test checks that `pt-PT` has exactly the core's `en-GB` keys with the same placeholders. Nothing checks the `App/` table: on a Mac, run the app with `-AppleLanguages "(pt-PT)" -NSShowNonLocalizedStrings YES` to find English left in the UI, and with `-NSDoubleLocalizedStrings YES` to find text cut off.[^21]
- **pt-PT** aims to follow the 1990 spelling agreement and the terms macOS uses in Portuguese. A native speaker reviews each change.

### Signing and releases

Releases are signed with one self-signed certificate. A stable signature lets macOS keep permissions across updates.[^8] The app is not notarised, so first launch needs **Open Anyway**. See the README.

### Platform risk

The `playerInfo` keys are undocumented. `PlayerEvent` is the only place that reads them. On macOS 27.0.1, Music ignores AppleScript dislikes for streamed songs.[^5] "Suggest Less" exists only in window controls that the accessibility API cannot reach reliably. ROADMAP.md has the spike details. The app therefore skips without relying on the dislike.

[^1]: Aleksey Kladov, "ARCHITECTURE.md", 6 February 2021. <https://matklad.github.io/2021/02/06/ARCHITECTURE.md.html>
[^2]: Apple Developer Documentation, `SMAppService.mainApp` (macOS 13.0+). <https://developer.apple.com/documentation/servicemanagement/smappservice/mainapp>
[^3]: RFC 2119, "Key words for use in RFCs to Indicate Requirement Levels". <https://www.rfc-editor.org/rfc/rfc2119>
[^4]: RFC 8174, "Ambiguity of Uppercase vs Lowercase in RFC 2119 Key Words". <https://www.rfc-editor.org/rfc/rfc8174>
[^5]: plmcgrn, "Setting favorite/suggest less keyboard shortcuts in Apple Music for Mac" (notes on macOS Tahoe). <https://gist.github.com/plmcgrn/5d908e576821b3e0a9e5d0c707316087> The project's own test on macOS 27.0.1 is in [ROADMAP.md](ROADMAP.md#spike-results-macos-2701).
[^6]: Apple Developer Documentation, `NSAppleEventsUsageDescription`. <https://developer.apple.com/documentation/bundleresources/information-property-list/nsappleeventsusagedescription>
[^7]: Apple Developer Documentation, `com.apple.security.automation.apple-events`. <https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.automation.apple-events>
[^8]: Barkeep, "Why macOS permissions vanish every time you rebuild your app". <https://barkeepmac.com/macos-permissions-lost-after-rebuild.html>
[^9]: Apple Developer Documentation, `UNUserNotificationCenterDelegate`. <https://developer.apple.com/documentation/usernotifications/unusernotificationcenterdelegate>
[^10]: Apple, Human Interface Guidelines, "Accessibility", section "Cognitive": "Minimize use of time-boxed interface elements." <https://developer.apple.com/design/human-interface-guidelines/accessibility>
[^11]: GRDB, "Database Schema Recommendations". <https://github.com/groue/GRDB.swift/blob/master/GRDB/Documentation.docc/DatabaseSchemaRecommendations.md>
[^12]: SQLite, "SQLite Foreign Key Support", section "Required and Suggested Database Indexes". <https://www.sqlite.org/foreignkeys.html>
[^13]: SQLite, "STRICT Tables". <https://www.sqlite.org/stricttables.html>
[^14]: SQLite, "The WITHOUT ROWID Optimization", section "When To Use WITHOUT ROWID". <https://www.sqlite.org/withoutrowid.html>
[^15]: GRDB, "Migrations", section "Good Practices for Defining Migrations". <https://github.com/groue/GRDB.swift/blob/master/GRDB/Documentation.docc/Migrations.md>
[^16]: Apple Developer Forums, "Honoring User's Changed Selection when Registering macOS MainApp with SMAppService", answer by Apple DTS. <https://developer.apple.com/forums/thread/760186>
[^17]: Apple, Human Interface Guidelines, "Settings", section "macOS". <https://developer.apple.com/design/human-interface-guidelines/settings>
[^18]: IETF, RFC 9535, "JSONPath: Query Expressions for JSON", February 2024. <https://www.rfc-editor.org/rfc/rfc9535>
[^19]: JSONPath Compliance Test Suite (BSD-2). A copy is in `Tests/JSONPathTests/cts/`, with its licence and the commit it came from. <https://github.com/jsonpath-standard/jsonpath-compliance-test-suite>
[^20]: Unicode CLDR, "Language Plural Rules". <https://www.unicode.org/cldr/charts/latest/supplemental/language_plural_rules.html>
[^21]: Apple Developer Documentation, "Testing localizations when running your app". <https://developer.apple.com/documentation/xcode/testing-localizations-when-running-your-app>
