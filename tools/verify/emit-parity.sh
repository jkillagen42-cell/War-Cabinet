#!/usr/bin/env bash
# Regenerates shared/parity-corpus.json from the Swift engine on macOS.
#
# Usage: tools/verify/emit-parity.sh [output.json]
#
# The Swift engine is the original implementation; the C# engine must
# reproduce every value. Run this after a rule change, then run the .NET tests.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OUTPUT="${1:-$ROOT/shared/parity-corpus.json}"
BUILD_DIR="$(mktemp -d)"
trap 'rm -rf "$BUILD_DIR"' EXIT

SOURCES=(
  "$ROOT/War Cabinet Mobile/Domain/GameModels.swift"
  "$ROOT/War Cabinet Mobile/Domain/Campaign.swift"
  "$ROOT/War Cabinet Mobile/Domain/Order.swift"
  "$ROOT/War Cabinet Mobile/Domain/UnitCatalogue.swift"
  "$ROOT/War Cabinet Mobile/Domain/UnitRecordCoder.swift"
  "$ROOT/War Cabinet Mobile/Domain/CatalogueLoader.swift"
  "$ROOT/War Cabinet Mobile/Engine/DamageCalculator.swift"
  "$ROOT/War Cabinet Mobile/Engine/CombatEngine.swift"
  "$ROOT/War Cabinet Mobile/Engine/CombatSimulator.swift"
  "$ROOT/War Cabinet Mobile/Cabinet/Advisors.swift"
  "$ROOT/War Cabinet Mobile/Cabinet/Cabinet.swift"
  "$ROOT/War Cabinet Mobile/Cabinet/DecisionRanking.swift"
  "$ROOT/War Cabinet Mobile/Cabinet/CampaignDigest.swift"
  "$ROOT/War Cabinet Mobile/Cabinet/ProvinceDossier.swift"
  "$ROOT/tools/verify/OperationalStatusShim.swift"
  "$ROOT/tools/verify/AppSettingsShim.swift"
  "$ROOT/tools/verify/ParityEmit.swift"
)

# Some hosts need the SDK path passed explicitly (swiftc otherwise looks for a
# standard library matching the host's exact OS version, which an Xcode beta
# may not carry), so fall back to xcrun's SDK path.
if ! swiftc -O -parse-as-library -o "$BUILD_DIR/parity-emit" "${SOURCES[@]}"; then
  SDK="$(xcrun --show-sdk-path)"
  swiftc -sdk "$SDK" -O -parse-as-library -o "$BUILD_DIR/parity-emit" "${SOURCES[@]}"
fi
"$BUILD_DIR/parity-emit" "$ROOT/shared/unit-catalogue.txt" "$OUTPUT"
