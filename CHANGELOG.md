# Changelog

All notable changes to this project are documented in this file.

The format is based on Keep a Changelog 1.1.0.[^1] This project follows Semantic Versioning 2.0.0.[^2]

## [Unreleased]

## [0.15.2] - 2026-12-30

### Changed

- Settings › Lists always shows each registry's lists, indented under it. Registries no longer collapse.

### Fixed

- Settings › Lists no longer sometimes shows a large gap above the first row.
- The rows in Settings › Lists no longer jump to the right when the pane opens.

## [0.15.1] - 2026-12-26

### Changed

- In Settings › General, "Do nothing" is now **Only notify**, because the app still sends a notification.
- Settings › Lists and Settings › Artists separate the details of each row with space, on up to 2 lines, in place of dots.
- In Settings › General, "No limit" for notifications comes after 10. Before, it came below 1.
- The **AI List** menu is now **AI Lists**.

### Fixed

- The login note and **Make Notifications Persistent…** (before: **Show Notifications as Alerts…**) use the names that System Settings shows on macOS 26.
- **Dislike songs you rated** is dimmed when the app pauses songs or only notifies, because the app dislikes a song only before a skip.
- The **+** and **−** buttons in Settings show tooltips.
- The warning about unsaved changes comes first in the menu and says what to do.
- The messages for removing a registry or a decision are clearer.

## [0.15.0] - 2026-12-25

### Added

- **Report…** adds the song that was playing when you chose **Mark as AI** to the form's notes. Artists you marked before this release get the song from your history, when it is there.

### Fixed

- The Settings window's toolbar keeps its background on every pane. In the Lists and Artists panes, the list now fills the pane.
- In the Lists pane, the **+** button is as tall as the buttons next to it. It now shows an arrow, because it opens a menu.

## [0.14.0] - 2026-12-24

### Added

- The app shows its text in European Portuguese when macOS prefers Portuguese. Other languages get British English.

### Fixed

- The Settings window's toolbar keeps its background on the General pane, as on the other panes.

## [0.13.0] - 2026-12-21

### Added

- The app checks GitHub for a newer release once a day. The menu then offers **Update to Version X.Y.Z…**. Turn this off in Settings › General.

## [0.12.0] - 2026-12-20

### Added

- An app icon and a menu-bar icon.
- **About Anti-AI Tunes** in the menu shows the version, the author and a link to the repository.

## [0.11.0] - 2026-12-17

### Added

- JSON paths use JSONPath (RFC 9535), such as `$.artists[*].name`, and can keep only matching entries, such as `$.artists[?@.confidence == 'confirmed'].name`. Paths such as `artists[].name` still work.

### Changed

- Ammit now offers only its confirmed entries, as a curated list.
- A path's `[*]` now also reads the values of an object, as JSONPath does.
- The list sheet suggests `$.artists[*].name` as the JSON path.

## [0.10.0] - 2026-12-17

### Added

- List registries. Settings › Lists shows this project's registry, which expands to show its lists, each with a switch. CennoxX is on from the start. Add, edit or remove other registries with **+** and **−**.
- **Use All Lists** turns on every list in every registry.
- The registry adds loved.music, Ammit and mankidev, which start off. Settings marks Ammit and mankidev as "Rule-based".
- Settings says when a list that is on already includes another list that is on.
- A JSON Schema for registry files, `lists/registry.schema.json`, so editors check a registry as you write it.

### Changed

- The default CennoxX list now belongs to the registry. It has a switch in place of **Edit…** and **−**. If you removed it, it stays off.
- A list can now be up to 32 MB. Its cap of 100,000 counts only names, so entries without a name no longer count.
- The Settings window is wider and taller.
- In Settings › Lists, **Edit List…** is now **Edit…**, because it also edits registries. **+** opens a menu with **Add List…** and **Add Registry…**.

## [0.9.0] - 2026-12-13

### Added

- JSON lists. Give the path to the names, such as `artists[].name`. Settings shows how many entries had no name.
- The list form picks the format from an address that ends in `.csv`, `.txt` or `.json`.

### Changed

- A list with more than 100,000 entries fails and keeps its previous names.
- Version 0.8.0 and earlier can no longer read the lists after this update.
- A CSV list whose address returns a web page now says so, in place of a missing column.

### Fixed

- The **+** and **−** buttons in Settings have the same height.

## [0.8.0] - 2026-12-13

### Added

- **Mark as AI** in the menu marks the current song's artist as AI. The app then acts on their songs like listed ones.
- An **Artists** pane in Settings lists the artists you marked as AI or Not AI. You can remove a decision there.
- **Report…** in the Artists pane opens the CennoxX form to add an AI artist to the community list.

### Changed

- A song's daily notification limit starts again when you mark its artist as AI.

### Fixed

- Removing the last list during the wait no longer lets the waiting action run.
- The app no longer skips a song that started just before it acted.

## [0.7.0] - 2026-12-13

### Added

- Settings has a Lists tab. Add, edit and remove AI-artist lists by URL.
- A list can be a CSV file with a named column, or a text file with 1 name per line.
- **Refresh Now**, in the menu and in Settings, checks every list at once.
- A list that fails to download or read shows why, in Settings and in the menu. The app keeps its last good names. A list that loses more than half its names at once is treated the same, until you save it again in Settings.

### Changed

- The **AI List** menu shows the total for all lists.

### Fixed

- A list refresh no longer pauses or skips the current song again after the app already acted on it.

## [0.6.0] - 2026-12-13

