# The engine

`scripts/build-deps.sh` downloads and builds libtorrent, OpenSSL and Boost into `vendor/`, as static libraries for arm64. Versions are at the top of the script, and every download is checked against a checksum. It does nothing when `vendor/` is already up to date.

## The bridge

`TorrentBridge.h` is the whole surface: Objective-C classes that Swift can use, and a delegate.

- One queue talks to libtorrent. Calls from the app go to it, and the delegate hears back on the main queue, at the pace set with the update interval.
- C++ types never leave `TorrentBridge.mm`.
- A magnet link starts as a draft: it fetches the list of files and nothing else until it is confirmed.
- Reading a file for a player waits for the pieces it needs and asks for them first.

## Changing a version

1. Change it in `scripts/build-deps.sh`. For libtorrent, put its new checksum in `scripts/libtorrent.sha256`.
2. Run the script. Then compare the flags in `vendor/lib/pkgconfig/libtorrent-rasterbar.pc` with the `define`s of `TorrentBridge` in `Package.swift`. **They have to be the same**: libtorrent's classes change shape with them, and a difference compiles fine and crashes later.
3. Run `EngineTests`, and `NetworkTests` with `MAGNETAR_NETWORK=1`.
4. If there is a new library inside, add its licence in `scripts/bundle.sh`.
