# Gari

[Gari](https://gari.cleah.work/) helps you free up space on your Mac. It finds caches, duplicate files, unused apps, and leftovers from apps you’ve removed, then lists them by size.

Nothing is selected by default. Choose what to remove, then confirm the move to the Trash. Gari skips items that are in use or have changed since the scan.

## Download

**[Download Gari 0.1.1 for macOS](https://github.com/3den/gari/raw/68e5a2d374d907b1ab7bca32d33c8ea24c5849ca/releases/Gari-0.1.1-macOS-notarized.dmg)** (DMG, 6.9 MB). This build is signed with Developer ID and notarized by Apple. It requires macOS 14 or later on Apple silicon or Intel.

Open the DMG, drag Gari to Applications, then eject the disk image.

### Homebrew

The [Homebrew cask](https://github.com/3den/homebrew-tap) installs the same notarized app as the direct download.

```sh
brew install --cask 3den/tap/gari
```

If you installed the earlier 0.1.1 cask, run `brew update` and then `brew upgrade --cask 3den/tap/gari` to get the notarized build.

## Build from source

Install the Command Line Tools for Xcode with Swift 6.2 or later, then run these commands from the project folder.

```sh
scripts/bundle.sh
open build/Gari.app
```

## Why I built Gari

After a few years, every MacBook I’ve owned has run low on space. I’d finish a project and move on, but the dependencies, downloaded packages, and build files would stick around. Old caches and logs kept piling up, too. I wanted to see what was taking up space and keep Time Machine from backing up files I could easily recreate.

## What Gari does

- **Find what’s taking up space.** Run a quick scan for caches and logs, or scan your home folder, startup disk, or specific project folders. You decide how long a file must sit untouched before Gari flags it as unused.
- **Review what you can remove.** Gari shows how much space each item uses and why it turned up. Filter by category or risk to review duplicate files, unused apps, and data left behind by apps you’ve removed.
- **Keep Time Machine backups smaller.** Gari shows your current exclusions and suggests folders your tools can rebuild, such as the npm package cache and Xcode’s DerivedData folder. You can add or remove exclusions without deleting anything from your Mac.
- **Clean up more with Admin Mode.** Find and clear caches and logs your account can’t normally access. Take extra care with items that require administrator rights, since other users on your Mac may rely on them.

## Feedback

Please [open an issue](https://github.com/3den/gari/issues/new) to report a bug or suggest a feature. We don’t accept pull requests.

## License

Copyright © 2026 Marcelo Eden.

Gari’s code and documentation are licensed under the [GNU General Public License, version 3 only](LICENSE) (`GPL-3.0-only`). The Gari name, logo, and app icon have [separate terms](BRANDING.md).
