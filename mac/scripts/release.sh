#!/bin/sh
# Build a signed release of Crunch and (with --publish) put it on GitHub Releases.
#
#   scripts/release.sh NOTES.md            build + stage assets in release/v<version>/
#   scripts/release.sh NOTES.md --publish  …and create the GitHub release v<version>
#
# The version comes from package.json; the app is the native build (scripts/build-native.sh). Each release gets the same three assets:
#   Crunch-<version>.dmg the installer, always named with its version
#   Crunch.app.tar.gz    the signed bundle the in-app updater installs
#   latest.json          the update manifest (version, notes, signature, download URL)
#
# Needs the updater private key: ~/.tauri/crunch-updater.key (or CRUNCH_SIGNING_KEY, with
# CRUNCH_SIGNING_KEY_PASSWORD if it has one). Never commit that key; without it no update can be
# signed. Signing is sign/ (crunch-sign), the same check the app runs before installing.
set -e
cd "$(dirname "$0")/.."
notes=${1:?usage: scripts/release.sh NOTES.md [--publish]}
publish=$2
repo=${CRUNCH_RELEASE_REPO:-sleepinstead/Crunch}
base=${CRUNCH_RELEASE_BASE:-https://github.com/$repo/releases}
version=${CRUNCH_VERSION:-$(node -p "require('./package.json').version")}

CRUNCH_VERSION=$version scripts/build-native.sh

out=release/v$version
rm -rf "$out" && mkdir -p "$out"
cp target/native/Crunch.dmg "$out/Crunch-$version.dmg"
# The updater installs this: the signed app bundle, signed for this version with the updater key.
# COPYFILE_DISABLE: no AppleDouble "._" entries, which the updater does not unpack.
COPYFILE_DISABLE=1 tar --no-xattrs -czf "$out/Crunch.app.tar.gz" -C target/native Crunch.app
cargo run -q --release -p crunch-sign -- "$out/Crunch.app.tar.gz" "$version"
node -e '
  const fs = require("fs");
  const [out, version, notes, base] = process.argv.slice(1);
  const sig = fs.readFileSync(`${out}/Crunch.app.tar.gz.sig`, "utf8").trim();
  const manifest = {
    version,
    notes: fs.readFileSync(notes, "utf8").trim(),
    pub_date: new Date().toISOString(),
    platforms: { "darwin-aarch64": { signature: sig, url: `${base}/download/v${version}/Crunch.app.tar.gz` } },
  };
  fs.writeFileSync(`${out}/latest.json`, JSON.stringify(manifest, null, 2) + "\n");
  fs.unlinkSync(`${out}/Crunch.app.tar.gz.sig`);
' "$out" "$version" "$notes" "$base"
# versions.json: every published version with its notes, newest first. The app's version list
# reads it from the latest release (a plain download, unlike GitHub's API, which allows only 60
# requests an hour per network).
gh api "repos/$repo/releases?per_page=100" > "$out/releases.json"
node -e '
  const fs = require("fs");
  const [out, version, notes] = process.argv.slice(1);
  const rel = JSON.parse(fs.readFileSync(`${out}/releases.json`, "utf8"))
    .filter(r => !r.draft && !r.prerelease && r.assets.some(a => a.name === "latest.json"))
    .map(r => ({ version: r.tag_name.replace(/^v/, ""), notes: r.body || "", date: r.published_at }));
  const list = [{ version, notes: fs.readFileSync(notes, "utf8").trim(), date: new Date().toISOString() },
                ...rel.filter(r => r.version !== version)];
  fs.writeFileSync(`${out}/versions.json`, JSON.stringify(list, null, 2) + "\n");
  fs.unlinkSync(`${out}/releases.json`);
' "$out" "$version" "$notes"
echo "Staged $out:"; ls -la "$out"

if [ "$publish" = "--publish" ]; then
  gh release create "v$version" "$out/Crunch-$version.dmg" "$out/Crunch.app.tar.gz" "$out/latest.json" "$out/versions.json" \
    --repo "$repo" --title "Crunch $version" --notes-file "$notes"
fi
