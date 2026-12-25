<p align="center"><img src="docs/images/icon.png" width="128" alt=""></p>
<h1 align="center">Magnetar</h1>
<p align="center">A BitTorrent client for the Mac.</p>

![Magnetar's overview](docs/images/overview.png)

A native app, written in Swift on top of [libtorrent](https://libtorrent.org), the engine behind qBittorrent and Deluge. No ads, no Electron, 19 MB.

## What it does

- **Plays while it downloads.** Films open in the built-in player, IINA or VLC, and the pieces they need come first.
- **Stays inside the VPN.** Tie it to your VPN and, if that drops, everything stops until it is back. It never falls back to another network.
- **Follows RSS feeds** and downloads what matches your words, each episode only once.
- **Lets you choose** files, folder and label before anything starts, also for magnet links.
- **Shows what is going on**: every piece, every peer, every tracker, and the speed of the last two hours.
- **Moves in from qBittorrent or Transmission** with folders and progress, without changing anything of theirs.
- **Never deletes your files for good.** They go to the Trash, and only what belongs to the torrent.

Also: queue, labels, speed and ratio limits, slow mode with a schedule, watched folder, block lists, proxy, encryption, DHT, µTP, WebTorrent peers, super seeding, and making your own torrents.

Dark and light, English and Spanish. It tells you when there is a new version, and can install them by itself.

![The list of torrents, with the peers of one of them](docs/images/peers.png)

## Install

You need macOS 15 or later on Apple silicon.

1. Download the zip from the [latest release](https://github.com/ounce-jailbreak/magnetar/releases/latest), open it, and move Magnetar to Applications.
2. Open it. The app is not notarized by Apple, so macOS will refuse the first time: go to **System Settings › Privacy & Security** and choose **Open Anyway**.

That is only once. The app tells you when there is a new version, shows what is new, and installs it with one click, after checking it against the key inside the app. Turn on “Update by itself”, there or in Settings, and it will not ask again.

## Build it

```bash
git clone https://github.com/ounce-jailbreak/magnetar && cd magnetar
scripts/build-deps.sh     # once, some minutes: libtorrent, OpenSSL and Boost, into vendor/
scripts/bundle.sh
open build/Magnetar.app
```

You need Xcode 16 or later, CMake, and about 2 GB of disk. More in [docs](docs/architecture.md) and [CONTRIBUTING.md](CONTRIBUTING.md).

## Privacy

Besides the BitTorrent network itself, Magnetar connects to the feeds and block lists you add, and to this repository on GitHub to look for new versions. No accounts, no analytics. As with any BitTorrent client, the other peers of a torrent can see your address.

What you download and share is up to you: please respect the law and the people who made it.

## Licence

[MIT](LICENSE). The libraries it is built with keep their own licences, which you can read in the app's About window.
