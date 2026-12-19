# Crunch

Crunch is a moodboard app for your Mac. Paste or drop images onto an endless canvas, arrange them however you like,
and keep each project on its own canvas.

Everything stays on your Mac. There's no account, nothing is uploaded, and it works offline.

![A Crunch canvas](design/mainnew.png)

## Download

1. Download the latest `Crunch-<version>.dmg` from the [releases page](https://github.com/sleepinstead/Crunch/releases/latest)
   or the [Crunch website](https://crunchdesign.pages.dev/).
2. Open it and drag Crunch into **Applications**.
3. Open Crunch. The first time, macOS asks if you're sure, because Crunch isn't signed by Apple yet. Go to
   **System Settings › Privacy & Security** and click **Open Anyway**.

Crunch updates itself after that. It needs macOS 13 or later.

## What you can do

- **Paste anything.** Copy an image, an image link or a web page and press ⌘V. Crunch saves the full original file,
  so GIFs keep moving and nothing breaks if the website goes away.
- **Add videos and files.** Drop or paste videos, PDFs and any other file, or use + in the toolbar. Videos play
  while you point at them; double-click to watch with sound. Files show a preview card and open in their app.
- **Arrange freely.** Move, resize and rotate images. They snap to each other's edges as you drag.
- **Group and organise.** Group images, name them, lock or hide them from the sidebar (⌘S).
- **Add words.** Write text next to your images, or press N for a sticky note.
- **Draw shapes.** Press S for squares, circles, stars, arrows, lines and more. Give them a fill, an outline and
  text inside.
- **Pick colours.** Select images to see their colour palette, and click a colour to copy it.
- **Present.** Show a canvas full screen with nothing else on it (⇧⌘P).
- **Share.** Export the selection or a whole canvas as a PNG or PDF.

![The home page, with every canvas](design/home.png)

## Your canvases

Every canvas lives on the home page (⌘↑). From there you can:

- Search them by name (⌘F) and sort them by recent, name, oldest, or your own order.
- Switch between a grid and a list.
- Click canvases to select them, then export, duplicate or delete them together. Double-click to open one.
- Drag a canvas to reorder it, or drag it into the Finder to save a copy.

Deleted something by mistake? Images, videos, files, notes and shapes wait in **Recently deleted** until you restore them, and a
deleted canvas can be brought back with **Undo**.

## Shortcuts

| Shortcut | What it does |
|---|---|
| ⌘V | Paste images or links |
| Space + drag, or scroll | Move around |
| ⌘ + scroll, or pinch | Zoom |
| ⌘S | Show or hide the sidebar |
| N | Add a sticky note |
| S | Add a shape |
| ⌘G / ⇧⌘G | Group / ungroup |
| ⌘D | Duplicate |
| ⌘Z / ⇧⌘Z | Undo / redo |
| ⌘F | Search your canvases |
| ⇧⌘P | Present |
| ? | See every shortcut |

You can change any shortcut in **Settings › Shortcuts**.

## Your files

Your library is a normal folder on your Mac: `~/Library/Application Support/Crunch`
(**File › Show Library in Finder**). Crunch keeps a daily backup there too.

To move to another Mac, use **Settings › Library › Export everything**, then **Import** on the other Mac. Importing
adds canvases next to the ones you have and never replaces anything.

![Settings, Library page](design/settings.png)

## Privacy

Crunch only goes online to download an image you added from a link, and to check for new versions (you can turn
that off in **Settings › General**). No account, no tracking, no data sent anywhere.

## For developers

Crunch is built with Swift and Rust. See [`mac/README.md`](mac/README.md) to build it, run the tests or make a
release.
