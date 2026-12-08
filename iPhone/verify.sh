#!/bin/bash
set -euo pipefail
case "${1:-}" in
    "") build_sdk=iphoneos; build_destination='generic/platform=iOS' ;;
    --simulator) build_sdk=iphonesimulator; build_destination='generic/platform=iOS Simulator' ;;
    *) printf '%s\n' 'Usage: bash verify.sh [--simulator]' >&2; exit 2 ;;
esac
phone_dir="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$phone_dir/.build/module-cache"
/usr/bin/plutil -lint "$phone_dir/AnimatePhone/Info.plist" "$phone_dir/AnimatePhone.xcodeproj/project.pbxproj"
xcrun swiftc -frontend -parse "$phone_dir"/AnimatePhone/*.swift
xcrun swiftc -frontend -parse "$phone_dir"/PocketProbe/Sources/*.swift
xcrun swiftc -swift-version 5 -module-cache-path "$phone_dir/.build/module-cache" "$phone_dir/AnimatePhone/SpatialMath.swift" "$phone_dir/Tests/MathChecks.swift" -o "$phone_dir/.build/math-checks"
"$phone_dir/.build/math-checks"
xcrun swiftc -swift-version 5 -module-cache-path "$phone_dir/.build/module-cache" "$phone_dir/AnimatePhone/SpeechBufferRenderer.swift" "$phone_dir/Tests/SpeechBufferChecks.swift" -o "$phone_dir/.build/speech-buffer-checks"
"$phone_dir/.build/speech-buffer-checks"
xcrun swiftc -module-cache-path "$phone_dir/.build/module-cache" "$phone_dir/PocketProbe/Sources/ProbeMetrics.swift" "$phone_dir/PocketProbe/Tests/MetricsChecks.swift" -o "$phone_dir/.build/metrics-checks"
"$phone_dir/.build/metrics-checks"
# The replay checks need the archived device sessions in ../Portfolio, which are kept out of the public repository.
portfolio="$phone_dir/../Portfolio"
if [ -d "$portfolio" ]; then have_sessions=1; else have_sessions=0; printf '%s\n' 'No ../Portfolio folder: skipping the replays of recorded sessions.'; fi
if [ "$have_sessions" = 1 ]; then
xcrun swiftc -swift-version 5 -module-cache-path "$phone_dir/.build/module-cache" "$phone_dir/AnimatePhone/PocketTracker.swift" "$phone_dir/Tests/PocketReplayChecks.swift" -o "$phone_dir/.build/pocket-replay-checks"
"$phone_dir/.build/pocket-replay-checks" "$portfolio"
fi
xcrun swiftc -swift-version 5 -module-cache-path "$phone_dir/.build/module-cache" "$phone_dir/AnimatePhone/ObjectProfiles.swift" "$phone_dir/Tests/EngagementChecks.swift" -o "$phone_dir/.build/engagement-checks"
"$phone_dir/.build/engagement-checks"
xcrun swiftc -O -swift-version 5 -module-cache-path "$phone_dir/.build/module-cache" "$phone_dir/AnimatePhone/HeadGesture.swift" "$phone_dir/Tests/HeadGestureChecks.swift" -o "$phone_dir/.build/head-gesture-checks"
"$phone_dir/.build/head-gesture-checks" "$portfolio"
xcrun swiftc -swift-version 5 -module-cache-path "$phone_dir/.build/module-cache" "$phone_dir/AnimatePhone/SpatialMixerUnit.swift" "$phone_dir/Tests/SpatialMixerChecks.swift" -o "$phone_dir/.build/spatial-mixer-checks"
xcrun swiftc -swift-version 5 -module-cache-path "$phone_dir/.build/module-cache" "$phone_dir/Tests/DryTrackChecks.swift" -o "$phone_dir/.build/dry-track-checks" 2>/dev/null
"$phone_dir/.build/dry-track-checks"
"$phone_dir/.build/spatial-mixer-checks"
if [ "$have_sessions" = 1 ]; then python3 "$phone_dir/Tools/score_measured_walk.py" "$portfolio/pocket-measured-walk-build14-2026-12-03.json" > /dev/null; fi
if [ ! -s "$phone_dir/Resources/speech.aiff" ]; then printf '%s\n' 'Missing local speech resource.' >&2; exit 1; fi
if xcrun --sdk iphoneos --show-sdk-path >/dev/null 2>&1; then
    xcodebuild -project "$phone_dir/AnimatePhone.xcodeproj" -scheme AnimatePhone -configuration Debug -sdk "$build_sdk" -destination "$build_destination" -derivedDataPath "$phone_dir/.build/DeviceDerivedData" CODE_SIGNING_ALLOWED=NO build
else
    printf '%s\n' 'iOS SDK unavailable. Syntax/metadata/math checks passed; iOS type checking, build and device testing remain unverified.'
fi