### Added

- Settings chooses what the app does with a song by an AI artist: skip it, pause it or do nothing. Skip is the default.
- Settings can make the app wait up to 60 seconds before it acts. During the wait, **Not AI** in the menu stops the action.
- **Not AI** after a pause plays the song again.

## [0.5.0] - 2026-12-11

### Added

- A Settings window. Open it from the menu.
- Settings can open the app at login.
- Settings sets how many notifications a song can get each day. 0 means no limit.
- Settings can leave songs you favourited or disliked alone. The app still skips them, but it does not dislike them.
- When notifications are off or close on their own, the menu offers **Turn On Notifications…** or **Show Notifications as Alerts…**. Either one opens the app's notification settings.

### Changed

- Anti-AI Tunes now needs macOS 26 or later.
- The **AI list** submenu is now **AI List**, as Apple's guidelines ask for menu items.

## [0.4.1] - 2026-12-04

### Fixed

- **Not AI** goes back a second time only while the song after the skip still plays. Before, a song change during its 1-second wait could send Music back from the wrong song.

## [0.4.0] - 2026-11-22

### Added

- The app records each song it hears and what it did, in its database.
- Before it skips a song, the app tries to dislike it. Music ignores this for streamed songs on recent macOS versions. **Not AI** removes a dislike that stuck.
- A notification when a song has no artist to check.
- After 3 notifications for the same song on one day, the app acts without notifying.

## [0.3.1] - 2026-11-22

### Fixed

- Skips featured AI artists in more credit styles, such as `[feat. X]` and `featuring X`, and AI artists with 1-character names.

## [0.3.0] - 2026-11-22

### Added

- **Not AI** in the skip notification and in the menu: allows the artist and goes back to the skipped song.

### Changed

- The AI list is stored in a database. The app downloads it again once after the update.

## [0.2.1] - 2026-11-21

### Changed

- The menu shows the AI list in an **AI list** submenu: the number of artists, when the list last changed and when the app last checked it.

### Fixed

- The list date showed the last check, labelled "updated", even when the list had not changed.

## [0.2.0] - 2026-11-21

### Added

- Skips songs by artists on the default AI-artist list, with a notification. There is no undo yet. To hear a song skipped by mistake, quit the app from its menu. **Not AI** arrives in 0.3.0.

## [0.1.1] - 2026-11-19

### Fixed

- Releases now include the signed app. The 0.1.0 release was published without it.

## [0.1.0] - 2026-11-19

### Added

- A menu-bar app that shows the artist and title playing in the Music app.
- Project documentation, community files and issue and pull request templates.
- A roadmap and an increment-based workflow for contributors.

[unreleased]: https://github.com/joaocarmo/anti-ai-tunes/compare/v0.15.2...HEAD
[0.15.2]: https://github.com/joaocarmo/anti-ai-tunes/compare/v0.15.1...v0.15.2
[0.15.1]: https://github.com/joaocarmo/anti-ai-tunes/compare/v0.15.0...v0.15.1
[0.15.0]: https://github.com/joaocarmo/anti-ai-tunes/compare/v0.14.0...v0.15.0
[0.14.0]: https://github.com/joaocarmo/anti-ai-tunes/compare/v0.13.0...v0.14.0
[0.13.0]: https://github.com/joaocarmo/anti-ai-tunes/compare/v0.12.0...v0.13.0
[0.12.0]: https://github.com/joaocarmo/anti-ai-tunes/compare/v0.11.0...v0.12.0
[0.11.0]: https://github.com/joaocarmo/anti-ai-tunes/compare/v0.10.0...v0.11.0
[0.10.0]: https://github.com/joaocarmo/anti-ai-tunes/compare/v0.9.0...v0.10.0
[0.9.0]: https://github.com/joaocarmo/anti-ai-tunes/compare/v0.8.0...v0.9.0
[0.8.0]: https://github.com/joaocarmo/anti-ai-tunes/compare/v0.7.0...v0.8.0
[0.7.0]: https://github.com/joaocarmo/anti-ai-tunes/compare/v0.6.0...v0.7.0
[0.6.0]: https://github.com/joaocarmo/anti-ai-tunes/compare/v0.5.0...v0.6.0
[0.5.0]: https://github.com/joaocarmo/anti-ai-tunes/compare/v0.4.1...v0.5.0
[0.4.1]: https://github.com/joaocarmo/anti-ai-tunes/compare/v0.4.0...v0.4.1
[0.4.0]: https://github.com/joaocarmo/anti-ai-tunes/compare/v0.3.1...v0.4.0
[0.3.1]: https://github.com/joaocarmo/anti-ai-tunes/compare/v0.3.0...v0.3.1
[0.3.0]: https://github.com/joaocarmo/anti-ai-tunes/compare/v0.2.1...v0.3.0
[0.2.1]: https://github.com/joaocarmo/anti-ai-tunes/compare/v0.2.0...v0.2.1
[0.2.0]: https://github.com/joaocarmo/anti-ai-tunes/compare/v0.1.1...v0.2.0
[0.1.1]: https://github.com/joaocarmo/anti-ai-tunes/compare/v0.1.0...v0.1.1
[0.1.0]: https://github.com/joaocarmo/anti-ai-tunes/releases/tag/v0.1.0

[^1]: Keep a Changelog 1.1.0. <https://keepachangelog.com/en/1.1.0/>
[^2]: Semantic Versioning 2.0.0. <https://semver.org/spec/v2.0.0.html>
