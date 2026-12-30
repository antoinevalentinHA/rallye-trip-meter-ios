#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Antoine VALENTIN
"""Mutation ciblée : chaque règle critique est violée à dessein, les tests doivent échouer.

Usage : tools/mutation.py [--jobs N] [--report fichier.md] [--only texte]

Le dépôt n'est jamais modifié : le travail se fait sur des copies temporaires. Pour
chaque mutant, le rapport distingue les tests contractuels du banc Android/iOS, afin de
voir ce que chacun détecte à lui seul. Code de sortie 1 si un mutant survit.
"""
import argparse
import re
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from queue import Queue

ROOT = Path(__file__).resolve().parent.parent
CORE = "Packages/TripMeterCore/Sources/TripMeterCore/"
FILTER, RUNTIME = "Measure/GpsAccumulationFilter.swift", "Runtime/TripRuntime.swift"
ADMISSION, MONITOR = "Acquisition/SampleAdmission.swift", "Acquisition/SignalMonitor.swift"
CONTROLLER, POLICY = "Trip/TripController.swift", "Acquisition/AcquisitionPolicy.swift"

# (règle violée, fichier, texte d'origine, remplacement)
MUTANTS = [
    ("I-TUNING-FIGÉ plancher", "Measure/FilterTuning.swift", "noiseFloorMeters = 2.0", "noiseFloorMeters = 2.1"),
    ("I-TUNING-FIGÉ plancher en mouvement", "Measure/FilterTuning.swift", "movingNoiseFloorMeters = 1.4", "movingNoiseFloorMeters = 1.3"),
    ("I-TUNING-FIGÉ hystérésis", "Measure/FilterTuning.swift", "detectionHysteresisSamples = 8", "detectionHysteresisSamples = 7"),
    ("DE-22 vitesse stationnaire", FILTER, "speed < tuning.stationarySpeedMetersPerSecond", "speed <= tuning.stationarySpeedMetersPerSecond"),
    ("DE-16 plancher de bruit ignoré", FILTER, "if distance < movementFloor(previous, current, moving: moving) {", "if distance < 0 {"),
    ("DE-16 plancher sans vitesse", FILTER, "max(previous.accuracyMeters ?? 0.0, current.accuracyMeters ?? 0.0)", "min(previous.accuracyMeters ?? 0.0, current.accuracyMeters ?? 0.0)"),
    ("DE-07 garde de saut", FILTER, "return impliedKmh > tuning.maxPlausibleSpeedKmh", "return false"),
    ("DE-17 durée nulle ou négative", FILTER, "guard elapsedMillis > 0 else { return true }", "guard elapsedMillis > 0 else { return false }"),
    ("D-01 distance non finie", FILTER, "guard distance.isFinite else { return true }", "guard distance.isFinite else { return false }"),
    ("I-GEL-ARRÊT dérive suivie", FILTER, "return gated(tripState, center, movingStreak: 0,", "return gated(tripState, sample, movingStreak: 0,"),
    ("I-GEL-ARRÊT hystérésis perdue", FILTER, "movingStreak: movingStreak, stationaryStreak: 0)\n        }", "movingStreak: 0, stationaryStreak: 0)\n        }"),
    ("I-CRÉDIT-DÉPART perdu", FILTER, "applyPair(to: tripState, previous: center, current: sample, moving: false)", "applyPair(to: tripState, previous: sample, current: sample, moving: false)"),
    ("I-AVANCE-MOUV ancre figée sur rejet", FILTER, "                anchor: sample,\n                machineState: isStill", "                anchor: pair.verdict == .acceptedSegment ? sample : anchor,\n                machineState: isStill"),
    ("I-RETOUR-ARRÊT supprimé", FILTER, "let isStill = stationaryStreak >= tuning.detectionHysteresisSamples", "let isStill = false"),
    ("I-RETOUR-ARRÊT compteur non remis à zéro", FILTER, "stationaryStreak: isStill ? 0 : stationaryStreak", "stationaryStreak: stationaryStreak"),
    ("I-10 distance hors session active", FILTER, "guard state.sessionState == .running else { return (state, .ignoredNotRunning) }", ""),
    ("Partiel non alimenté", FILTER, "next.partialDistanceMeters += distance", ""),
    ("Haversine rayon", "Measure/Haversine.swift", "6_371_000.0", "6_371_001.0"),
    ("Doublon non reconnu", "Measure/MeasurementPipeline.swift", "if sample == filterState.anchor {", "if false {"),
    ("DE-18 coordonnées", ADMISSION, "              isValidCoordinate(latitude: latitude, longitude: longitude)\n", "              true\n"),
    ("LE-06 vitesse fabriquée", ADMISSION, "speedMetersPerSecond: hasSpeed ? speed : nil", "speedMetersPerSecond: hasSpeed ? speed : 0"),
    ("DE §7.2 position périmée", ADMISSION, "abs(wallMillis - fix.timestampMillis) <= policy.maxLocationAgeMillis", "true"),
    ("DE-06 précision", ADMISSION, "guard fix.horizontalAccuracy <= policy.maxAccuracyDegradedMeters else", "guard fix.horizontalAccuracy <= 1_000 else"),
    ("DE-06 seuil", POLICY, "maxAccuracyDegradedMeters = 30.0", "maxAccuracyDegradedMeters = 31.0"),
    ("DE-17 temps non monotone admis", ADMISSION, "guard last > wallMillis + clockToleranceMillis else", "guard true else"),
    ("LE-15 recul d'horloge", ADMISSION, "guard last > wallMillis + clockToleranceMillis else", "guard false else"),
    ("LE-11 trou temporel", ADMISSION, "reset = .timeGap", "reset = nil"),
    ("DE-05 référence prise sur refus", ADMISSION, "        if sample == lastAdmitted { return .duplicate(sample) }\n", "        if sample == lastAdmitted { return .duplicate(sample) }\n        defer { lastAdmitted = sample }\n"),
    ("Relecture recomptée à l'arrêt", ADMISSION, "        if sample == lastAdmitted { return .duplicate(sample) }\n", ""),
    ("LE-09 perte jamais signalée", MONITOR, "hasReportedLoss = true\n        return true", "return false"),
    ("LE §7 seuil de perte", POLICY, "gpsLostAfterMillis: Int64 = 10_000", "gpsLostAfterMillis: Int64 = 12_000"),
    ("Statut OK après refus", MONITOR, "if let refused, !isLost(refused, now) {", "if let refused, now - refused.atMillis <= policy.speedTimeoutMillis {"),
    ("Statut dégradé masqué", MONITOR, "accuracy <= policy.maxAccuracyOkMeters", "accuracy <= policy.maxAccuracyDegradedMeters"),
    ("Vitesse périmée affichée", MONITOR, "now - admitted.atMillis <= policy.speedTimeoutMillis,", "now >= admitted.atMillis,"),
    ("DE-24 plancher de vitesse", MONITOR, "return speed < policy.stationarySpeedMetersPerSecond ? 0.0 : speed", "return speed"),
    ("I-12 pause rattrapée", RUNTIME, "resetReference(previous == .stopped ? .sessionStart : .resume)", "if previous == .stopped { resetReference(.sessionStart) }"),
    ("TC-16 arrêt rattrapé", RUNTIME, "resetReference(previous == .stopped ? .sessionStart : .resume)", "if previous == .paused { resetReference(.resume) }"),
    ("DE-11 perte rattrapée", RUNTIME, "if monitor.pollLoss(atMillis: now) { resetReference(.gpsLost) }\n\n", "_ = monitor.pollLoss(atMillis: now)\n\n"),
    ("LE-11 trou rattrapé", RUNTIME, "if let reset { resetReference(reset) }", ""),
    ("TC-16 nouveau parcours", RUNTIME, "} else if command == .newRun {\n            resetReference(.newRun)\n        }", "}"),
    ("Gel de 8 s après un trou", POLICY, "var restartsMachine: Bool { self == .sessionStart || self == .resume }", "var restartsMachine: Bool { true }"),
    ("TC-14 mesure en pause", RUNTIME, "guard state.sessionState == .running else { return }\n        let outcome", "guard needsAcquisition else { return }\n        let outcome"),
    ("I-17 restauration active", RUNTIME, "state.sessionState = .paused\n", ""),
    ("TC-04 commande non sauvegardée", RUNTIME, "            resetReference(.newRun)\n        }\n        persist()", "            resetReference(.newRun)\n        }"),
    ("TC-23 accumulation non sauvegardée", RUNTIME, "if throttle.shouldSave(TripStateSnapshot(state), atMillis: clock.monotonicMillis) { persist() }", ""),
    ("TC-23 sauvegarde trop espacée", "Persistence/ValueStore.swift", "defaultIntervalMillis: Int64 = 5_000", "defaultIntervalMillis: Int64 = 15_000"),
    ("Échec de sauvegarde caché", RUNTIME, "// L'état mémoire reste la source de vérité (TC-22) ; l'échec est affiché.\n            hasPersistenceFailure = true", ""),
    ("TD-12 vitesse en pause", RUNTIME, "state.sessionState == .running\n                ? monitor.speedMetersPerSecond(atMillis: now) : 0.0", "monitor.speedMetersPerSecond(atMillis: now)"),
    ("LE-16 acquisition à l'arrêt", RUNTIME, "public var needsAcquisition: Bool { state.sessionState != .stopped }", "public var needsAcquisition: Bool { true }"),
    ("Observabilité : motif de refus perdu", RUNTIME, "TickLogAnnotations(refusal: refusal, referenceReset: unreportedReset)", "TickLogAnnotations(refusal: nil, referenceReset: unreportedReset)"),
    ("Observabilité : rupture de référence perdue", RUNTIME, "TickLogAnnotations(refusal: refusal, referenceReset: unreportedReset)", "TickLogAnnotations(refusal: refusal, referenceReset: nil)"),
    ("Observabilité : silence GPS non consigné", RUNTIME, "if silence >= policy.silentTickAfterMillis, sinceLastTick >= 900 {", "if false {"),
    ("I-07 partiel remis à zéro touche le total", CONTROLLER, "case .resetPartial: next.partialDistanceMeters = 0.0", "case .resetPartial: next.partialDistanceMeters = 0.0; next.totalDistanceMeters = 0.0"),
    ("I-08 correction du total", CONTROLLER, "case .adjustPartialPlus10: next.partialDistanceMeters = corrected(state, by: 10.0)", "case .adjustPartialPlus10: next.partialDistanceMeters = corrected(state, by: 10.0); next.totalDistanceMeters += 10"),
    ("I-03 partiel négatif", CONTROLLER, "max(0.0, state.partialDistanceMeters + delta)", "state.partialDistanceMeters + delta"),
    ("Remise à zéro du total efface le partiel", CONTROLLER, "case .resetTotal: next.totalDistanceMeters = 0.0", "case .resetTotal: next.totalDistanceMeters = 0.0; next.partialDistanceMeters = 0.0"),
    ("I-14 nouveau parcours partiel", CONTROLLER, "case .newRun:\n            next.totalDistanceMeters = 0.0\n", "case .newRun:\n"),
    ("I-13 arrêt efface", CONTROLLER, "case .stop: next.sessionState = .stopped", "case .stop: next.sessionState = .stopped; next.partialDistanceMeters = 0"),
    ("I-15 coefficient non borné", "Trip/CalibrationCoefficient.swift", "900...1100", "0...1100"),
    ("I-SEP coefficient sur la vitesse", "Display/TripDisplay.swift", "speedText = Self.speed(readout.speedMetersPerSecond)", "speedText = Self.speed(readout.speedMetersPerSecond.map { $0 * calibration.value })"),
    ("Affichage : coefficient ignoré", "Display/TripDisplay.swift", "totalText = Self.kilometers(readout.totalDistanceMeters, calibration)", "totalText = Self.kilometers(readout.totalDistanceMeters, .neutral)"),
    ("Affichage : vitesse inconnue présentée comme nulle", "Display/TripDisplay.swift", 'else { return "—" }', 'else { return "0 km/h" }'),
    ("JSONL I5 non fini", "Diagnostics/TickLogJSONL.swift", "if let value, !value.isFinite {", "if let value, value.isNaN, !value.isNaN {"),
    ("Interdiction ferme : dossier de travail publié", "Diagnostics/SessionTraceArchive.swift", "files(in: publishedDirectory, withExtension: Self.traceExtension)", "files(in: workDirectory, withExtension: Self.logExtension)"),
    ("Sauvegarde corrompue écrasée", "Persistence/ValueStore.swift", "try? FileManager.default.moveItem(at: url, to: aside)", ""),
    ("Sauvegarde négative acceptée", "Persistence/ValueStore.swift", "guard value.isFinite, value >= 0 else", "guard value.isFinite else"),
]

