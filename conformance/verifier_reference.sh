#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Antoine VALENTIN
#
# Vérifie que les références versionnées sont bien ce que décide le code Android au
# commit épinglé : corpus identique, puis tout est recalculé et comparé octet à octet.
# Usage : conformance/verifier_reference.sh [--regenerer] [dépôt Android local]
#   --regenerer : remplace les références au lieu de les comparer
set -euo pipefail
cd "$(dirname "$0")"
regenerate=false
if [[ "${1:-}" == --regenerer ]]; then regenerate=true; shift; fi
source android-reference/REFERENCE
android-reference/build.sh "$@"
repository="${1:-.work/android}"

fresh="$(mktemp -d)"
mkdir "$fresh/corpus" "$fresh/scenarios" "$fresh/golden" "$fresh/application" "$fresh/golden-application"
git -C "$repository" archive "$COMMIT" app/src/test/resources/replay \
    | tar -x -C "$fresh/corpus" --strip-components=5 --exclude='*.gpx'
diff -r "$fresh/corpus" corpus
echo "Corpus identique à celui du dépôt Android"

python3 tools/generate_scenarios.py "$fresh/scenarios"
python3 tools/oracle_application.py "$fresh/scenarios" "$fresh/application"
harness() { java -jar .work/harness.jar "$@"; }
harness trace "$fresh/scenarios" "$fresh/golden"
harness application "$fresh/scenarios" "$fresh/application" "$fresh/golden-application"
harness numbers "$fresh/scenarios/numbers.txt" "$fresh/golden/numbers.txt"
harness codec corpus "$fresh/golden/codec.txt"

for directory in scenarios golden application golden-application; do
    if $regenerate; then
        rm -rf "${directory:?}"
        cp -R "$fresh/$directory" "$directory"
    else
        diff -rq "$fresh/$directory" "$directory"
    fi
done
if $regenerate; then echo "Références régénérées : relire les différences avec git diff"
else echo "Références reproduites à l'identique"; fi
