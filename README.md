# Anti-AI Tunes

Anti-AI Tunes is a small menu-bar app for the Mac. It watches what plays in the Music app. If the artist is on a list of AI-generated artists, it skips the song. It also asks Apple Music to suggest less like it, where macOS allows this.

> **Status: early.** Version 0.13.0 skips or pauses songs by artists on the AI lists you subscribe to or that you mark as AI, or only tells you about them, after an optional wait. Lists can be CSV, text or JSON files. JSON lists use JSONPath, which can filter entries. Registries offer more lists, each with a switch. It records each song in a history. **Not AI**, in the notification or the menu, allows the artist and undoes the action. A Settings window sets the action, the wait, launch at login, the daily notification limit, whether songs you rated are disliked and the daily check for a newer version. Its Artists pane lists the artists you marked as AI or Not AI. Items marked *(planned)* are not built yet. [ROADMAP.md](ROADMAP.md) lists what is done and what comes next.

## Why

Apple Music has no way to block an artist. Apple labels AI music only when the label or distributor chooses to declare it.[^1] Community lists of AI artists exist, mostly for Spotify.[^2] This app uses those lists with the Music app on your Mac.

## Requirements

- A Mac with macOS 26 (Tahoe) or later.
- The Music app that comes with macOS.

## Languages

The app shows its text in European Portuguese when macOS prefers Portuguese, and in British English otherwise.

## Install

