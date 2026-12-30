#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Antoine VALENTIN
#
# Vérifie que les références versionnées sont bien ce que décide le code Android au
# commit épinglé : corpus identique, puis traces recalculées et comparées octet à octet.
# Usage : conformance/verifier_reference.sh [dépôt Android local]
set -euo pipefail
cd "$(dirname "$0")"
source android-reference/REFERENCE
android-reference/build.sh "$@"
repository="${1:-.work/android}"

fresh="$(mktemp -d)"
mkdir "$fresh/corpus" "$fresh/golden" "$fresh/golden-application"
git -C "$repository" archive "$COMMIT" app/src/test/resources/replay \
    | tar -x -C "$fresh/corpus" --strip-components=5 --exclude='*.gpx'
diff -r "$fresh/corpus" corpus
echo "Corpus identique à celui du dépôt Android"

java -jar .work/harness.jar trace scenarios "$fresh/golden"
java -jar .work/harness.jar numbers scenarios/numbers.txt "$fresh/golden/numbers.txt"
java -jar .work/harness.jar codec corpus "$fresh/golden/codec.txt"
diff -rq "$fresh/golden" golden
tools/oracle_application.py
git diff --exit-code --stat -- application
java -jar .work/harness.jar application scenarios application "$fresh/golden-application"
diff -rq "$fresh/golden-application" golden-application
echo "Références Android reproduites à l'identique"
