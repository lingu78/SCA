#!/bin/bash
# Kör kontrollerna av poängreglerna (SCA/Game/ActionScore.swift), av hur
# flödet behåller inlägg när en hämtning misslyckas (SCA/Cloud/FeedMerge.swift),
# av vilka vänbilder som ger en notis (SCA/Notifications/FriendPostAlerts.swift),
# av inbjudans titel (SCA/Cloud/ShareLook.swift), av vilka vänner som delar
# åt vilket håll (SCA/Cloud/FriendLinks.swift) och av hur full iCloud-lagring
# känns igen (SCA/Cloud/CloudErrors.swift) på en Mac.
# Behöver bara Xcodes kommandoradsverktyg, ingen simulator.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
xcrun swiftc -target "$(uname -m)-apple-macos14" \
  SCA/Game/ActionScore.swift \
  SCA/Notifications/PhotoSignalSchedule.swift \
  SCA/Cloud/FeedMerge.swift \
  SCA/Cloud/PostLifetime.swift \
  SCA/Notifications/FriendPostAlerts.swift \
  SCA/Cloud/ShareLook.swift \
  SCA/Cloud/FriendLinks.swift \
  SCA/Cloud/CloudErrors.swift \
  Tests/ScoringTests/main.swift \
  -o build/scoring-tests
build/scoring-tests
