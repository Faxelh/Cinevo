#!/bin/bash
# Essais du code Android qui n'a pas besoin d'un téléphone (lancés par .github/workflows/tests.yml sur Linux).
set -euo pipefail
cd "$(dirname "$0")/../.."
SORTIE=$(mktemp -d)
CODE=android/app/src/main/java/com/faxel/app
kotlinc "$CODE/data/Recall.kt" android/Essais/*.kt -include-runtime -d "$SORTIE/essais.jar"
java -cp "$SORTIE/essais.jar" MainKt tests/fixtures
