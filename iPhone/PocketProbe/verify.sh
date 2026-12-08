#!/bin/bash
set -euo pipefail
probe_dir="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$probe_dir/.build/module-cache"
plutil -lint "$probe_dir/Info.plist" "$probe_dir/PocketProbe.xcodeproj/project.pbxproj"
xcrun swiftc -frontend -parse "$probe_dir"/Sources/*.swift
xcrun swiftc -module-cache-path "$probe_dir/.build/module-cache" "$probe_dir/Sources/ProbeMetrics.swift" "$probe_dir/Tests/MetricsChecks.swift" -o "$probe_dir/.build/metrics-checks"
"$probe_dir/.build/metrics-checks"
xcodebuild -project "$probe_dir/PocketProbe.xcodeproj" -scheme PocketProbe -configuration Debug -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath "$probe_dir/.build/DeviceDerivedData" CODE_SIGNING_ALLOWED=NO build
