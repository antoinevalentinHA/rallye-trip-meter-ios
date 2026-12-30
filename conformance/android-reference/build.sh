#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Compile le harnais avec les sources Android du commit épinglé dans REFERENCE.
#
# Usage : build.sh [dépôt Android local]
# Sans argument, le dépôt public est cloné dans conformance/.work. Un dépôt local
# n'est que lu : les sources sont extraites du commit par `git archive`.
# Prérequis : kotlinc 2.2 ou plus, JDK 21 ou plus.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
work="$here/../.work"
source "$here/REFERENCE"
rm -rf "$work/src" && mkdir -p "$work/src"

if [[ $# -ge 1 ]]; then
    repository="$1"
else
    repository="$work/android"
    if [[ ! -d "$repository" ]]; then
        git clone --quiet --filter=blob:none --no-checkout "$REPOSITORY" "$repository"
    fi
fi
git -C "$repository" archive "$COMMIT" app/src/main/java | tar -x -C "$work/src"

base="$work/src/app/src/main/java/fr/arsenal/rallyetripmeter"
# Uniquement du Kotlin pur : aucun fichier dépendant d'Android ou de Compose.
kotlinc -nowarn -include-runtime -jvm-target 21 -d "$work/harness.jar" \
    "$base/domain" \
    "$base/runtime/TripRuntime.kt" "$base/runtime/TripRuntimeEvent.kt" \
    "$base/ui/model" "$base/ui/mapper" \
    "$here/Harness.kt"
echo "Harnais compilé depuis $COMMIT : $work/harness.jar"
