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
#   tools/simulateur.sh petit | grand    disposition sur petit et grand iPhone, portrait et paysage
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

# Démarre le simulateur et attend que la machine se calme : pendant les premières minutes,
# iOS indexe et prépare ses données, et les essais d'interface dépassent leurs délais.
start_device() { # simulateur
    xcrun simctl bootstatus "$1" -b > /dev/null
    local attempt load
    for attempt in $(seq 1 40); do
        load="$(sysctl -n vm.loadavg | awk '{print int($2)}')"
        echo "Charge $load pour $(sysctl -n hw.ncpu) cœurs, $(date +%T)"
        [[ $load -ge $(sysctl -n hw.ncpu) ]] || return 0
        sleep 15
    done
}

# 111 km plein nord, à 15 m/s : le trajet ne s'achève pas pendant la campagne.
start_route() { # simulateur
    xcrun simctl location "$1" start --speed=15 --interval=1 44.86,-0.56 45.86,-0.56
}

# Journaux écrits par l'application pendant les essais : ce que Core Location a livré.
collect_logs() { # simulateur
    local data
    data="$(xcrun simctl get_app_container "$1" fr.arsenal.rallyetripmeter data)"
    mkdir -p "$reports/journaux"
    find "$data/Documents" "$data/Library/Application Support" -name "*.jsonl" -exec cp {} "$reports/journaux/" \;
    python3 - "$reports/journaux" <<'PY'
import collections, json, sys
from pathlib import Path

for path in sorted(Path(sys.argv[1]).glob("*.jsonl")):
    ticks = [t for t in map(json.loads, path.read_text().splitlines()) if t["type"] == "tick"]
    if not ticks:
        continue
    last = ticks[-1]
    print(f"{path.name} : {last['tick_elapsed_ms'] / 1000:.0f} s, total {last['total_m']:.0f} m")
    print("  positions :", dict(collections.Counter(str(t.get("ios_admission")) for t in ticks)))
    print("  verdicts  :", dict(collections.Counter(str(t["verdict"]) for t in ticks)))
    for tick in ticks[:3]:
        print("  ", {k: v for k, v in tick.items() if v is not None and k not in ("v", "type")})
PY
}

run_app_tests() { # nom, nombre minimal d'essais, simulateur, cible
    run_tests "$1" "$2" "$3" test-without-building -project RallyeTripMeter.xcodeproj \
        -scheme RallyeTripMeter -only-testing:"$4"
}

run_tests() { # nom, nombre minimal d'essais, simulateur, action et options xcodebuild
    local name="$1" minimum="$2" device="$3" status
    shift 3
    # xcodebuild refuse d'écraser un résultat existant.
    rm -rf "${reports:?}/${name:?}.xcresult"
    set +e
    xcodebuild "$@" -destination "id=$device" -derivedDataPath "$derived" \
        -resultBundlePath "$reports/$name.xcresult" > "$reports/$name.log" 2>&1
    status=$?
    set -e
    grep -E "error:|✘|✔ Test run|Executed|DIAGNOSTIC|Test Case.*(passed|failed)|\*\* TEST" "$reports/$name.log" | sort -u | head -80 || true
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
    device="$(main_device)"
    status=0
    run_app_tests application 20 "$device" RallyeTripMeterTests || status=$?
    # xcodebuild ne sait pas lancer les tests d'un paquet depuis le schéma d'un projet.
    cd Packages/TripMeterCore
    run_tests coeur 140 "$device" test -scheme TripMeterCore-Package || status=$?
    exit "$status"
    ;;
interface)
    device="$(main_device)"
    start_device "$device"
    start_route "$device"
    status=0
    run_app_tests interface 5 "$device" RallyeTripMeterUITests || status=$?
    xcrun simctl location "$device" clear
    collect_logs "$device" || true
    exit "$status"
    ;;
