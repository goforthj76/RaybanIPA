#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
swift test
xcodebuild -project RayVision.xcodeproj -scheme RayVision -destination 'generic/platform=iOS Simulator' -configuration Debug CODE_SIGNING_ALLOWED=NO build
xcodebuild -project RayVision.xcodeproj -scheme RayVision -destination 'generic/platform=iOS' -configuration Debug CODE_SIGNING_ALLOWED=NO build
