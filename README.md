# Gari

Gari helps you free up space on your Mac. It finds caches, duplicate files, unused apps, and leftovers from apps you’ve removed, then lists them by size.

Nothing is selected by default. Choose what to remove, then confirm the move to the Trash. Gari skips items that are in use or have changed since the scan.

## Download

[Download Gari 0.1.0 for macOS](https://github.com/3den/gari/releases/download/v0.1.0/Gari-0.1.0-macOS.dmg) (DMG, 7.8 MB). Requires macOS 14 or later on Apple silicon or Intel.

Open the DMG, drag Gari to Applications, then eject the disk image.

Apple hasn’t notarized this build, so macOS may block it from opening.

## Build from source

Install the Command Line Tools for Xcode with Swift 6.2 or later, then run these commands from the project folder.

```sh
scripts/bundle.sh
open build/Gari.app
```

## Feedback

Please [open an issue](https://github.com/3den/gari/issues/new) to report a bug or suggest a feature. We don’t accept pull requests.

## License

Gari’s code is available under the [MIT License](LICENSE). The Gari name, logo, and app icon have [separate terms](BRANDING.md).