1. Download `AntiAITunes-<version>.zip` from the [latest release](https://github.com/joaocarmo/anti-ai-tunes/releases/latest). You can check the download with `shasum -a 256 -c AntiAITunes-<version>.zip.sha256`.
2. Unzip it and move `AntiAITunes.app` to your Applications folder.
3. Open the app for the first time. Apple has not checked (notarised) the app, so macOS blocks it at first.
   - Open the app once and close the warning. Go to System Settings › Privacy & Security and click **Open Anyway**.[^3] Apple says the button is there for about an hour after you try to open the app.[^4] If you don't see it, try to open the app again.
   - Or, in Terminal, run `xattr -dr com.apple.quarantine /Applications/AntiAITunes.app`.
4. Allow the app to control Music, and allow notifications.
5. Set the app's notification style to **Alerts**. If it is not, the menu shows **Show Notifications as Alerts…**.

When a newer release exists, the menu shows **Update to Version X.Y.Z…**, which opens the release page. To update, replace the app. Your permissions stay, because every release is signed with the same certificate. macOS blocks each new version once, because each download is checked again. To skip **Open Anyway**, run this in Terminal after you replace the app:

```sh
xattr -dr com.apple.quarantine /Applications/AntiAITunes.app
```

## How it works

- The Music app announces every new song. Anti-AI Tunes reads the artist from that announcement.
- It checks the artist against AI-artist lists. Settings › Lists shows each registry, which expands to show its lists, each with a switch. The CennoxX list is on from the start. Turn the others on, or click **Use All Lists** to turn them all on. You can also add your own lists by address, edit them or remove them. A list is a CSV file with a column of names, a text file with 1 name per line, or a JSON file with a path to the names, such as `$.artists[*].name`. A path can keep only some entries, such as `$.artists[?@.confidence == 'confirmed'].name`. The app checks every registry and list once a day, and **Refresh Now**, in the menu or in Settings, checks them at once. If a list fails, the app keeps its last names, and Settings says why. A list that loses more than half its names at once counts as failed, until you save it again in Settings. For a registry's list, turn it off and on again.
- On a match, it skips the song by default. Before a skip, it also tries to mark the song as "Suggest Less". In Settings, you can leave songs you favourited or disliked unmarked.
- In Settings, you can choose to pause the song or do nothing in place of a skip. You can also make the app wait up to 60 seconds before it acts.
- A notification tells you what happened. Click **Not AI** to undo it and allow the artist from then on. The menu offers **Not AI** for the last action too, and during the wait.
- **Mark as AI**, in the menu, marks the artist of the current song as AI. The app then acts on that song and on later songs by the artist, as it does for listed artists. It marks the artist as Music shows it, so marking "A & B" does not cover A alone.
- Settings › Artists lists the artists you marked as AI or Not AI. Remove a decision there to undo it. For an artist you marked as AI, **Report…** opens a form to suggest the artist for the CennoxX list, which the default list comes from. The form also asks for links to the artist and a song on Spotify, which you add yourself.
- Settings can open the app at login and limit how many notifications a song gets each day.

## AI lists

A registry is a file that names AI lists. The app comes with this project's registry, [`lists/registry.json`](lists/registry.json), at this address:

```text
https://raw.githubusercontent.com/joaocarmo/anti-ai-tunes/main/lists/registry.json
```

The registry decides each list's address, format and licence, and whether the list starts on. Your switches stay as you set them when the registry changes. A list you never switched follows the registry. If the registry drops a list, the app drops it too, even if you turned it on, so a bad list can be withdrawn.

In Settings › Lists, **+** › **Add Registry…** adds another registry, and **−** removes one. To reset a registry's lists to their defaults, remove the registry and add it again by its address. The app downloads each list from its owner and keeps no copy in this project.

A JSON path is a JSONPath query (RFC 9535)[^10] in this subset:

- `$` starts the path.
- `.key` or `['key']` reads a key.
- `[*]` or `.*` reads every element of an array, or every value of an object.
- `[?@.key == 'text']` reads the elements whose `key` is exactly `text`. Double quotes work too.

A path needs at least 1 `[*]` or filter. The app rejects any other JSONPath syntax, and quotes can't contain `\` or the quote itself. Paths such as `artists[].name`, from earlier versions, still work.

To write your own registry, follow [`lists/registry.schema.json`](lists/registry.schema.json), a JSON Schema. Add `"$schema": "https://raw.githubusercontent.com/joaocarmo/anti-ai-tunes/main/lists/registry.schema.json"` to your file, and editors such as VS Code check it as you type.

| List | Starts | Address | Format | Licence and attribution |
|---|---|---|---|---|
| CennoxX, [spotify-ai-blocker](https://github.com/CennoxX/spotify-ai-blocker) | On | `https://raw.githubusercontent.com/CennoxX/spotify-ai-blocker/main/SpotifyAiArtists.csv` | CSV, column `artist` | MIT.[^2] Community list, and it includes loved.music. |
| [loved.music](https://loved.music), [loved-music-ai-artists](https://github.com/gounetmusic/loved-music-ai-artists) | Off | `https://raw.githubusercontent.com/gounetmusic/loved-music-ai-artists/main/ai-artists.csv` | CSV, column `artist` | CC BY 4.0, by loved.music.[^7] Reviewed by hand. |
| CappyT, [Ammit](https://github.com/CappyT/ammit) | Off | `https://raw.githubusercontent.com/CappyT/ammit/main/extension/data/blocklist.json` | JSON, path `$.artists[?@.confidence == 'confirmed'].name` | GPL-3.0.[^9] It collects other lists. The path keeps only the entries it marks as confirmed, which come from lists that people review. Most are on CennoxX, and about 555 are not. |
| mankidev, [aimusic-blocklist](https://github.com/mankidev/aimusic-blocklist) | Off | `https://raw.githubusercontent.com/mankidev/aimusic-blocklist/main/data/blocklist.json` | JSON, path `$.artists[*].name` | MIT.[^8] YouTube Music channels scored by rules, not reviewed. It matches more real artists. Settings marks it as "Rule-based". |

## Privacy

Everything stays on your Mac. The app goes online only to download the AI lists and the registries that name them, and once a day to ask GitHub for the latest version. Turn that check off in Settings › General with **Check for updates**. **Report…** opens a form in your browser, and you choose whether to submit it. It keeps a history of the songs it sees in a local database.

To read the last 20 songs:

```sh
sqlite3 ~/Library/Application\ Support/AntiAITunes/db.sqlite \
  'select playedAt, artist, name, action, dislike from play order by id desc limit 20'
```

## Known limits

- The app matches artist names. A real artist with the same name as an AI artist gets skipped too. Click **Not AI** once to fix this.
- On macOS 27, the Music app ignores "Suggest Less" from other apps for songs outside your library.[^5] The app still skips these songs. Its history shows whether the mark stuck.
- Apple Music lets you mark songs and albums, not artists.[^6] The app marks one song at a time.

## Contributing

Read [CONTRIBUTING.md](CONTRIBUTING.md). To report a security problem, follow [SECURITY.md](SECURITY.md).

## Licence

MIT. See [LICENSE](LICENSE).

[^1]: MacRumors, "Apple Music Rolling Out Disclosure Tags for AI-Made Songs", 5 March 2026. <https://www.macrumors.com/2026/03/05/apple-music-ai-transparency-tags/>
[^2]: CennoxX, "spotify-ai-blocker" (community list of AI artists). <https://github.com/CennoxX/spotify-ai-blocker>
[^3]: Apple Support, "Safely open apps on your Mac". <https://support.apple.com/en-us/102445>
[^4]: Apple, Mac User Guide, "Open a Mac app from an unknown developer". <https://support.apple.com/guide/mac-help/open-a-mac-app-from-an-unknown-developer-mh40616/mac>
[^5]: plmcgrn, "Setting favorite/suggest less keyboard shortcuts in Apple Music for Mac" (notes on macOS Tahoe). <https://gist.github.com/plmcgrn/5d908e576821b3e0a9e5d0c707316087> The project's own test on macOS 27.0.1 is in [ROADMAP.md](ROADMAP.md#spike-results-macos-2701).
[^6]: Apple, Music User Guide for Mac, "Rate and personalize music on Mac". <https://support.apple.com/guide/music/rate-and-personalize-music-musf7da17c25/mac>
[^7]: loved.music, "loved-music-ai-artists", `LICENSE`: data under CC BY 4.0, with the attribution "loved.music" and a link to <https://loved.music>. <https://github.com/gounetmusic/loved-music-ai-artists/blob/main/LICENSE>
[^8]: mankidev, "aimusic-blocklist", `LICENSE` (MIT). <https://github.com/mankidev/aimusic-blocklist>
[^9]: CappyT, "Ammit", `LICENSE` (GPL-3.0). <https://github.com/CappyT/ammit>
[^10]: IETF, RFC 9535, "JSONPath: Query Expressions for JSON", February 2024. <https://www.rfc-editor.org/rfc/rfc9535>