sonde)
    device="$(main_device)"
    start_device "$device"
    for essai in testA_minuteriePrincipale testB_filSecondaire testD_script; do
        echo "=== $essai"
        [[ $essai != testD_script ]] || start_route "$device"
        xcodebuild test-without-building -project RallyeTripMeter.xcodeproj -scheme RallyeTripMeter \
            -only-testing:RallyeTripMeterUITests/Sonde/$essai -destination "id=$device" -derivedDataPath "$derived" \
            > "$reports/$essai.log" 2>&1 || true
        grep -E "SONDE|error:|Test Case.*(passed|failed)" "$reports/$essai.log" || tail -20 "$reports/$essai.log"
        data="$(xcrun simctl get_app_container "$device" fr.arsenal.rallyetripmeter data)" || continue
        rm -rf "$reports/journaux"; mkdir -p "$reports/journaux"
        find "$data/Documents" "$data/Library/Application Support" -name "*.jsonl" -newer "$reports/compiler.log" -exec mv {} "$reports/journaux/" \;
        python3 - "$reports/journaux" <<'PY'
import json, sys
from pathlib import Path
for path in sorted(Path(sys.argv[1]).glob("*.jsonl")):
    print("---", path.name)
    for t in map(json.loads, path.read_text().splitlines()):
        if t["type"] == "tick":
            print("  ", t["tick_elapsed_ms"], t.get("ios_admission"), t.get("ios_age_ms"), t["verdict"], t.get("accuracy_m"), t.get("speed_mps"), t.get("ios_fix_speed_mps"), round(t["total_m"]))
PY
    done
    ;;
sonde-menu)
    device="$(large_device)"
    start_device "$device"
    xcodebuild test-without-building -project RallyeTripMeter.xcodeproj -scheme RallyeTripMeter \
        -only-testing:RallyeTripMeterUITests/Sonde/testE_menu -destination "id=$device" -derivedDataPath "$derived" \
        > "$reports/menu.log" 2>&1 || true
    grep -E "SONDE|error:|Test Case.*(passed|failed)|retry" "$reports/menu.log" || tail -20 "$reports/menu.log"
    ;;
petit | grand)
    if [[ "$1" == petit ]]; then device="$(small_device)"; else device="$(large_device)"; fi
    start_device "$device"
    run_app_tests "disposition-$1" 1 "$device" RallyeTripMeterUITests/TripUITests/test4_Disposition
    ;;
captures)
    mkdir -p "$reports/captures"
    for result in "$reports"/interface.xcresult "$reports"/disposition-*.xcresult; do
        [[ -d "$result" ]] || continue
        raw="$(mktemp -d)"
        xcrun xcresulttool export attachments --path "$result" --output-path "$raw"
        python3 - "$raw" "$reports/captures" <<'PY'
import json, re, shutil, subprocess, sys
from pathlib import Path

raw, target = Path(sys.argv[1]), Path(sys.argv[2])
shown = 0
for test in json.loads((raw / "manifest.json").read_text()):
    for item in test["attachments"]:
        source, name = raw / item["exportedFileName"], item["suggestedHumanReadableName"]
        if name.startswith("App UI hierarchy") and shown < 2:
            shown += 1
            print(f"--- Écran au moment d'un échec ({test['testIdentifier']})")
            print("\n".join(line[:240] for line in source.read_text().splitlines()[:90]))
        elif name.startswith("UI Snapshot"):
            image = f"echec-{test['testIdentifier'].split('/')[-1].strip('()').lower()}-{name[-11:-3]}.png"
            subprocess.run(["sips", "-s", "format", "png", source, "--out", target / image], stdout=subprocess.DEVNULL)
        elif name.endswith(".png"):
            name = re.sub(r"_\d+_[0-9A-F-]{36}(?=\.)", "", name)
            shutil.copy(source, target / name.replace(" ", "-").lower())
PY
    done
    ls "$reports/captures"
    ;;
*)
    sed -n '4,15p' "$0"
    exit 2
    ;;
esac
