#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Antoine VALENTIN
"""Mutation ciblée : chaque règle critique est violée à dessein, les tests doivent échouer.

Usage : tools/mutation.py [--jobs N] [--report fichier.md] [--only texte] [--part 1/4]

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
LOSSES, STORE = "Runtime/LossEstimator.swift", "Persistence/ValueStore.swift"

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
    ("DE §7.2 position périmée", ADMISSION, "if abs(timestamp - (wallMillis + offsetMillis)) <= maxAgeMillis {", "if true {"),
    ("DE-06 précision", ADMISSION, "guard fix.horizontalAccuracy <= policy.maxAccuracyDegradedMeters else", "guard fix.horizontalAccuracy <= 1_000 else"),
    ("DE-06 seuil", POLICY, "maxAccuracyDegradedMeters = 30.0", "maxAccuracyDegradedMeters = 31.0"),
    ("DE-17 temps non monotone admis", ADMISSION, "guard last > sourceNow + clockToleranceMillis else", "guard true else"),
    ("LE-15 recul d'horloge", ADMISSION, "guard last > sourceNow + clockToleranceMillis else", "guard false else"),
    ("LE-11 trou temporel", ADMISSION, "reset = .timeGap", "reset = nil"),
    ("DE-05 référence prise sur refus", ADMISSION, "        guard fix.horizontalAccuracy <= policy", "        defer { lastAdmitted = sample }\n        guard fix.horizontalAccuracy <= policy"),
    ("Relecture recomptée à l'arrêt", ADMISSION, "        if sample == lastAdmitted { return Decision(.duplicate, sample: sample) }\n", ""),
    ("LE-09 perte jamais signalée", MONITOR, "hasReportedLoss = true\n        recentSpeeds = []\n        return true", "return false"),
    ("LE §7 seuil de perte", POLICY, "gpsLostAfterMillis: Int64 = 10_000", "gpsLostAfterMillis: Int64 = 12_000"),
    ("Statut OK après refus", MONITOR, "if let refused, !isLost(refused, now), !isRecent(admitted, now) {", "if let refused, admitted == nil, !isLost(refused, now) {"),
    ("Statut dégradé masqué", MONITOR, "accuracy <= policy.maxAccuracyOkMeters", "accuracy <= policy.maxAccuracyDegradedMeters"),
    ("Vitesse périmée affichée", MONITOR, "guard isRecent(admitted, now), let speed", "guard let speed"),
    ("DE-24 plancher de vitesse", MONITOR, "return speed < policy.stationarySpeedMetersPerSecond ? 0.0 : speed", "return speed"),
    ("I-12 pause rattrapée", RUNTIME, "resetReference(previous == .stopped ? .sessionStart : .resume)", "if previous == .stopped { resetReference(.sessionStart) }"),
    ("TC-16 arrêt rattrapé", RUNTIME, "resetReference(previous == .stopped ? .sessionStart : .resume)", "if previous == .paused { resetReference(.resume) }"),
    ("DE-11 perte rattrapée", RUNTIME, "if monitor.pollLoss(atMillis: now) { resetReference(.gpsLost) }\n\n", "_ = monitor.pollLoss(atMillis: now)\n\n"),
    ("LE-11 trou rattrapé", RUNTIME, "            if let reset = decision.reset { resetReference(reset) }\n", ""),
    ("TC-16 nouveau parcours", RUNTIME, "            resetReference(.newRun)\n", ""),
    ("A-4 position d'avant NOUVEAU PARCOURS", RUNTIME, "            if state.sessionState == .running { beginMeasuring() }\n", ""),
    ("Gel de 8 s après un trou ou une reprise", POLICY, "var restartsMachine: Bool { self == .sessionStart }", "var restartsMachine: Bool { true }"),
    ("Nouvelle session déjà en mouvement", POLICY, "var restartsMachine: Bool { self == .sessionStart }", "var restartsMachine: Bool { false }"),
    ("TC-14 mesure en pause", RUNTIME, "guard state.sessionState == .running else { return }\n        let previousTotal", "guard needsAcquisition else { return }\n        let previousTotal"),
    ("I-17 restauration active", RUNTIME, "state.sessionState = .paused\n", ""),
    ("TC-04 commande non sauvegardée", RUNTIME, "sessionDidChange(from: previousSession) }\n        persist()", "sessionDidChange(from: previousSession) }"),
    ("TC-23 accumulation non sauvegardée", RUNTIME, "if throttle.shouldSave(snapshot, atMillis: clock.monotonicMillis) { persist() }", ""),
    ("TC-23 sauvegarde trop espacée", STORE, "defaultIntervalMillis: Int64 = 5_000", "defaultIntervalMillis: Int64 = 15_000"),
    ("Échec de sauvegarde caché", RUNTIME, "// L'état mémoire reste la source de vérité (TC-22) ; l'échec est affiché.\n            hasPersistenceFailure = true", ""),
    ("TD-12 vitesse en pause", RUNTIME, "state.sessionState == .running\n                ? monitor.speedMetersPerSecond(atMillis: now) : 0.0", "monitor.speedMetersPerSecond(atMillis: now)"),
    ("LE-16 acquisition à l'arrêt", RUNTIME, "public var needsAcquisition: Bool { state.sessionState != .stopped }", "public var needsAcquisition: Bool { true }"),
    ("Observabilité : motif de refus perdu", RUNTIME, "TickLogAnnotations(admission: decision.outcome, unmeasured: fix)", "TickLogAnnotations(unmeasured: fix)"),
    ("Observabilité : position refusée non consignée", RUNTIME, "TickLogAnnotations(admission: decision.outcome, unmeasured: fix)", "TickLogAnnotations(admission: decision.outcome)"),
    ("Observabilité : rupture de référence perdue", RUNTIME, "note.referenceReset = unreportedReset", "note.referenceReset = nil"),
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
    ("Sauvegarde corrompue écrasée", STORE, "            mustSetAside = true\n", ""),
    ("Original écrasé quand la copie échoue", STORE, "            try setAside()", "            try? setAside()"),
    ("Copie illisible précédente effacée", STORE, ".first { !FileManager.default.fileExists(atPath: $0.path) }", ".first.map { try? FileManager.default.removeItem(at: $0); return $0 }"),
    ("Version de sauvegarde inconnue devinée", STORE, "guard envelope.version == Envelope.currentVersion else", "guard true else"),
    ("Échec de sauvegarde jamais retenté", STORE, "        lastAttemptAtMillis = now\n        return true", "        lastAttemptAtMillis = now\n        lastSaved = snapshot\n        return true"),
    ("Sauvegarde négative acceptée", STORE, "guard value.isFinite, value >= 0 else", "guard value.isFinite else"),
    ("A-9 cadence de mesure", POLICY, "samplingIntervalMillis: Int64 = 900", "samplingIntervalMillis: Int64 = 0"),
    ("A-9 une position sur deux perdue", POLICY, "samplingIntervalMillis: Int64 = 900", "samplingIntervalMillis: Int64 = 1_001"),
    ("DE §7.2 seuil de péremption", POLICY, "maxLocationAgeMillis: Int64 = 5_000", "maxLocationAgeMillis: Int64 = 6_000"),
    ("LE-11 seuil de trou", POLICY, "discontinuityGapMillis: Int64 = 10_000", "discontinuityGapMillis: Int64 = 12_000"),
    ("DE-15 seuil « GPS OK »", POLICY, "maxAccuracyOkMeters = 15.0", "maxAccuracyOkMeters = 16.0"),
    ("Vitesse affichée trop longtemps", POLICY, "speedTimeoutMillis: Int64 = 3_000", "speedTimeoutMillis: Int64 = 4_000"),
    ("Absence de vitesse non signalée", POLICY, "maxSpeedlessSamples = 1", "maxSpeedlessSamples = 10"),
    ("A-11 seuil bas de l'incertitude", POLICY, "0.5..<1.56", "0.6..<1.56"),
    ("A-11 seuil haut de l'incertitude", POLICY, "0.5..<1.56", "0.5..<1.4"),
    ("A-11 alerte à la première vitesse douteuse", POLICY, "maxAmbiguousSamples = 3", "maxAmbiguousSamples = 0"),
    ("A-10 distance perdue tue", RUNTIME, "            losses.didMeasure(sample, outcome, ageMillis: ageMillis, atMillis: clock.monotonicMillis)\n            reviewLosses()\n", "            losses.didMeasure(sample, outcome, ageMillis: ageMillis, atMillis: clock.monotonicMillis)\n"),
    ("A-10 perte tue à PAUSE ou à l'arrêt", RUNTIME, "            losses.finish(atMillis: clock.monotonicMillis)\n", ""),
    ("A-10 perte gardée d'un parcours à l'autre", RUNTIME, "            losses.clear()\n", ""),
    ("A-10 perte gardée d'une session à l'autre", RUNTIME, "            if previous == .stopped { losses = LossEstimator(policy: policy) }\n", ""),
    ("A-10 perte oubliée à chaque pause", RUNTIME, "        losses.begin(atMillis: now)", "        losses.clear(); losses.begin(atMillis: now)"),
    ("A-10 position reçue avant la reprise ignorée", RUNTIME, "                losses.didReceive(sample, atMillis: now)\n", "                if state.sessionState == .running { losses.didReceive(sample, atMillis: now) }\n"),
    ("A-10 reprise sans signal tue", LOSSES, "= (latest?.sample, nil)", "= (nil, nil)"),
    ("A-10 déplacement en pause pris pour une perte", LOSSES, "            if now - startedAtMillis <= policy.gpsLostAfterMillis { countedUpTo = nil }\n", ""),
    ("A-10 alerte jamais acquittée", RUNTIME, " || incident == .missingDistance { incident = nil }", " { incident = nil }"),
    ("A-10 alerte acquittée qui revient", RUNTIME, "        if incident == .missingDistance { losses.clear() }\n", ""),
    ("A-10 seuil abaissé", POLICY, "lossAlertMeters = 30.0", "lossAlertMeters = 15.0"),
    ("A-10 seuil relevé", POLICY, "lossAlertMeters = 30.0", "lossAlertMeters = 60.0"),
    ("A-10 part de la distance ignorée", POLICY, "ordinaryLossShare = 0.01", "ordinaryLossShare = 0.0"),
    ("A-10 part de la distance trop grande", POLICY, "ordinaryLossShare = 0.01", "ordinaryLossShare = 0.05"),
    ("A-10 bruit pris pour une perte", POLICY, "lossNoiseMeters = 5.0", "lossNoiseMeters = 0.0"),
    ("A-10 virage pris pour du bruit", POLICY, "lossNoiseMeters = 5.0", "lossNoiseMeters = 40.0"),
    ("A-10 vitesses parasites crues", POLICY, "certainMotionMetersPerSecond = 4.0", "certainMotionMetersPerSecond = 1.0"),
    ("A-10 vitesses réelles prises pour parasites", POLICY, "certainMotionMetersPerSecond = 4.0", "certainMotionMetersPerSecond = 12.0"),
    ("A-10 dérive prise pour un déplacement", POLICY, "driftMeters = 100.0", "driftMeters = 25.0"),
    ("A-10 vitesse reçue nulle en roulant", LOSSES, "if distance > policy.driftMeters {", "if false {"),
    ("A-10 position aberrante prise pour un trajet", LOSSES, "if let start = countedUpTo, outcome.verdict != .rejectedImplausibleJump {", "if let start = countedUpTo {"),
    ("A-10 vitesse d'un véhicule arrêté", LOSSES, "latestSpeed.value >= policy.stationarySpeedMetersPerSecond ?", "latestSpeed.value >= 0.0 ?"),
    ("A-10 vitesse absente prise pour nulle", LOSSES, "latestSpeed = (speed, now) }", "latestSpeed = (speed, now) } else { latestSpeed = nil }"),
    ("A-10 route sans perte qui excuse un tunnel", LOSSES, "max(0, lostMeters - policy.ordinaryLossShare * credited)", "lostMeters - policy.ordinaryLossShare * credited"),
    ("A-10 changement d'heure rattrapé au suivant", LOSSES, "elapsedUpToMillis = now - ageMillis\n", "elapsedUpToMillis += elapsed\n"),
    ("A-10 vieille vitesse supposée vraie", LOSSES, "let latestSpeed, now - latestSpeed.atMillis <= policy.speedTimeoutMillis else", "let latestSpeed else"),
    ("A-10 première position tardive tue", LOSSES, "            pendingMeters += Double(elapsed) / 1_000 * speed\n", ""),
    ("A-10 livraison lente prise pour une perte à la reprise", LOSSES, "max(0, now - ageMillis - elapsedUpToMillis)", "max(0, now - elapsedUpToMillis)"),
    ("A-10 livraison lente oubliée à PAUSE", LOSSES, "elapsedUpToMillis = now - ageMillis\n", "elapsedUpToMillis = now\n"),
    ("A-10 route entre la dernière position et PAUSE tue", LOSSES, "            pendingMeters += Double(max(0, now - elapsedUpToMillis)) / 1_000 * last.speed\n", ""),
    ("A-10 première position sans vitesse tue", LOSSES, "            if knownSpeed == nil { unpricedWait = (elapsed, now) }\n", ""),
    ("A-10 vitesse tardive supposée vraie dès le départ", LOSSES, "            if now - wait.atMillis <= policy.speedTimeoutMillis { lostMeters", "            if true { lostMeters"),
    ("A-10 avancée prouvée oubliée", LOSSES, "                provenMeters = pendingMeters\n", ""),
    ("A-10 vitesse d'une avancée jugée prêtée aux suivantes", LOSSES, "            pendingTopSpeed = 0.0 // ce", "            // ce"),
    ("A-10 aucune position, rien d'annoncé", LOSSES, "pendingMeters = .infinity", "pendingMeters = 0.0"),
    ("A-10 heure avancée prise pour un trajet", LOSSES, "elapsed = min(elapsed, date - previous)", "elapsed = date - previous"),
    ("A-10 heure reculée prise pour un court trajet", LOSSES, ", outcome.verdict != .rejectedImplausibleJump {\n                elapsed", " {\n                elapsed"),
    ("A-10 positions livrées d'un bloc prises pour une perte", LOSSES, "                elapsed = min(elapsed, date - previous)\n", ""),
    ("A-10 distance créditée comptée comme perdue", LOSSES, "            (pendingMeters, countedUpTo) = (0.0, sample)\n", "            countedUpTo = sample\n"),
    ("A-10 aller et retour tus", LOSSES, "                keepPending(remaining)\n", ""),
    ("Copie entamée laissée en place", STORE, "try? FileManager.default.removeItem(at: free)", "_ = free"),
    ("A-5 livraison lente ignorée après correction de l'heure", ADMISSION, "? 0 : Self.slowDeliveryMillis", "? 0 : 0"),
    ("A-5 heure exacte mise en doute", ADMISSION, "trustedOffsetMillis: Int64 = 200", "trustedOffsetMillis: Int64 = 0"),
    ("A-5 heure fausse crue exacte", ADMISSION, "trustedOffsetMillis: Int64 = 200", "trustedOffsetMillis: Int64 = 2_000"),
    ("DE-02 partiel négatif après remise à zéro", RUNTIME, "state.partialDistanceMeters = max(0.0, state.partialDistanceMeters - min(beforeReset.partial, credited))", "state.partialDistanceMeters -= min(beforeReset.partial, credited)"),
    ("TC-15 position d'avant le départ", ADMISSION, "let sourceNow, wasMeasuring(at: fix.timestampMillis, sourceNow, monotonicMillis) else", "let sourceNow else"),
    ("Décalage d'horloge jamais appris", ADMISSION, "offsetMillis = flow.fastestOffset", "offsetMillis = 0"),
    ("Décalage appris d'un lot en retard ou d'une position en cache", ADMISSION, "abs(apparentOffset - flow.firstApparentOffset) <= Self.steadinessMillis", "true"),
    ("A-5 position du futur : écart non relevé", ADMISSION, "        offsetMillis = max(offsetMillis, apparentOffset)\n", ""),
    ("A-5 écart jamais abaissé", ADMISSION, "offsetMillis = observation.fastestOffset", "offsetMillis = max(offsetMillis, observation.fastestOffset)"),
    ("A-5 livraison lente prise pour un iPhone en avance", ADMISSION, "slowDeliveryMillis: Int64 = 2_000", "slowDeliveryMillis: Int64 = 0"),
    ("A-5 iPhone en avance pris pour une livraison lente", ADMISSION, "slowDeliveryMillis: Int64 = 2_000", "slowDeliveryMillis: Int64 = 3_000"),
    ("A-5 écart oublié à l'arrêt", RUNTIME, "            monitor.stop()\n            recorder?.finish()", "            monitor.stop()\n            admission = SampleAdmission(policy: policy)\n            recorder?.finish()"),
    ("A-5 référence d'avant le départ prise pour un trou", ADMISSION, "        if let lastMeasuredMillis, !wasMeasuring", "        if reset == nil, let lastMeasuredMillis, !wasMeasuring"),
    ("A-5 référence d'avant le départ gardée", ADMISSION, "            reset = .staleReference\n", ""),
    ("Refus isolé affiché INVALIDE", MONITOR, "!isLost(refused, now), !isRecent(admitted, now) {", "!isLost(refused, now) {"),
    ("Refus effaçant le dernier statut", MONITOR, "        refused = nil\n        hasReportedLoss = false", "        hasReportedLoss = false"),
    ("Remise à zéro au départ : partiel recompté", RUNTIME, "        case .resetPartial: beforeReset.partial = distanceAwaitingConfirmation\n", ""),
    ("Remise à zéro au départ : total recompté", RUNTIME, "        case .resetTotal: beforeReset.total = distanceAwaitingConfirmation\n", ""),
    ("Remise à zéro au départ : dérive retirée", RUNTIME, "        beforeReset = (0.0, 0.0)\n    }\n\n    private func reviewLosses", "    }\n\n    private func reviewLosses"),
    ("Incident effacé par une correction", RUNTIME, "if [.sessionAction, .stop, .newRun].contains(command) || incident == .missingDistance { incident = nil }", "incident = nil"),
    ("Incident jamais effacé", RUNTIME, "if [.sessionAction, .stop, .newRun].contains(command) || incident == .missingDistance { incident = nil }", ""),
    ("Incident perdu au second lancement", RUNTIME, "            incident = snapshot.incident\n", ""),
    ("Sauvegarde illisible tue", RUNTIME, "incident = .unreadableState", ""),
    ("Passage en arrière-plan non sauvegardé", RUNTIME, "public func flush() {\n        persist()", "public func flush() {"),
    ("Relecture non journalisée", RUNTIME, "log(sample, filterState.anchor, false", "guard false else { return }\n        log(sample, filterState.anchor, false"),
    ("Journal interrompu tu", "Diagnostics/FileSessionRecorder.swift", "            self.handle = nil\n            isInterrupted = true", "            self.handle = nil"),
    ("Fin du journal perdue sans le dire", "Diagnostics/FileSessionRecorder.swift", "        isInterrupted = false\n        flush()", "        flush()\n        isInterrupted = false"),
    ("GPX non dérivé à l'arrêt", "Diagnostics/SessionTraceArchive.swift", "if let gpx = GpxWriter.gpx(from: document.entries, trackName: name) {", "if let gpx = GpxWriter.gpx(from: [], trackName: name) {"),
    ("Journal précédent écrasé", "Diagnostics/SessionTraceArchive.swift", "                return FileManager.default.fileExists(atPath: url.path)", "                return false"),
]

BENCH_SUITES = {"ConformanceTests", "CorpusTests"}


def run_tests(directory):
    output = subprocess.run(
        ["swift", "test", "--package-path", str(directory / "Packages/TripMeterCore")],
        capture_output=True, text=True, timeout=600,
    )
    return output.returncode, output.stdout + output.stderr


def run_mutant(directory, mutant):
    rule, name, original, replacement = mutant
    path = directory / CORE / name
    source = path.read_text(encoding="utf-8")
    if source.count(original) != 1:
        return rule, "INVALIDE", f"{source.count(original)} occurrences du texte visé"
    path.write_text(source.replace(original, replacement), encoding="utf-8")
    try:
        code, text = run_tests(directory)
    finally:
        path.write_text(source, encoding="utf-8")
    if "Test run with" not in text and "Test run started" not in text:
        errors = [line for line in text.splitlines() if "error:" in line]
        return rule, "INVALIDE", errors[0] if errors else "compilation impossible"
    failed = set(re.findall(r"Suite (\w+) failed", text))
    if not failed:
        return rule, "SURVIT" if code == 0 else "TUÉ (arrêt brutal)", ""
    by = [label for label, hit in (("contrats", failed - BENCH_SUITES), ("banc", failed & BENCH_SUITES)) if hit]
    return rule, "TUÉ", " et ".join(by)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--jobs", type=int, default=4)
    parser.add_argument("--report", type=Path)
    parser.add_argument("--only", default="", help="seulement les règles dont le nom contient ce texte")
    parser.add_argument("--part", default="1/1", help="une part sur N, pour répartir la campagne sur N machines")
    options = parser.parse_args()
    part, parts = map(int, options.part.split("/"))
    if not 1 <= part <= parts:
        parser.error("--part attend une valeur comme 2/4")
    selected = [m for m in MUTANTS if options.only.lower() in m[0].lower()][part - 1::parts]
    if not selected:
        parser.error("aucun mutant ne correspond")

    with tempfile.TemporaryDirectory(prefix="mutation-") as temporary:
        copies = Queue()
        ignore = shutil.ignore_patterns(".git", ".work", "DerivedData", "App", "reports")
        for index in range(min(options.jobs, len(selected))):
            copy = Path(temporary) / str(index)
            shutil.copytree(ROOT, copy, ignore=ignore)
            shutil.rmtree(copy / "Packages/TripMeterCore/.build", ignore_errors=True)
            copies.put(copy)
        # Des tests déjà rouges « tueraient » n'importe quel mutant.
        code, text = run_tests(copy)
        if code != 0:
            sys.exit("Les tests échouent sans aucune mutation :\n" + text[-2000:])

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
            "# Rapport de mutation" + (f", part {options.part}" if parts > 1 else ""), "",
            f"**{len(results) - len(alive)}/{len(results)} mutants tués.** Généré par `tools/mutation.py`.", "",
            "| Règle violée | Résultat | Détectée par |", "|---|---|---|", *rows, "",
        ]), encoding="utf-8")
    return 1 if alive else 0


if __name__ == "__main__":
    sys.exit(main())
