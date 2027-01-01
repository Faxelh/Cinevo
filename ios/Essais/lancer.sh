#!/bin/bash
# Essais du code iPhone qui n'a pas besoin d'un téléphone (lancés par .github/workflows/tests.yml sur le Mac).
set -euo pipefail
cd "$(dirname "$0")/../.."
SORTIE=$(mktemp -d)
swiftc ios/Sources/Core/SignatureDate.swift ios/Sources/Core/MonthLedger.swift ios/Sources/Core/PlayJournal.swift ios/Sources/Core/Recall.swift ios/Sources/Core/KidsRules.swift ios/Sources/Core/VoiceFilter.swift ios/Sources/Core/FlashFinder.swift ios/Sources/Core/VoiceOrders.swift ios/Sources/Core/SweepRange.swift ios/Sources/Core/SubtitleBuilder.swift ios/Essais/*.swift -o "$SORTIE/essais"
"$SORTIE/essais" tests/fixtures
