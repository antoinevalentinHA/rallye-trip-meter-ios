#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Antoine VALENTIN
#
# Campagne iOS sur simulateur. Nécessite macOS et Xcode 16 ou plus.
#
#   tools/simulateur.sh compiler         application et tests, pour simulateur
#   tools/simulateur.sh compiler-iphone  Release arm64, sans signature (preuve de compilation)
#   tools/simulateur.sh unitaires        cœur, banc de conformité et tests hébergés
#   tools/simulateur.sh interface        parcours réels, position simulée à 15 m/s
#   tools/simulateur.sh dispositions     petit et grand iPhone, portrait et paysage
#   tools/simulateur.sh captures         extrait les captures des résultats
#
# Résultats dans reports/ (jamais versionné).
set -euo pipefail
cd "$(dirname "$0")/.."
reports="$PWD/reports"
derived="$PWD/build/DerivedData"
mkdir -p "$reports"

# Identifiant d'un simulateur du type demandé, créé au besoin sur le dernier iOS installé
# que ce Xcode sait piloter.
simulator() {
    local name="$1" type="com.apple.CoreSimulator.SimDeviceType.$2" runtime id
    runtime="$(xcrun simctl list runtimes available -j | python3 -c '
import json, sys
version = lambda text: [int(n) for n in text.split(".")][:2]
ios = [r for r in json.load(sys.stdin)["runtimes"] if r["platform"] == "iOS"]
usable = [r for r in ios if version(r["version"]) <= version(sys.argv[1])] or ios
print(max(usable, key=lambda r: version(r["version"]))["identifier"])' "$(xcrun --sdk iphonesimulator --show-sdk-version)")"
    id="$(xcrun simctl list devices available -j | python3 -c '
import json, sys
devices = json.load(sys.stdin)["devices"].get(sys.argv[1], [])
print(next((d["udid"] for d in devices if d["name"] == sys.argv[2]), ""))' "$runtime" "$name")"
    [[ -n "$id" ]] || id="$(xcrun simctl create "$name" "$type" "$runtime")"
    echo "$id"
}
main_device() { simulator "RTM iPhone 16 Pro" iPhone-16-Pro; }
small_device() { simulator "RTM iPhone SE" iPhone-SE-3rd-generation; }
large_device() { simulator "RTM iPhone 16 Pro Max" iPhone-16-Pro-Max; }

run_tests() { # nom, nombre minimal d'essais, simulateur, options xcodebuild
    local name="$1" minimum="$2" device="$3" status
    shift 3
    # xcodebuild refuse d'écraser un résultat existant.
    rm -rf "${reports:?}/${name:?}.xcresult"
    set +e
    xcodebuild test-without-building -project RallyeTripMeter.xcodeproj -scheme RallyeTripMeter \
        -destination "id=$device" -derivedDataPath "$derived" \
        -resultBundlePath "$reports/$name.xcresult" "$@" > "$reports/$name.log" 2>&1
    status=$?
    set -e
    grep -E "error:|✘|✔ Test run|Executed|Test Case.*(passed|failed)|\*\* TEST" "$reports/$name.log" | sort -u | head -80 || true
    # Un échec de lancement ne contient aucune de ces lignes : montrer la fin du journal.
    [[ $status -eq 0 ]] || tail -30 "$reports/$name.log"
    # Une sélection vide réussit sans rien exécuter : le nombre d'essais est donc exigé.
    xcrun xcresulttool get test-results summary --path "$reports/$name.xcresult" --compact \
        > "$reports/$name.json" || return 1
    python3 - "$reports/$name.json" "$minimum" <<'PY' || return 1
import json, sys
result = json.load(open(sys.argv[1]))
passed, failed = result["passedTests"], result["failedTests"]
print(f"{passed} essais réussis, {failed} échoués, {result['skippedTests']} ignorés")
sys.exit(passed < int(sys.argv[2]))
PY
    return "$status"
}

case "${1:-}" in
compiler)
    xcodebuild -version
    xcodebuild build-for-testing -project RallyeTripMeter.xcodeproj -scheme RallyeTripMeter \
        -destination "id=$(main_device)" -derivedDataPath "$derived" > "$reports/compiler.log" 2>&1 \
        || { grep -E "error:|warning:" "$reports/compiler.log" | sort -u; tail -5 "$reports/compiler.log"; exit 1; }
    grep -E "warning:" "$reports/compiler.log" | sort -u || true
    echo "Compilation pour simulateur réussie"
    ;;
compiler-iphone)
    xcodebuild build -project RallyeTripMeter.xcodeproj -scheme RallyeTripMeter -configuration Release \
        -destination "generic/platform=iOS" -derivedDataPath "$derived" CODE_SIGNING_ALLOWED=NO \
        > "$reports/compiler-iphone.log" 2>&1 \
        || { grep -E "error:|warning:" "$reports/compiler-iphone.log" | sort -u; exit 1; }
    app="$derived/Build/Products/Release-iphoneos/RallyeTripMeter.app"
    lipo -info "$app/RallyeTripMeter"
    /usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" -c "Print :MinimumOSVersion" "$app/Info.plist"
    ;;
unitaires)
    run_tests unitaires 140 "$(main_device)" \
        -only-testing:TripMeterCoreTests -only-testing:RallyeTripMeterTests
    ;;
interface)
    device="$(main_device)"
    xcrun simctl bootstatus "$device" -b
    # 111 km plein nord : le trajet ne s'achève pas pendant la campagne.
    xcrun simctl location "$device" start --speed=15 --interval=1 44.86,-0.56 45.86,-0.56
    status=0
    run_tests interface 5 "$device" -only-testing:RallyeTripMeterUITests || status=$?
    xcrun simctl location "$device" clear
    exit "$status"
    ;;
dispositions)
    status=0
    for device in "$(small_device)" "$(large_device)"; do
        xcrun simctl bootstatus "$device" -b > /dev/null
        run_tests "disposition-$device" 1 "$device" \
            -only-testing:RallyeTripMeterUITests/TripUITests/test4_Disposition || status=$?
        xcrun simctl shutdown "$device"
    done
    exit "$status"
    ;;
captures)
    mkdir -p "$reports/captures"
    for result in "$reports"/interface.xcresult "$reports"/disposition-*.xcresult; do
        [[ -d "$result" ]] || continue
        raw="$(mktemp -d)"
        xcrun xcresulttool export attachments --path "$result" --output-path "$raw"
        python3 - "$raw" "$reports/captures" <<'PY'
import json, re, shutil, sys
from pathlib import Path

raw, target = Path(sys.argv[1]), Path(sys.argv[2])
for test in json.loads((raw / "manifest.json").read_text()):
    for item in test["attachments"]:
        name = re.sub(r"_\d+_[0-9A-F-]{36}(?=\.)", "", item["suggestedHumanReadableName"])
        if name.endswith(".png"):
            shutil.copy(raw / item["exportedFileName"], target / name.replace(" ", "-").lower())
PY
    done
    ls "$reports/captures"
    ;;
*)
    sed -n '4,15p' "$0"
    exit 2
    ;;
esac
