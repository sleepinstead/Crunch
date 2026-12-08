# Crunch for Mac

The native Mac app, all Swift (`native/`): AppKit for the window, the menus and the canvas (Core
Animation, `native/Sources/Crunch/Canvas`), SwiftUI for the interface over it
(`native/Sources/Crunch/UI`: dock, sidebar, Recently deleted, dialogs, menus, tooltips,
the tour). The library is Rust (`core/`), linked into the app as a static library. There is no web
view and **no Node in the app**; Node is only used to run the API tests.

```
mac/
  core/         crunch-core: the library server in Rust (axum + SQLite), and its tests
  ffi/          crunch-ffi: the C interface the Swift app calls (start the library, import, verify updates)
  native/       the app (Swift): window, menu bar, keys, canvas, interface, updater, Info.plist,
                Resources/ (icon, the Plus Jakarta Sans font)
  sign/         crunch-sign: signs update bundles for releases
  dmg/          the installer's background and the DMG script
  test/         API and export tests, run against the Rust server
```

## How it works

When Crunch starts, it opens your library and starts a small server on `127.0.0.1` (never
reachable from other machines) that the app talks to: `/api/*` for boards, layers, settings,
Recently deleted, uploads, export and import, and `/files/*` for the images. Their paths,
validation, error messages and security headers are a fixed contract covered by the API tests.
The port is kept between launches (in `.mac-port` in the library folder).

The window is a canvas view with the interface on top. The interface reports where its controls
are; clicks, scrolls, pinches and drops anywhere else go straight to the canvas. Shortcuts with ⌘
are in the menu bar; the rest (Space to pan, arrows, Delete, T, [ ], ⌥1–9, …) are in
`UI/Keys.swift`.

The library is a SQLite database with numbered migrations (`PRAGMA user_version`, currently 2,
backed up before every upgrade), content-addressed images on disk (never inside SQLite), removed
images kept for 14 days in `backups/images`, daily database backups, and `.crunch` export files.

## Where your library lives

```
~/Library/Application Support/Crunch/
  crunch.db      boards, layers, groups, Recently deleted, settings
  images/        every image, named by its content hash (previews in images/thumbs)
  backups/       daily database copies (last 14), and removed images (kept 14 days)
```

**File → Show Library in Finder** opens it. Set `CRUNCH_DATA_DIR` to use another folder.

