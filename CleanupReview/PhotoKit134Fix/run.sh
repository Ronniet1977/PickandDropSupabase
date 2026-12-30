#!/bin/bash
set -eu
cd "$(dirname "$0")"
shasum -a 256 -c SHA256SUMS
root=../../PickandDrop
tmp=$(mktemp -d)
trap 'rm -f "$tmp/test"; rmdir "$tmp"' EXIT
xcrun swiftc -O -parse-as-library -default-isolation MainActor "$root"/{Models,PhotoJPEGVerification,WeeklyPhotoCleanup}.swift Test.swift -o "$tmp/test"
"$tmp/test"
