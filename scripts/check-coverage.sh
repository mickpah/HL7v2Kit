#!/bin/bash
# Fails when the library's line coverage falls below the floor given, in per cent.
# Run straight after `swift test --enable-code-coverage`, before another build replaces the test
# binary. Generated code is left out: codegen-drift checks it, and most of its accessors no test calls.
set -euo pipefail
floor=${1:?usage: check-coverage.sh <floor-percent>}
bin=$(swift build --show-bin-path)
bundle=$(ls -d "$bin"/*.xctest | head -1)
report=$(xcrun llvm-cov report "$bundle/Contents/MacOS/$(basename "$bundle" .xctest)" \
    -instr-profile "$bin/codecov/default.profdata" \
    -ignore-filename-regex '/Generated/' "$PWD/Sources/HL7v2Kit")
total=$(awk '$1 == "TOTAL" { print $10 }' <<< "$report" | tr -d '%')
[ -n "$total" ] || { echo "no TOTAL row in the coverage report"; exit 1; }
summary="Line coverage of Sources/HL7v2Kit, generated code left out: ${total}% (floor ${floor}%)"
echo "$summary"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then echo "$summary" >> "$GITHUB_STEP_SUMMARY"; fi
awk -v t="$total" -v f="$floor" 'BEGIN { exit !(t + 0 >= f + 0) }' || { echo "below the floor"; exit 1; }
