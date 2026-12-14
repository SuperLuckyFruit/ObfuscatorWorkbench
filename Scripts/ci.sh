#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

scratch="$(mktemp -d "${TMPDIR:-/tmp}/workbench-ci.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT
mkdir -p "$scratch/ObfuscatorWorkbench"
export OBF_WORKBENCH_DB="$scratch/ObfuscatorWorkbench/workbench.sqlite3"
export OBF_BUILD_ROOT="${OBF_BUILD_ROOT:-$PWD/build}"
unset OBF_WORKBENCH_RESOURCES OBF_WORKBENCH_LANG OBF_UI_SNAPSHOT_DIR OBF_SWIFT_SCRATCH

uname -m
swift --version
xcodebuild -version
xcrun --sdk iphoneos --show-sdk-version
# Record the signing variant exercised by the Xcode selection integration test.
# Only emit the requirement, which omits the installation path.
developer="$(xcode-select -p)"
if [[ "$developer" == *.app/Contents/Developer ]]; then
    /usr/bin/codesign -d -r- "${developer%/Contents/Developer}" 2>&1 | sed -n '/^designated => /p'
fi
if [[ -e .git ]]; then
    /usr/bin/python3 Scripts/check_distribution.py --staged
fi

swift build
bash Scripts/build_app.sh
/usr/bin/python3 Scripts/check_distribution.py --app "$OBF_BUILD_ROOT/ObfuscatorWorkbench.app"

result=0
swift test 2>&1 | tee "$scratch/tests.log" || result=$?
awk '
    /^Test Case / && / passed \(/ { passed++ }
    /^Test Case / && / failed \(/ { failed++ }
    /^Test Case / && / skipped \(/ {
        skipped++
        print
        if ($0 !~ /testInstalledToolsAndRepairOnMacWithXcode|testCompiledNIBArchiveAndNSKeyedArchiverSynchronization/) {
            unexpected++
        }
    }
    END {
        printf "XCTest results — %d passed, %d failed, %d skipped\n", passed, failed, skipped
        if (!passed || failed || unexpected) exit 1
    }
' "$scratch/tests.log" > "$scratch/summary" || result=1
cat "$scratch/summary"
if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
    cat "$scratch/summary" >> "$GITHUB_STEP_SUMMARY"
fi
exit "$result"
