# Crunch for Mac: developer guide

How to build, test and release Crunch. For what the app does and how to install it, see the
[main README](../README.md).

## What's in here

Crunch is a native Mac app in Swift, with its library written in Rust. There's no web view, and Node is only used
to run tests.

```
mac/
  native/   the app in Swift: window, menus, canvas, interface, updater
  core/     the library in Rust: a small local server with a SQLite database
  ffi/      the bridge the Swift app uses to start the library
  sign/     signs update files for releases
  dmg/      the installer's background and script
  test/     API tests, run against the Rust library
```

## How it works

1. When Crunch opens, it starts its library: a small server on `127.0.0.1` that only this Mac can reach.
2. The app talks to it over HTTP: `/api/*` for canvases, layers and settings, `/files/*` for images.
3. The window is a canvas (AppKit and Core Animation) with the interface (SwiftUI) on top. Clicks the interface
   doesn't use go straight to the canvas.

The library is a SQLite database plus a folder of images, each named by its content so nothing is stored twice.
The database is backed up daily and before every upgrade.

## Your library folder

```
~/Library/Application Support/Crunch/
  crunch.db   canvases, layers, groups, Recently deleted, settings
  images/     every image (previews in images/thumbs)
  backups/    daily database copies, and deleted images (kept 14 days)
```

Set `CRUNCH_DATA_DIR` to use a different folder.

## Set up

You need:

- macOS 13 or later
- Xcode Command Line Tools: `xcode-select --install`
- Rust 1.85 or later: https://rustup.rs
- Node 22.18 or later, for the tests: run `npm install` in this folder

## Everyday commands

Run these from `mac/`:

```bash
npm run dev        # build a development copy and open it with a throwaway library
npm run build      # make target/native/Crunch.app and Crunch.dmg
npm test           # Rust tests, then the API tests
npm run typecheck  # check the test code
```

The development copy has its own bundle ID, so it runs next to an installed Crunch.

Other useful bits:

- `cd native && swift build` builds just the app, quickly.
- `npm run server -- --data /tmp/crunch-test --port 3211` runs the library alone, to try the API with curl.
- Debug builds can be driven by a script, with no screen needed. The steps are listed at the top of
  `native/Sources/Crunch/Debug/TestScript.swift`.
- `CRUNCH_APP_ONLY=1` skips the DMG, and `CRUNCH_BUNDLE_ID=com.crunch.canvas.test` makes a copy that runs beside
  the installed app.

## Where things are in the code

| Area | File |
|---|---|
| App state | `native/Sources/Crunch/UI/AppModel.swift` |
| Home page | `native/Sources/Crunch/UI/HomeView.swift` |
| Canvas | `native/Sources/Crunch/Canvas/` |
| Keyboard shortcuts | `native/Sources/Crunch/UI/Shortcuts.swift` and `UI/Keys.swift` |
| Colours, sizes, fonts | `native/Sources/Crunch/UI/Theme.swift` |
| Settings window | `native/Sources/Crunch/Settings/` |
| Present mode, PNG and PDF export | `native/Sources/Crunch/UI/Present.swift` |
| Updates | `native/Sources/Crunch/Updater.swift` |
| Library server | `core/src/server.rs` |
| Database and migrations | `core/src/db.rs` |
| `.crunch` files | `core/src/archive.rs` |

## App icon

The icon is `../design/appicon/app-icon.png`, made in Icon Composer from `../design/appicon/crunch.icon`. After
changing it, run `npm run icons` (needs `brew install librsvg`).

## Updates

Crunch checks GitHub Releases for a new version shortly after it opens and every six hours. It sends nothing about
the user.

- New versions download in the background, then a card offers **Restart**, **Later** or **Skip**.
- Every update is signed. The app only installs one whose signature matches the public key in `native/Info.plist`.
- Crunch only installs versions newer than itself.

## Making a release

Each release on GitHub is tagged `v<version>` and has three files: `Crunch-<version>.dmg`, `Crunch.app.tar.gz`
(what the updater installs) and `latest.json` (what the updater reads).

1. Set the new version in `package.json`, `package-lock.json`, `Cargo.toml` and `Cargo.lock`.
2. Write the release notes in `release-notes/v<version>.md`. People see them in the app.
3. Build it:

   ```bash
   scripts/release.sh release-notes/v<version>.md
   ```

4. Open `release/v<version>/Crunch-<version>.dmg` and check its background shows.
5. Publish it (needs the `gh` CLI, signed in):

   ```bash
   scripts/release.sh release-notes/v<version>.md --publish
   ```

### The signing key

Updates are signed with the private key at `~/.tauri/crunch-updater.key`.

- **Never commit it.** Keep a copy somewhere safe, such as a password manager.
- If it's lost, installed copies can't take any more updates. Everyone would have to download Crunch again.

### Testing updates

Build a test release that points at a local copy of the release site, and run it with a test bundle ID so it
stays apart from your real Crunch:

```bash
CRUNCH_BUNDLE_ID=com.crunch.canvas.test CRUNCH_VERSION=1.1.1 \
  CRUNCH_RELEASE_BASE=http://127.0.0.1:8765 scripts/release.sh some-notes.md
```

Then serve that folder on port 8765 and open the test copy with `CRUNCH_UPDATE_BASE=http://127.0.0.1:8765`.

### Apple signing (not done yet)

Crunch isn't signed with an Apple Developer ID, so macOS asks people to confirm the first time they open it. To fix
that later:

1. Join the Apple Developer Program and create a **Developer ID Application** certificate.
2. Use it in `scripts/build-native.sh` instead of the ad-hoc `-` signature.
3. Add notarisation (`xcrun notarytool` and `xcrun stapler`) to `scripts/release.sh`.