BENCH_SUITES = {"ConformanceTests", "CorpusTests"}


def run_mutant(directory, mutant):
    rule, name, original, replacement = mutant
    path = directory / CORE / name
    source = path.read_text(encoding="utf-8")
    if source.count(original) != 1:
        return rule, "INVALIDE", f"{source.count(original)} occurrences du texte visé"
    path.write_text(source.replace(original, replacement), encoding="utf-8")
    try:
        output = subprocess.run(
            ["swift", "test", "--package-path", str(directory / "Packages/TripMeterCore")],
            capture_output=True, text=True, timeout=600,
        )
        text = output.stdout + output.stderr
    finally:
        path.write_text(source, encoding="utf-8")
    if "Test run with" not in text and "Test run started" not in text:
        errors = [line for line in text.splitlines() if "error:" in line]
        return rule, "INVALIDE", errors[0] if errors else "compilation impossible"
    failed = set(re.findall(r"Suite (\w+) failed", text))
    if not failed:
        return rule, "SURVIT" if output.returncode == 0 else "TUÉ (arrêt brutal)", ""
    by = [label for label, hit in (("contrats", failed - BENCH_SUITES), ("banc", failed & BENCH_SUITES)) if hit]
    return rule, "TUÉ", " et ".join(by)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--jobs", type=int, default=4)
    parser.add_argument("--report", type=Path)
    parser.add_argument("--only", default="")
    options = parser.parse_args()
    selected = [m for m in MUTANTS if options.only.lower() in m[0].lower()]

    with tempfile.TemporaryDirectory(prefix="mutation-") as temporary:
        copies = Queue()
        ignore = shutil.ignore_patterns(".git", ".work", "DerivedData", "App", "reports")
        for index in range(min(options.jobs, len(selected))):
            copy = Path(temporary) / str(index)
            shutil.copytree(ROOT, copy, ignore=ignore)
            shutil.rmtree(copy / "Packages/TripMeterCore/.build", ignore_errors=True)
            copies.put(copy)

        def work(mutant):
            copy = copies.get()
            try:
                result = run_mutant(copy, mutant)
            finally:
                copies.put(copy)
            print(f"{result[1]:<10} {result[0]}  [{result[2]}]", flush=True)
            return result

        with ThreadPoolExecutor(options.jobs) as pool:
            results = list(pool.map(work, selected))

    alive = [r for r in results if not r[1].startswith("TUÉ")]
    print(f"\n{len(results) - len(alive)}/{len(results)} mutants tués")
    if options.report:
        rows = [f"| {rule} | {status} | {detail} |" for rule, status, detail in results]
        options.report.parent.mkdir(parents=True, exist_ok=True)
        options.report.write_text("\n".join([
            "# Rapport de mutation", "",
            f"**{len(results) - len(alive)}/{len(results)} mutants tués.** Généré par `tools/mutation.py`.", "",
            "| Règle violée | Résultat | Détectée par |", "|---|---|---|", *rows, "",
        ]), encoding="utf-8")
    return 1 if alive else 0


if __name__ == "__main__":
    sys.exit(main())
