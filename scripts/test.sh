#!/bin/zsh
# The Command Line Tools ship Swift Testing outside the default search paths, and without the module
# files of its Foundation overlay. Flags in Package.swift make `swift test` exit 0 without running a
# test, so they are passed here.
set -euo pipefail
frameworks=/Library/Developer/CommandLineTools/Library/Developer/Frameworks
cd "${0:A:h}/.."
exec swift test \
  -Xswiftc -F"$frameworks" -Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays \
  -Xlinker -F"$frameworks" -Xlinker -rpath -Xlinker "$frameworks" "$@"