To bring in boards from another Crunch library folder (one with `crunch.db` and `images/`, such as
an older copy or the repository's `data/`), use **File → Import Library Folder…**. It reads that
folder without changing it and adds its boards next to yours; running it twice adds them twice.
Export Canvas saves one canvas as a `.crunch` file; Export in Settings saves the whole library as one. Import takes either.

## Prerequisites

- macOS 13 or later
- Xcode Command Line Tools: `xcode-select --install`
- Rust (stable, 1.85 or later): https://rustup.rs
- Node 22.18+ (only for the API tests): `npm install` in this folder

## Develop

```bash
npm run dev
```

This builds a development copy of the app (bundle ID `com.crunch.canvas.dev`, so it runs next to
an installed Crunch, no DMG) and opens it with a throwaway library in `.dev-library`. Run it again
after changes. `CRUNCH_PERF=1` logs how long canvas updates take.

Debug builds (`swift build` in `native/`) can also be driven by a script for testing without
touching the screen: see `native/Sources/Crunch/Debug/TestScript.swift`. It is compiled out of
release builds.

To run only the server (handy for poking the API with curl):

```bash
npm run server -- --data /tmp/crunch-test --port 3211
```

## Build

```bash
npm run build
```

Produces `target/native/Crunch.app` and `target/native/Crunch.dmg` (ad-hoc signed, version from
`package.json`). `scripts/build-native.sh` does the work: the Rust core (`ffi/`), the Swift app,
then the bundle and the DMG (it fails if the DMG lacks its background). `CRUNCH_VERSION` and
`CRUNCH_BUNDLE_ID` override the version and the bundle ID (for test copies that run beside the
installed app); `CRUNCH_APP_ONLY=1` skips the DMG. Releases are built with
`scripts/release.sh` (see Releases below), which also signs the update.

## Test

```bash
npm test
```

- `cargo test --workspace`: the Rust unit tests (schema, migrations from the oldest library format,
  backups, purge and 14-day keep rules, image detection, the private-address check, archive format,
  and that update signatures pass the app's check).
- `test/api.test.ts` and `test/archive.test.ts`: the HTTP contract the app relies on (routes,
  validation, security headers, trash and restore, uploads, previews, export and import), run
  against the Rust server.

`npm run typecheck` checks the tests.

## Mac touches

- No title bar. The window buttons (macOS's own) sit in the sidebar's header and slide in and out
  with it; they turn grey while Crunch isn't the front app. Drag the window by the sidebar header
  (double-click follows System Settings › Desktop & Dock).
- Resting the pointer on the window's left edge (or the top-left corner) brings the sidebar out;
  it slides away when the pointer leaves, and a click inside keeps it open.
- Settings is a window of its own (`native/Sources/Crunch/Settings`), with native controls, following
  the Mac's light or dark mode. Every command's keyboard shortcut can be changed there
  (`UI/Shortcuts.swift`); the ones below are the defaults. Escape, Tab, Return, the arrows, Space and
  the Mac's own (Quit, Copy, Undo…) stay fixed. The accent color can be changed too.
- Menus: Crunch (Check for Updates…, Settings… ⌘,), File (New Canvas… ⌘N, Add Images… ⌘O, Add Image
  from URL… ⇧⌘U, Export Canvas… ⇧⌘E, Import…, Import Library Folder…, Show Library in
  Finder), Edit (Undo, Redo, Copy, Paste, Duplicate ⌘D, Delete, Select All), Arrange (Add Text,
  Add Sticky Note, Group ⌘G, Ungroup ⇧⌘G, Bring to Front, Send to Back, Rotate 90°, Lock ⇧⌘L, Hide ⇧⌘H), View
  (Home ⌘↑, Canvas Settings…, Toggle Sidebar ⌘S, Zoom In ⌘=, Zoom Out ⌘-, Actual Size ⌘0, Zoom to Fit, Recently Deleted, Full
  Screen), Window, Help (Welcome Tour, Keyboard Shortcuts, Contact Crunch…).
- Drop images, files or links from Finder or a browser onto the canvas; paste images or links.
- Double-clicking a `.crunch` backup (or dropping it on the Dock icon) imports it.
- One copy at a time: opening Crunch again brings the open window forward.
- Exports ask where to save and are shown in Finder. "Open image" opens the file in Preview; links
  to websites open in your browser.
- System pieces (scrollbars, text selection, sheets) follow the interface theme.

## Icon and branding

The app icon is `../design/appicon/app-icon.png` (made in Icon Composer from
`../design/appicon/crunch.icon`). It's used for the Dock, Finder, the window and the packaged `.app`
and `.dmg` (`native/Resources/icon.icns`). To rebuild it after changing the source (needs
`rsvg-convert`: `brew install librsvg`):

```bash
npm run icons
```

The in-app logo (the C in a ring, top left of the canvas) comes from `../design/logo-updated.svg`
(light) and `../design/Logo-Inverted.svg` (dark), drawn by `BrandMark` in
`native/Sources/Crunch/UI/DockView.swift`.

## Installer

`npm run build` makes `target/native/Crunch.dmg`. It opens as a small 600 × 360 window drawn
like a Crunch board: Crunch selected on the left, a guide across to the Applications shortcut,
and a note on opening it the first time (`dmg/background.svg`, rendered to `dmg/background.tiff`,
which holds the 1x and 2x images). On a Mac set to always prefer tabs, Finder opens it as a tab.

## Updates

Crunch checks GitHub Releases for a newer version a few seconds after launch, every six hours
while it is open, and from Settings › General. Nothing else is sent: no identifiers, no telemetry. Offline, it stays quiet.

- Updates show in one card, in the window's bottom right corner.
- **Update automatically** (Settings › General, on by default) downloads and checks a new version in
  the background; the card then offers **Restart**, **Later** or **Skip** (that version isn't
  offered again). After updating, a message links to what's new.
- With it off, the card offers **Download** first, with progress; **Cancel** drops the download.
- Crunch only installs versions newer than itself.
- Every update is signed with the Crunch updater key; the app only installs a bundle whose
  signature matches the public key in `native/Info.plist` (`CrunchUpdatePublicKey`; the same key
  every version has used, so any installed Crunch updates straight to this one).

How it finds versions (`native/Sources/Crunch/Updater.swift`):

| What | URL |
|---|---|
| Newest version | `github.com/sleepinstead/Crunch/releases/latest/download/latest.json` |
| A specific version | `github.com/sleepinstead/Crunch/releases/download/v<version>/latest.json` |

## Releases

Each GitHub release is tagged `v<version>` and carries the same three assets:

- `Crunch-<version>.dmg`: the installer, always named with its version. Link to the release
  page (`releases/latest`) rather than the file.
- `Crunch.app.tar.gz`: the signed app bundle the updater installs.
- `latest.json`: the update manifest (version, notes, signature, download URL).

To release:

1. Set the version in `package.json` and `Cargo.toml`, and in `package-lock.json` and `Cargo.lock`
   to match.
2. Write the notes in `release-notes/v<version>.md`. They appear in the update dialog.
3. Build and stage, then check `release/v<version>/`:

   ```bash
   scripts/release.sh release-notes/v<version>.md
   ```

4. Mount `release/v<version>/Crunch-<version>.dmg` and check it opens with its background.
5. Publish (needs the `gh` CLI, signed in):

   ```bash
   scripts/release.sh release-notes/v<version>.md --publish
   ```

### The updater key

- The private key is `~/.tauri/crunch-updater.key` (no password);
  the public key is in `native/Info.plist`. `crunch-sign` (in `sign/`, run by
  `release.sh`) reads it from that file or from `CRUNCH_SIGNING_KEY`, and
  `CRUNCH_SIGNING_KEY_PASSWORD` if a key has one. The signature's trusted comment names the
  version, and the app refuses a bundle signed for another version.
- **Never commit the private key.** Keep a copy somewhere safe (a password manager). If it is lost,
  installed copies can't accept any further update: people would have to download the DMG again
  from the website, and the app would need a new public key.
- A new keypair: any minisign key pair works (`minisign -G`); store base64 of the secret key file
  as the private key and base64 of the public key file in `CrunchUpdatePublicKey` in
  `native/Info.plist`.

### Testing updates without GitHub

Build test releases that point at a mock of the release site on this Mac (the app accepts plain
http only from 127.0.0.1 or localhost; the signature is still checked). A test bundle ID keeps them
apart from the installed Crunch:

```bash
CRUNCH_BUNDLE_ID=com.crunch.canvas.test CRUNCH_VERSION=1.1.1 \
  CRUNCH_RELEASE_BASE=http://127.0.0.1:8765 scripts/release.sh some-notes.md
```

Serve a folder laid out like the release site (`latest/download/latest.json`,
`download/v<version>/{latest.json,Crunch.app.tar.gz}` and `api/releases` in the GitHub API shape)
and start a test copy with:

```bash
CRUNCH_UPDATE_BASE=http://127.0.0.1:8765 CRUNCH_UPDATE_LIST=http://127.0.0.1:8765/api/releases \
  CRUNCH_DATA_DIR=/tmp/crunch-test Crunch.app/Contents/MacOS/crunch
```

### Signing and notarisation (not done yet)

The app is ad-hoc signed (`codesign --sign -` in `scripts/build-native.sh`): the whole bundle is sealed, so
macOS doesn't call a downloaded copy "damaged". Keep that setting until there is a Developer ID.
It is not signed with an Apple Developer ID, so the first time someone opens it macOS asks
them to confirm (right-click › Open, or System Settings › Privacy & Security › Open Anyway).
Updates install without that prompt. To remove it:

1. Join the Apple Developer Program and create a **Developer ID Application** certificate.
2. Sign with that identity in `scripts/build-native.sh` instead of `-` (ad-hoc).
3. For notarisation, set `APPLE_ID`, `APPLE_PASSWORD` (an app-specific password) and
   `APPLE_TEAM_ID`, and add `xcrun notarytool submit --wait` and `xcrun stapler staple` for
   the app and the DMG to `release.sh`.

### A release workflow in CI (optional)

`release.sh` runs locally. To build in GitHub Actions instead, run it on a `macos-14` runner on
tag push, with `CRUNCH_SIGNING_KEY` (and the Apple variables) stored as repository
secrets, never in the repository.
