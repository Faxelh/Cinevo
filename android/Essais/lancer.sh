#!/bin/bash
# Essais du code Android qui n'a pas besoin d'un téléphone (lancés par .github/workflows/tests.yml sur Linux).
set -euo pipefail
cd "$(dirname "$0")/../.."
SORTIE=$(mktemp -d)
CODE=android/app/src/main/java/com/faxel/app
kotlinc "$CODE/data/MonthLedger.kt" "$CODE/data/Recall.kt" "$CODE/data/KidsRules.kt" "$CODE/data/FlashFinder.kt" "$CODE/data/VoiceOrders.kt" "$CODE/data/SweepRange.kt" "$CODE/data/SubtitlePacing.kt" "$CODE/data/SubtitleBuilder.kt" "$CODE/data/SpeechCutter.kt" android/Essais/*.kt -include-runtime -d "$SORTIE/essais.jar"
java -cp "$SORTIE/essais.jar" MainKt tests/fixtures
