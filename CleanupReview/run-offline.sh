#!/bin/bash
set -eu
cd "$(dirname "$0")"
work=$(mktemp -d)
printf 'import Foundation\n' > "$work/Models.swift"
sed -n '/^struct SupabaseLoad: /,/^struct DriverSummary: /p' ../PickandDrop/Models.swift | sed '$d' >> "$work/Models.swift"
xcrun swiftc -module-cache-path "$work/cache" -default-isolation MainActor -parse-as-library \
  "$work/Models.swift" ../PickandDrop/WeeklyPhotoCleanup.swift Fixtures.swift -o "$work/check"
"$work/check" "$work"
