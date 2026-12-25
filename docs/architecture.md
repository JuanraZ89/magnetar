# Architecture

```
Magnetar (app)
   │  └── MagnetarUI ── Lingo
   │
TorrentBridge ── libtorrent, OpenSSL, Boost (vendor/)
```

| Module | What it is |
| --- | --- |
| `TorrentBridge` | Objective-C++ between libtorrent and Swift. The only place that sees C++. See [engine.md](engine.md). |
| `MagnetarUI` | Colours, controls, tables, charts, and the pictures for checking the design. See [design.md](design.md). |
| `Lingo` | Translations. See [translations.md](translations.md). |
| `Magnetar` | The app. |

## The app

- `AppModel` holds the state and hears the engine. Everything on the main actor. Views only read it and call its methods.
- `Torrent` is a row: a plain value, so the table can tell what changed.
- `Library` is what is saved, in `~/Library/Application Support/Magnetar`: one resume file per torrent, and labels, order, feeds and totals in a JSON. A JSON it cannot read is set aside, never overwritten.
- `Preferences` are the settings. The proxy's password lives in the Keychain.
- `Streamer` serves a file that is still arriving to a player, only on 127.0.0.1 and at an address that cannot be guessed. `Player` chooses which one opens it.
- `Feeds` reads RSS and Atom and decides what to take. A new feed is read once before its rules start, so it does not download everything it already had.
- `Importer` reads the folders of qBittorrent and Transmission. It never writes in them, and what it brings comes in paused: two programs writing the same files is how downloads break.
- `Updater` is Sparkle with our own dialog, `UpdateSheet`. Each version interrupts once and then waits in the sidebar. Without `SUFeedURL` in Info.plist, as in builds made by hand, it does nothing.

## Rules that must not break

- With a network chosen, nothing leaves through another one. If it is not there, everything stops.
- Removing a torrent sends files to the Trash, and a folder only when everything in it belongs to the torrent.
- Nothing is added without saying so when “Ask when adding” is on. A cancelled magnet link leaves nothing behind.

Each has a test.

## Tests

| Command | What |
| --- | --- |
| `swift test --filter MagnetarTests` | Logic, and the whole app without a window |
| `swift test --filter EngineTests` | The engine: two sessions on 127.0.0.1 |
| `swift test --filter LingoTests` | Translations |
| `MAGNETAR_NETWORK=1 swift test --filter NetworkTests` | A real magnet link, Sintel (Creative Commons), from the internet |

To try the app without touching your own list:

```bash
build/Magnetar.app/Contents/MacOS/Magnetar --library FOLDER
```
