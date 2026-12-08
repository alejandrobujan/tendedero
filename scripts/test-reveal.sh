#!/bin/bash
# Checks where in the menu bar the line comes down from, without screens.
set -euo pipefail
cd "$(dirname "$0")/.."
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
swiftc Sources/Tendedero/RevealArea.swift Tests/RevealArea/main.swift -o "$WORK/test-reveal"
"$WORK/test-reveal"
