// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

import ConformanceKit
import Testing
@testable import TripMeterCore

/// Garanties de distance à travers pauses, trous et pertes : test M4 de la
/// spécification Android et invariants LE/DE/TC associés.
struct ContinuityTests {
    @Test("M4, I-12, DE-09, DE-10, TC-14, TC-16 : la distance roulée en pause n'est jamais comptée")
    func pauseIsNeverCredited() {
        let bench = Bench()
        bench.runtime.perform(.sessionAction)
        bench.fix(speed: 0)
        bench.drive(seconds: 60)
        let atPause = bench.total
        #expect(abs(atPause - 900) < 0.01)

        bench.runtime.perform(.sessionAction)
        bench.drive(seconds: 20) // 300 m en pause
        #expect(bench.total == atPause)
        #expect(bench.partial == atPause)

        bench.runtime.perform(.sessionAction)
        bench.drive(seconds: 60) // 900 m, dont le premier point sert de référence
        #expect(abs(bench.total - atPause - 885) < 0.01)
    }

    @Test("M4 : même garantie si aucune position n'arrive pendant la pause")
    func silentPauseIsNeverCredited() {
        let bench = Bench()
        bench.runtime.perform(.sessionAction)
        bench.fix(speed: 0)
        bench.drive(seconds: 30)
        let atPause = bench.total
        bench.runtime.perform(.sessionAction)
        bench.tick(8) // moins que le seuil de trou
        bench.north += 120
        bench.runtime.perform(.sessionAction)
        bench.drive(seconds: 30)
        #expect(abs(bench.total - atPause - 435) < 0.01)
    }

    @Test("TC-15, TC-16 : rien n'est compté entre STOP et START")
    func stopIsNeverCredited() {
        let bench = Bench()
        bench.runtime.perform(.sessionAction)
        bench.fix(speed: 0)
        bench.drive(seconds: 30)
        let atStop = bench.total
        bench.runtime.perform(.stop)
        bench.drive(seconds: 9)
        #expect(bench.total == atStop)
        bench.runtime.perform(.sessionAction)
        bench.drive(seconds: 30)
        #expect(abs(bench.total - atStop - 435) < 0.01)
    }

    @Test("T7a, DE-11, DE-12, DE-13 : un trou de 120 s et 500 m ne crédite rien")
    func longGapIsNeverCredited() {
        let bench = Bench()
        bench.runtime.perform(.sessionAction)
        bench.fix(speed: 0)
        bench.drive(seconds: 30)
        let before = bench.total
        bench.tick(119)
        #expect(bench.runtime.readout.signal == .lost)
        bench.north += 500 - 15
        bench.drive(seconds: 1)
        #expect(bench.total == before)
        #expect(bench.recorder.ticks.last?.entry.verdict == .ignoredNoAnchor)
        #expect(bench.runtime.filterState.machineState == .moving) // pas de gel de 8 s au retour
        bench.drive(seconds: 10)
        #expect(abs(bench.total - before - 150) < 0.01)
    }

    @Test("T7b : un trou de 3 s plausible reste crédité")
    func shortGapIsCredited() {
        let bench = Bench()
        bench.runtime.perform(.sessionAction)
        bench.fix(speed: 0)
        bench.drive(seconds: 30)
        let before = bench.total
        bench.tick(2)
        bench.north += 30
        bench.drive(seconds: 1)
        #expect(abs(bench.total - before - 45) < 0.01)
    }

    @Test("Une position en cache livrée au démarrage n'est ni comptée ni prise pour référence")
    func cachedFixAtStart() {
        let bench = Bench()
        bench.runtime.perform(.sessionAction)
        bench.fix(speed: 0, age: 678_000) // cas réel du log Android « 784 m »
        #expect(bench.runtime.filterState.anchor == nil)
        #expect(bench.recorder.ticks.last?.annotations.refusal == .staleLocation)
        bench.north += 257
        bench.fix(speed: 0)
        bench.stand(seconds: 30)
        #expect(bench.total == 0)
    }

