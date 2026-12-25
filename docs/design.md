# Design

A magnetar is a star that is mostly magnet. The app is a night sky with that star in it: what you download falls along its field lines, what you share flies away from them, and it gets livelier with the speed.

- **Shape.** Continuous rounded corners, thin edges lit from above, light around what is active.
- **Letters.** `display()`, wide and semibold, for titles and figures; the system font for everything else. Figures that change use monospaced digits.
- **Colour.** All in `Theme`. The two poles have a meaning everywhere: blue is download, pink is upload. Red, yellow and green are only for how things are going, and never alone: there is always an icon or a word.
- **Night.** `MagnetarStar` and `NightSky` stay dark in the light theme too.
- **`Motion`** redraws what moves. It stops when the window is covered and for people who asked for less motion.
- **Words** are short. No paragraph under a heading to explain it.

Dark is the default. Everything has to work in light too, with text at 4.5:1 or more.

## Looking at it

`scripts/snapshots.sh` draws screens into PNG files without opening a window, with made-up torrents:

```bash
swift build
scripts/snapshots.sh Magnetar OUT overview list peers
SNAPSHOT_FLAGS="--light --language es --size 1280x840" scripts/snapshots.sh Magnetar OUT overview
```

Scenes: `empty`, `overview`, `list`, `compact`, `general`, `files`, `peers`, `trackers`, `speed`, `feeds`, `settings`, `update`, `add`, `link`, `create`, `feed`, `remove`, `limits`. They are in `main.swift`.

The icon is drawn with the app's own star: `scripts/icon.sh` makes it again.
