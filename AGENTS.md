# Magnetar

A native BitTorrent client for the Mac, on top of libtorrent. Swift, SwiftUI with AppKit tables, an Objective-C++ bridge, macOS 15 or later, Apple silicon, SwiftPM without an Xcode project.

## Commands

```bash
scripts/build-deps.sh                              # once: libtorrent, OpenSSL and Boost into vendor/
swift build                                        # debug
swift test --filter MagnetarTests                  # logic, and the app without a window
swift test --filter EngineTests                    # the engine, on 127.0.0.1
swift test --filter LingoTests                     # nothing left without translating
scripts/snapshots.sh Magnetar OUT overview list    # screens as PNG, without opening a window
scripts/bundle.sh                                  # build/Magnetar.app
```

Run one suite at a time with `--filter`. There is no linter: match the code around.

## Where things are

- `Sources/TorrentBridge`: libtorrent for Swift. The only C++. [docs/engine.md](docs/engine.md)
- `Sources/MagnetarUI`: the design. [docs/design.md](docs/design.md)
- `Sources/Lingo`: translations. [docs/translations.md](docs/translations.md)
- `Sources/Magnetar`: the app. [docs/architecture.md](docs/architecture.md)
- `docs/index.html` and `docs/site`: [the web page](https://juanraz89.github.io/magnetar/), in English and Spanish, without a build step. A push to `main` publishes it. It finds the latest release by itself.
- `vendor/`: built, not committed. Do not edit it.

## Rules

- Everything in the code is in English: names, comments, logs, tests, file names. What the user reads goes through `t()` and needs its Spanish: see [docs/translations.md](docs/translations.md).
- Comments say why, in a sentence, and only when the code cannot. No banners, no commented-out code.
- No new dependency without talking about it first.
- Colours come from `Theme`, never from a literal in a view. Read [docs/design.md](docs/design.md) before touching how anything looks, and look at the result with `scripts/snapshots.sh` in dark, light and Spanish.
- Every icon-only button has a label. Colour is never the only sign of anything.
- The interface stays on the main actor, and slow work out of it.

## Be careful with

- **The chosen network.** With a VPN or an interface chosen, nothing may leave through another one, not even for a moment. Any change near `Preferences` or the engine's settings needs `testNothingMovesWithoutTheChosenNetwork`.
- **Other people's files.** Removing goes to the Trash. Nothing of qBittorrent or Transmission is ever written.
- **Your own list.** Try the app with `--library FOLDER`: without it, it opens the real one in `~/Library/Application Support/Magnetar`.
- **The defines in `Package.swift`** have to match how libtorrent was built. A difference compiles and crashes later.
- **Releases** reach every installed copy by themselves. Do not run `scripts/release.sh --publish`, or rewrite the history of `main`, unless you were asked to. [docs/releasing.md](docs/releasing.md)
- **Keys** are outside the repository, in `~/.config/magnetar-release`. Never print, copy or commit them.
