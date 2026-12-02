# Crunch

Crunch is a place to collect visual references. You paste or drop images onto an endless canvas, move them around
until the board feels right, and keep each project on its own board. Everything stays on your computer: no account,
no cloud, and it works offline.

Saving inspiration usually ends up as a folder of screenshots or a bookmarking site that holds your files for you.
Crunch keeps the originals in a folder you control and gives you a proper canvas to arrange them on.

<!-- Screenshot: a full board with a few images and a text note -->

## What it does

- **Paste anything.** Copy an image, an image link or a web page and press ⌘V. Crunch downloads the full file, so
  GIFs stay animated and nothing breaks when the original site goes away.
- **Arrange like a design tool.** Move, resize and rotate images. Things snap to each other's edges and to even
  spacing as you drag.
- **Layers and groups.** Group related images, name them, lock or hide them from the Layers panel in the
  sidebar. Press ⌘S to show or hide the sidebar, or rest the pointer on the window's left edge to bring it out.
- **Text notes.** Add a few words next to your references.
- **One board per project.** Boards live as tabs in the dock at the bottom. Each has its own background colour and
  pattern.
- **Recently deleted.** Deleted images and notes wait there until you restore them or clear them out.
- **Export and import.** Save your whole library as a single `.crunch` file and bring it back on any machine.

## Install

Download `Crunch-<version>.dmg` from the [latest release](https://github.com/sleepinstead/Crunch/releases/latest)
(or [crunchmac.pages.dev](https://crunchmac.pages.dev)), open it and drag Crunch into Applications. Crunch isn't
signed with an Apple Developer ID yet, so the first time you open it macOS asks you to confirm: open System
Settings › Privacy & Security and click **Open Anyway**. Updates after that install from inside the app.

## Project layout

- `mac/` the Mac app: native Swift (AppKit and SwiftUI) with a local library in Rust
- `Branding/` the logo and app icon sources

## Getting started

Crunch is a Mac app (macOS 13 or later). To build it you need the Xcode Command Line Tools and Rust; Node.js is
only used for the API tests.

```bash
cd mac
npm install      # test tools only
npm run dev      # builds a development copy and opens it with a throwaway library
npm run build    # makes Crunch.app and Crunch.dmg in target/native
npm test         # Rust and API tests
```

The first time, a quick tour shows you around; you can see it again from Settings › Help. `mac/README.md` has
the details: testing, the library format, icons and releases.

<!-- Screenshot: the dock with board tabs and the Layers panel open -->

## Everyday shortcuts

| Shortcut | What it does |
|---|---|
| ⌘V | Paste images or links |
| Space + drag, or scroll | Move around the canvas |
| ⌘ + scroll, or pinch | Zoom |
| ⌘S | Show or hide the sidebar |
| ⌘G / ⇧⌘G | Group / ungroup |
| ⌘D | Duplicate |
| ⌘Z / ⇧⌘Z | Undo / redo |
| ⌥1–9 | Switch boards |
| ? | Show every shortcut |

Double-click a board tab to rename it, drag to reorder, right-click to delete.

## Where your files live

Everything is saved in `~/Library/Application Support/Crunch` (File › Show Library in Finder):

- `crunch.db` holds your boards, layers and settings.
- `images/` holds the image files themselves. The same image added twice is only stored once.
- `backups/` keeps a daily copy of the database, plus any image you delete for good, for two weeks.

To move your library, use **Settings › Library › Export**, then **Import** on the other machine. Importing adds
boards next to the ones you already have and never overwrites anything.

<!-- Screenshot: Settings panel showing Export and Import -->

## A few more things

- Crunch works fully offline. It only goes online when you add an image from a link, and to check
  GitHub for a new version (at launch and from Settings › Updates). No account, no telemetry.
- Its library server listens only on this Mac (127.0.0.1); other machines can't reach it.

## License

MIT
