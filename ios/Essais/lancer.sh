#!/bin/bash
# Essais du code iPhone qui n'a pas besoin d'un téléphone (lancés par .github/workflows/tests.yml sur le Mac).
set -euo pipefail
cd "$(dirname "$0")/../.."
SORTIE=$(mktemp -d)
swiftc ios/Sources/Core/SignatureDate.swift ios/Sources/Core/Recall.swift ios/Essais/*.swift -o "$SORTIE/essais"
"$SORTIE/essais" tests/fixtures
