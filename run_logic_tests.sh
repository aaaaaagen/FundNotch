#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/fundnotch-logic-tests.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT

SDK_PATH="$(xcrun --sdk macosx --show-sdk-path)"
FALLBACK_SDK="/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk"
if [[ -d "$FALLBACK_SDK" ]]; then
  SDK_PATH="$FALLBACK_SDK"
fi

swiftc \
  -sdk "$SDK_PATH" \
  -module-cache-path "$TEST_DIR/module-cache" \
  -parse-as-library \
  "$ROOT_DIR/Sources/FundNotch/TradingCalendar.swift" \
  "$ROOT_DIR/Sources/FundNotch/RecommendationRules.swift" \
  "$ROOT_DIR/Sources/FundNotch/ClientAlertModels.swift" \
  "$ROOT_DIR/Sources/FundNotch/ClientAlertPolicy.swift" \
  "$ROOT_DIR/Sources/FundNotch/EstimateCalibrationRules.swift" \
  "$ROOT_DIR/Sources/FundNotch/PortfolioMath.swift" \
  "$ROOT_DIR/Sources/FundNotch/ImportValueParser.swift" \
  "$ROOT_DIR/Sources/FundNotch/FundNotchStorage.swift" \
  "$ROOT_DIR/Sources/FundNotch/PersistenceStore.swift" \
  "$ROOT_DIR/Sources/FundNotch/AlipayTransactionImport.swift" \
  "$ROOT_DIR/Sources/FundNotch/PortfolioIntelligence.swift" \
  "$ROOT_DIR/Sources/FundNotch/PortfolioBenchmarkAnalytics.swift" \
  "$ROOT_DIR/Sources/FundNotch/MarketFundFlowParser.swift" \
  "$ROOT_DIR/Sources/FundNotch/PortfolioDiscipline.swift" \
  "$ROOT_DIR/Sources/FundNotch/FundComparison.swift" \
  "$ROOT_DIR/Sources/FundNotch/DailyPortfolioBrief.swift" \
  "$ROOT_DIR/Sources/FundNotch/DailyPortfolioBriefExport.swift" \
  "$ROOT_DIR/Sources/FundNotch/FundImportantEvents.swift" \
  "$ROOT_DIR/Tests/FundNotchLogicTests/LogicTests.swift" \
  -o "$TEST_DIR/FundNotchLogicTests"

"$TEST_DIR/FundNotchLogicTests"