    @Test("T8 : positions périmées, dupliquées ou désordonnées, filtre inchangé bit à bit")
    func uninformativeSamplesLeaveFilterUntouched() {
        for speed in [0.0, 15.0] {
            let bench = Bench()
            bench.runtime.perform(.sessionAction)
            bench.fix(speed: 0)
            if speed > 0 { bench.drive(seconds: 20) } else { bench.stand(seconds: 5) }
            let memory = bench.runtime.filterState
            let total = bench.total
            bench.fix(speed: speed) // relecture exacte
            #expect(bench.recorder.ticks.last?.entry.verdict == .ignoredDuplicate)
            for age: Int64 in [1_100, 3_000, 60_000] {
                bench.north += 1
                bench.fix(speed: speed, age: age)
                #expect(bench.recorder.ticks.last?.annotations.refusal != nil)
            }
            #expect(bench.runtime.filterState == memory)
            #expect(bench.total == total)
        }
    }

    @Test("DE-06 : dix secondes de positions imprécises ne créditent rien et n'ancrent rien")
    func inaccuratePositions() {
        let bench = Bench()
        bench.runtime.perform(.sessionAction)
        bench.fix(speed: 0)
        bench.drive(seconds: 30)
        let before = bench.total
        let anchor = bench.runtime.filterState.anchor
        bench.drive(seconds: 9, accuracy: 65)
        #expect(bench.total == before)
        #expect(bench.runtime.filterState.anchor == anchor)
        #expect(bench.runtime.readout.signal == .invalid(accuracyMeters: 65))
    }

    @Test("Un long passage imprécis rompt la référence : pas de ligne droite créditée au retour")
    func longInaccuratePassage() {
        let bench = Bench()
        bench.runtime.perform(.sessionAction)
        bench.fix(speed: 0)
        bench.drive(seconds: 30)
        let before = bench.total
        bench.drive(seconds: 20, accuracy: 65)
        bench.drive(seconds: 1)
        #expect(bench.total == before)
    }

    @Test("Un changement d'horloge en route ne fige pas le compteur et ne crédite pas de saut")
    func wallClockSetBackWhileDriving() {
        let bench = Bench()
        bench.runtime.perform(.sessionAction)
        bench.fix(speed: 0)
        bench.drive(seconds: 30)
        let before = bench.total
        bench.clock.wallMillis -= 3_600_000
        bench.drive(seconds: 30)
        #expect(abs(bench.total - before - 435) < 0.01)
        bench.clock.wallMillis += 7_200_000
        bench.drive(seconds: 30)
        #expect(abs(bench.total - before - 870) < 0.01)
    }

    @Test("TC-16 : nouveau parcours en roulant repart d'une référence neuve")
    func newRunRestartsReference() {
        let bench = Bench()
        bench.runtime.perform(.sessionAction)
        bench.fix(speed: 0)
        bench.drive(seconds: 30)
        bench.runtime.perform(.newRun)
        #expect(bench.total == 0)
        #expect(bench.runtime.filterState.anchor == nil)
        bench.drive(seconds: 11)
        #expect(abs(bench.total - 150) < 0.01)
    }

    @Test("Le total seul remis à zéro ne perd aucun segment du partiel")
    func resetTotalKeepsReference() {
        let bench = Bench()
        bench.runtime.perform(.sessionAction)
        bench.fix(speed: 0)
        bench.drive(seconds: 30)
        bench.runtime.perform(.resetTotal)
        bench.drive(seconds: 10)
        #expect(abs(bench.total - 150) < 0.01)
        #expect(abs(bench.partial - 600) < 0.01)
    }

    @Test("Correction manuelle en roulant : la mesure continue sans perdre ni ajouter un segment")
    func correctionWhileDriving() {
        let bench = Bench()
        bench.runtime.perform(.sessionAction)
        bench.fix(speed: 0)
        bench.drive(seconds: 30)
        bench.runtime.perform(.adjustPartialMinus100)
        bench.drive(seconds: 10)
        #expect(abs(bench.partial - 500) < 0.01)
        #expect(abs(bench.total - 600) < 0.01)
    }
}

/// Ce que l'écran a le droit d'affirmer (contrats LocationEngine §7, DistanceEngine §6).
struct SignalTests {
    func started() -> Bench {
        let bench = Bench()
        bench.runtime.perform(.sessionAction)
        return bench
    }

    @Test("LE-16 : à l'arrêt, ni acquisition ni statut")
    func stoppedMeansNoAcquisition() {
        let bench = Bench()
        #expect(!bench.runtime.needsAcquisition)
        bench.fix()
        #expect(bench.runtime.readout.signal == .unknown)
        #expect(bench.recorder.ticks.isEmpty)
    }

    @Test("Avant la première position : recherche, jamais « perdu »")
    func searchingUntilFirstFix() {
        let bench = started()
        bench.tick(60)
        #expect(bench.runtime.readout.signal == .searching)
        #expect(bench.runtime.readout.speedMetersPerSecond == nil)
    }

    @Test("DE-15 : statut selon la précision, même sans distance", arguments: [
        (15.0, GpsSignal.ok(accuracyMeters: 15)), (15.1, .degraded(accuracyMeters: 15.1)),
        (30.0, .degraded(accuracyMeters: 30)), (30.1, .invalid(accuracyMeters: 30.1)),
        (1_414, .invalid(accuracyMeters: 1_414)),
    ])
    func statusFollowsAccuracy(accuracy: Double, expected: GpsSignal) {
        let bench = started()
        bench.fix(accuracy: accuracy, speed: 0)
        #expect(bench.runtime.readout.signal == expected)
        #expect(bench.total == 0)
    }

    @Test("LE-04, LE-09 : la perte est constatée par l'horloge, sans attendre d'événement")
    func lossIsDetectedByTimer() {
        let bench = started()
        bench.fix(speed: 0)
        bench.tick(10)
        #expect(bench.runtime.readout.signal == .ok(accuracyMeters: 5))
        bench.tick(1)
        #expect(bench.runtime.readout.signal == .lost)
        #expect(bench.runtime.filterState.anchor == nil)
        bench.fix(speed: 0)
        #expect(bench.runtime.readout.signal == .ok(accuracyMeters: 5))
    }

    @Test("Après un refus, l'ancienne bonne précision ne réapparaît pas")
    func refusalIsNotForgotten() {
        let bench = started()
        bench.fix(speed: 0)
        bench.tick()
        bench.fix(accuracy: 80, speed: 0)
        for _ in 0..<9 {
            bench.tick()
            #expect(bench.runtime.readout.signal == .invalid(accuracyMeters: 80))
        }
        bench.tick(2)
        #expect(bench.runtime.readout.signal == .lost)
    }

    @Test("DE-24, I-04, TD-22 : vitesse nulle sous 0,5 m/s, absente si inconnue ou périmée")
    func speedIsNeverInvented() {
        let bench = started()
        bench.fix(speed: 0.49)
        #expect(bench.runtime.readout.speedMetersPerSecond == 0)
        bench.tick(); bench.fix(speed: 12.5)
        #expect(bench.runtime.readout.speedMetersPerSecond == 12.5)
        bench.tick(3)
        #expect(bench.runtime.readout.speedMetersPerSecond == 12.5)
        bench.tick(1)
        #expect(bench.runtime.readout.speedMetersPerSecond == nil)
        bench.fix(speed: -1)
        #expect(bench.runtime.readout.speedMetersPerSecond == nil)
    }

    @Test("TD-12 : en pause, vitesse 0 ; le statut GPS reste vivant")
    func pausedReadout() {
        let bench = started()
        bench.fix(speed: 0)
        bench.drive(seconds: 10)
        bench.runtime.perform(.sessionAction)
        bench.drive(seconds: 3)
        #expect(bench.runtime.readout.speedMetersPerSecond == 0)
        #expect(bench.runtime.readout.signal == .ok(accuracyMeters: 5))
        #expect(bench.runtime.needsAcquisition)
        bench.tick(11)
        #expect(bench.runtime.readout.signal == .lost)
    }
}
