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
        bench.start()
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
        bench.start()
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
        bench.start()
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
        bench.start()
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
        bench.start()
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
        #expect(bench.lastTick.annotations.admission == .staleLocation)
        bench.north += 257
        bench.fix(speed: 0)
        bench.stand(seconds: 30)
        #expect(bench.total == 0)
    }

    @Test("T8 : positions périmées, dupliquées ou désordonnées, filtre inchangé bit à bit")
    func uninformativeSamplesLeaveFilterUntouched() {
        for speed in [0.0, 15.0] {
            let bench = Bench()
            bench.start()
            if speed > 0 { bench.drive(seconds: 20) } else { bench.stand(seconds: 5) }
            let memory = bench.runtime.filterState
            let total = bench.total
            bench.fix(speed: speed) // relecture exacte
            #expect(bench.recorder.ticks.last?.entry.verdict == .ignoredDuplicate)
            for age: Int64 in [1_100, 3_000, 60_000] {
                bench.north += 1
                bench.fix(speed: speed, age: age)
                #expect(bench.lastTick.annotations.admission == (age > 5_000 ? .staleLocation : .nonMonotonicTimestamp))
            }
            #expect(bench.runtime.filterState == memory)
            #expect(bench.total == total)
        }
    }

    @Test("DE-06 : dix secondes de positions imprécises ne créditent rien et n'ancrent rien")
    func inaccuratePositions() {
        let bench = Bench()
        bench.start()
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
        bench.start()
        bench.drive(seconds: 30)
        let before = bench.total
        bench.drive(seconds: 20, accuracy: 65)
        bench.drive(seconds: 1)
        #expect(bench.total == before)
    }

    @Test("Un changement d'horloge en route ne fige pas le compteur et ne crédite pas de saut")
    func wallClockSetBackWhileDriving() {
        let bench = Bench()
        bench.start()
        bench.drive(seconds: 30)
        let before = bench.total
        bench.clock.wallMillis -= 3_600_000
        bench.drive(seconds: 30)
        #expect(abs(bench.total - before - 435) < 0.01)
        bench.clock.wallMillis += 7_200_000
        bench.drive(seconds: 30)
        #expect(abs(bench.total - before - 870) < 0.01)
        bench.clock.wallMillis -= 30_000
        bench.drive(seconds: 30)
        #expect(abs(bench.total - before - 1_305) < 0.01)
    }

    @Test("TC-16 : nouveau parcours en roulant repart d'une référence neuve")
    func newRunRestartsReference() {
        let bench = Bench()
        bench.start()
        bench.drive(seconds: 30)
        bench.runtime.perform(.newRun)
        #expect(bench.total == 0)
        #expect(bench.runtime.filterState.anchor == nil)
        bench.drive(seconds: 11)
        #expect(abs(bench.total - 150) < 0.01)
    }

    @Test("D-02 : reprise en roulant, la mesure repart aussitôt, sans 8 s de confirmation")
    func resumeWhileMoving() {
        let bench = Bench()
        bench.start()
        bench.drive(seconds: 30)
        bench.runtime.perform(.sessionAction)
        bench.drive(seconds: 5)
        bench.runtime.perform(.sessionAction)
        let before = bench.total
        bench.drive(seconds: 3)
        #expect(abs(bench.total - before - 30) < 0.01)
    }

    @Test("Une nouvelle session repart à l'arrêt : le bruit d'un véhicule garé ne compte pas")
    func newSessionStartsStationary() {
        let bench = Bench()
        var generator = SeededGenerator(7)
        bench.start()
        bench.drive(seconds: 30)
        bench.runtime.perform(.stop)
        let before = bench.total
        bench.runtime.perform(.sessionAction)
        let parked = bench.north
        for _ in 0..<600 {
            bench.tick()
            bench.north = parked + .random(in: -3...3, using: &generator)
            bench.fix(speed: 0.8, east: .random(in: -3...3, using: &generator)) // vitesse parasite
        }
        #expect(bench.total == before)
    }

    @Test("A-4, TC-15 : une position récente mais datée d'avant START ou REPRISE n'est pas une référence")
    func recentCachedFix() {
        let bench = Bench()
        bench.runtime.perform(.sessionAction)
        bench.north = -122.5
        bench.fix(speed: 25, age: 4_900) // 4,9 s avant START, à 25 m/s
        #expect(bench.lastTick.annotations.admission == .staleLocation)
        bench.north = 0
        bench.drive(seconds: 31, speed: 25)
        #expect(abs(bench.total - 750) < 0.01)

        bench.runtime.perform(.stop)
        bench.drive(seconds: 4, speed: 25)
        bench.runtime.perform(.sessionAction)
        bench.north -= 100
        bench.fix(speed: 25, age: 4_000)
        bench.north += 100
        bench.drive(seconds: 31, speed: 25)
        #expect(abs(bench.total - 1_500) < 0.01)
    }

    @Test("A-9 : la distance ne dépend pas du nombre de positions livrées par seconde", arguments: [1, 2, 4, 10])
    func deliveryRate(perSecond: Int) {
        for speed in [2.0, 10.0 / 3.6, 14.0, 30.0] {
            let bench = Bench()
            bench.start()
            for index in 1...(120 * perSecond) {
                bench.clock.advance(byMillis: Int64(1_000 / perSecond))
                if index.isMultiple(of: perSecond) { bench.runtime.heartbeat() }
                bench.north += speed / Double(perSecond)
                bench.fix(speed: speed)
                #expect(bench.signal == .ok(accuracyMeters: 5))
            }
            #expect(abs(bench.total - 120 * speed) <= speed + 0.01, "\(speed) m/s : \(bench.total)")
        }
    }

    @Test("A-5 : heure de l'iPhone réglée à la main, positions datées à l'heure GPS", arguments: [Int64(-60_000), -6_000, 6_000, 60_000])
    func manualClock(offset: Int64) {
        func drive(_ bench: Bench, seconds: Int) {
            for _ in 0..<seconds {
                bench.tick()
                bench.north += 20
                bench.fix(speed: 20, age: offset)
            }
        }
        let bench = Bench()
        bench.runtime.perform(.sessionAction)
        drive(bench, seconds: 63)
        #expect(abs(bench.total - 1_180) < 0.01) // trois secondes pour reconnaître le décalage
        #expect(bench.signal == .ok(accuracyMeters: 5))

        // Réglée en roulant, l'heure des positions ne bouge pas : rien n'est perdu.
        let before = bench.total
        bench.clock.wallMillis += 90_000 - offset
        for _ in 0..<60 {
            bench.tick()
            bench.north += 20
            bench.fix(speed: 20, age: 90_000)
        }
        #expect(abs(bench.total - before - 1_200) < 0.01)
    }

    @Test("D-04 : un lot livré en retard après une suspension n'est pas compté")
    func lateBatch() {
        let bench = Bench()
        bench.start()
        bench.drive(seconds: 30)
        let before = bench.total
        bench.tick(60)
        for second in 1...54 { // la 55e, vieille de 5 s, serait encore fraîche
            bench.north += 15
            bench.fix(age: Int64(60 - second) * 1_000)
        }
        #expect(bench.total == before)
        bench.north += 90
        bench.drive(seconds: 11)
        #expect(abs(bench.total - before - 150) < 0.01)
    }

    @Test("Le total seul remis à zéro ne perd aucun segment du partiel")
    func resetTotalKeepsReference() {
        let bench = Bench()
        bench.start()
        bench.drive(seconds: 30)
        bench.runtime.perform(.resetTotal)
        bench.drive(seconds: 10)
        #expect(abs(bench.total - 150) < 0.01)
        #expect(abs(bench.partial - 600) < 0.01)
    }

    @Test("Correction manuelle en roulant : la mesure continue sans perdre ni ajouter un segment")
    func correctionWhileDriving() {
        let bench = Bench()
        bench.start()
        bench.drive(seconds: 30)
        bench.runtime.perform(.adjustPartialMinus100)
        bench.drive(seconds: 10)
        #expect(abs(bench.partial - 500) < 0.01)
        #expect(abs(bench.total - 600) < 0.01)
    }
}

struct MissingDistanceTests {
    static let endings = [TripCommand.sessionAction, .stop]

    func driving(speed: Double = 15) -> Bench {
        let bench = Bench()
        bench.start()
        bench.drive(seconds: 20, speed: speed)
        return bench
    }

    func incident(_ bench: Bench) -> TripIncident? { bench.runtime.readout.incident }

    @Test("A-10 : une distance roulée sans signal reste annoncée jusqu'à la prochaine commande", arguments: TripControllerTests.everyCommand)
    func tunnel(command: TripCommand) {
        let bench = driving()
        bench.tick(20)
        bench.north += 300
        bench.fix()
        #expect(incident(bench) == .missingDistance)
        #expect(abs(bench.total - 300) < 0.01)
        bench.drive(seconds: 60)
        #expect(incident(bench) == .missingDistance)
        #expect(Bench(restoring: bench.store.saved.last).runtime.readout.incident != nil)
        bench.runtime.perform(command)
        #expect(incident(bench) == nil)
        for _ in 0..<60 { bench.tick(); if bench.runtime.needsAcquisition { bench.fix(speed: 0) } }
        #expect(incident(bench) == nil) // une alerte acquittée ne revient pas d'elle-même
    }

    @Test("A-10 : boucle sans signal, sortie là où le véhicule était entré")
    func loopInTunnel() {
        let bench = driving()
        bench.tick(40)
        bench.fix()
        #expect(incident(bench) == .missingDistance)
    }

    @Test("A-10 : véhicule déplacé sans signal, arrêté avant comme après")
    func movedBetweenStops() {
        let bench = driving()
        bench.stand(seconds: 20)
        bench.tick(60)
        bench.north += 600
        bench.fix(speed: 0)
        #expect(incident(bench) == .missingDistance)
    }

    @Test("Trou comblé ou signal perdu à l'arrêt : aucune distance ne manque, aucune alerte")
    func nothingIsMissing() {
        let bench = driving()
        bench.stand(seconds: 10)
        bench.tick(120)
        bench.north += 9 // moins que l'incertitude des deux positions
        bench.stand(seconds: 5)
        #expect(incident(bench) == nil)
        bench.drive(seconds: 20)
        bench.tick(8)
        bench.north += 120
        bench.fix()
        #expect(incident(bench) == nil)
        #expect(abs(bench.total - 300 - 300 - 120) < 0.01)
    }

    @Test("Positions retenues 4 s puis livrées d'un bloc : tout est compté, aucune alerte")
    func shortBatch() {
        let bench = driving()
        let before = bench.total
        bench.tick(4)
        for age in [Int64(3_100), 2_100, 1_100, 100] {
            bench.north += 15
            bench.fix(age: age)
        }
        #expect(abs(bench.total - before - 60) < 0.01)
        #expect(incident(bench) == nil)
    }

    @Test("Un trou pendant une pause ne concerne pas la mesure")
    func gapWhilePaused() {
        let bench = driving()
        bench.runtime.perform(.sessionAction)
        bench.tick(60)
        bench.north += 900
        bench.fix()
        bench.runtime.perform(.sessionAction)
        bench.drive(seconds: 20)
        #expect(incident(bench) == nil)
    }

    @Test("A-10 : départ interrompu avant d'être confirmé, annoncé dès la commande", arguments: endings)
    func interruptedDeparture(command: TripCommand) {
        let bench = driving()
        bench.stand(seconds: 20)
        bench.drive(seconds: 6)
        #expect(incident(bench) == nil)
        bench.runtime.perform(command)
        #expect(incident(bench) == .missingDistance)
        #expect(bench.store.saved.last?.incident == .missingDistance)
        bench.runtime.perform(.sessionAction)
        #expect(incident(bench) == nil)
    }

    @Test("A-10 : départ interrompu par une perte du signal")
    func departureInTunnel() {
        let bench = driving()
        bench.stand(seconds: 20)
        bench.drive(seconds: 3)
        bench.tick(11)
        bench.drive(seconds: 1)
        #expect(incident(bench) == .missingDistance)
    }

    @Test("A-10 : PAUSE ou arrêt sans signal, en roulant", arguments: [3, 9, 90], endings)
    func commandInTunnel(silence: Int, command: TripCommand) {
        let bench = driving()
        bench.tick(); bench.north += 15; bench.fix(speed: -1) // vitesse absente à l'entrée
        bench.tick(silence)
        bench.runtime.perform(command)
        #expect(incident(bench) == .missingDistance)
    }

    @Test("PAUSE ou arrêt sans rien de perdu : aucune alerte", arguments: endings)
    func nothingLostAtCommand(command: TripCommand) {
        let rolling = driving(speed: 25)
        rolling.tick() // 27 m perdus, sous le seuil
        let creeping = driving()
        creeping.stand(seconds: 20)
        creeping.drive(seconds: 2, speed: 10)
        var benches = [rolling, creeping]
        for lastSpeed in [0, 0.1, 0.3, 0.49] { // garage souterrain
            let parked = driving()
            parked.stand(seconds: 20)
            parked.tick(); parked.fix(speed: lastSpeed)
            parked.tick(1_800)
            benches.append(parked)
        }
        for bench in benches {
            bench.runtime.perform(command)
            #expect(incident(bench) == nil)
        }
    }

    @Test("A-10 : première position tardive après START ou REPRISE", arguments: [true, false], [5, 20, 60])
    func lateFirstFix(isResume: Bool, wait: Int) {
        for speed in [0.0, 15] {
            let bench = isResume ? driving() : Bench()
            if isResume { bench.runtime.perform(.sessionAction) }
            bench.tick(30)
            bench.runtime.perform(.sessionAction)
            bench.tick(wait)
            bench.north += speed * Double(wait)
            bench.fix(speed: speed)
            #expect(incident(bench) == (speed > 0 ? .missingDistance : nil))
        }
    }

    /// La perte va de la commande à la date de la position, pas à son arrivée.
    @Test("A-10 : la livraison lente d'une position n'est pas une perte", arguments: [TripCommand.sessionAction, .newRun], [false, true])
    func slowDelivery(command: TripCommand, isLost: Bool) {
        let bench = driving(speed: 33)
        if command == .sessionAction { bench.runtime.perform(command); bench.tick(2); bench.north += 66 }
        bench.fix(speed: 33)
        bench.clock.advance(byMillis: isLost ? 100 : 900)
        bench.runtime.perform(command)
        // Position datée de 0,1 s après la commande, ou de 1 s : 3 m ou 33 m non comptés.
        bench.clock.advance(byMillis: isLost ? 2_000 : 1_100)
        bench.north += isLost ? 36 : 33
        bench.fix(speed: 33, age: 1_000)
        #expect(incident(bench) == (isLost ? .missingDistance : nil))
    }

    @Test("A-10 : START en roulant, première position moins de 2 s après", arguments: [(15.0, false), (25, true), (33, true)])
    func startWhileRolling(speed: Double, isLost: Bool) {
        let bench = Bench()
        bench.runtime.perform(.sessionAction)
        bench.clock.advance(byMillis: 1_900)
        bench.north += 1.9 * speed
        bench.fix(speed: speed, age: 0)
        #expect(incident(bench) == (isLost ? .missingDistance : nil))
    }

    @Test("A-10 : première position sans vitesse, la suivante dit ce que l'attente a coûté", arguments: [(1, true), (3, true), (5, false)])
    func firstFixWithoutSpeed(speedless: Int, isAnnounced: Bool) {
        let bench = Bench()
        bench.runtime.perform(.sessionAction)
        bench.tick(25)
        bench.north += 15 * 25
        bench.drive(seconds: speedless, speed: -1)
        #expect(incident(bench) == nil)
        bench.drive(seconds: 20)
        #expect(incident(bench) == (isAnnounced ? .missingDistance : nil))
    }

    @Test("A-10 : les fins de phase en roulant s'additionnent")
    func rollingPausesAddUp() {
        let bench = driving()
        for cycle in 1...2 { // 13,5 m perdus à chaque PAUSE et à chaque REPRISE
            bench.clock.advance(byMillis: 800)
            bench.runtime.perform(.sessionAction)
            #expect(incident(bench) == (cycle == 2 ? .missingDistance : nil), "pause \(cycle)")
            bench.clock.advance(byMillis: 200)
            bench.fix()
            bench.runtime.perform(.sessionAction)
            bench.drive(seconds: 5)
        }
    }

    @Test("A-10 : après une avancée jugée, des vitesses parasites plus faibles ne sont pas crues")
    func parkedAfterShortHop() {
        let bench = driving()
        bench.stand(seconds: 20)
        for speed in [2.0, 4.5, 3, 1] { bench.drive(seconds: 1, speed: speed) }
        let parked = bench.north
        for second in 1...600 { // véhicule arrêté, position qui saute de 7 m
            bench.tick()
            bench.north = parked - (second % 10 < 5 ? 0 : 7)
            bench.fix(speed: 1.5)
        }
        #expect(incident(bench) == nil)
    }

    @Test("A-10 : REPRISE en roulant, signal perdu, première position à un feu ou sans vitesse", arguments: [0.0, -1], [9, 60])
    func resumeIntoTunnel(speed: Double, wait: Int) {
        let bench = driving()
        bench.runtime.perform(.sessionAction)
        bench.drive(seconds: 5)
        bench.runtime.perform(.sessionAction)
        bench.tick(wait)
        #expect(incident(bench) == nil)
        bench.north += 15 * Double(wait)
        bench.fix(speed: speed)
        #expect(incident(bench) == .missingDistance)
    }

    @Test("A-10 : REPRISE en roulant puis PAUSE sans avoir reçu de position")
    func resumeThenPause() {
        let bench = driving()
        bench.runtime.perform(.sessionAction)
        bench.drive(seconds: 5)
        bench.runtime.perform(.sessionAction)
        bench.tick(9)
        bench.runtime.perform(.sessionAction)
        #expect(incident(bench) == .missingDistance)
    }

    @Test("A-10 : signal perdu pendant la pause, déplacement ambigu annoncé après une longue attente", arguments: [(5, false), (20, true)])
    func signalLostWhilePaused(wait: Int, isReported: Bool) {
        let bench = driving()
        bench.runtime.perform(.sessionAction)
        bench.tick(30)
        bench.north += 400
        bench.runtime.perform(.sessionAction)
        bench.tick(wait)
        bench.fix(speed: 0)
        #expect(incident(bench) == (isReported ? .missingDistance : nil))
    }

    @Test("A-10 : les pertes s'additionnent d'une phase à l'autre de la session")
    func lossesAddUpAcrossPauses() {
        let bench = driving()
        bench.stand(seconds: 20)
        for phase in 1...2 {
            bench.drive(seconds: 1, speed: 20)
            bench.runtime.perform(.sessionAction)
            #expect(incident(bench) == (phase == 2 ? .missingDistance : nil)) // 20 m, puis 40 m
            bench.runtime.perform(.sessionAction)
            bench.stand(seconds: 5)
        }
    }

    @Test("A-10 : heure reculée de 2 s en roulant, positions datées par l'iPhone")
    func clockSetBackWhileDriving() {
        let bench = driving()
        bench.drive(seconds: 60, speed: 25)
        let (total, north) = (bench.total, bench.north)
        bench.clock.wallMillis -= 2_000
        bench.drive(seconds: 5, speed: 25)
        #expect(bench.north - north - (bench.total - total) > 60)
        #expect(incident(bench) == .missingDistance)
    }

    @Test("A-10 : une longue route sans perte n'excuse pas un tunnel")
    func longRoadThenTunnel() {
        let bench = driving()
        bench.drive(seconds: 4_000, speed: 25) // 100 km
        #expect(incident(bench) == nil)
        bench.tick(20)
        bench.north += 500
        bench.fix(speed: 25)
        #expect(incident(bench) == .missingDistance)
    }

    @Test("Téléphone posé sans vitesse reçue : l'ancienne vitesse ne vaut que 3 s")
    func missingSpeedWhileParked() {
        let bench = driving()
        bench.drive(seconds: 1, speed: 3)
        for second in 0..<120 {
            bench.tick()
            bench.north += second.isMultiple(of: 2) ? 1 : -1
            bench.fix(speed: -1)
        }
        #expect(incident(bench) == nil)
    }

    @Test("A-10 : aucune position entre START et PAUSE", arguments: [(5, false), (60, true)])
    func neverMeasured(seconds: Int, isReported: Bool) {
        let bench = Bench()
        bench.runtime.perform(.sessionAction)
        bench.tick(seconds)
        bench.runtime.perform(.sessionAction)
        #expect(incident(bench) == (isReported ? .missingDistance : nil))
    }

    @Test("A-10 : dans un bouchon, des avancées trop courtes pour être confirmées s'additionnent")
    func shortHops() {
        let bench = driving()
        bench.stand(seconds: 20)
        let total = bench.total
        for _ in 0..<2 {
            for speed in [2.0, 4, 6, 5, 3] { bench.drive(seconds: 1, speed: speed) } // 20 m
            bench.stand(seconds: 20)
        }
        #expect(bench.total == total)
        #expect(incident(bench) == .missingDistance)
    }

    @Test("A-10 : demi-tour au départ, compté en ligne droite")
    func turnBackAtDeparture() {
        let bench = driving()
        bench.stand(seconds: 20)
        bench.drive(seconds: 4, speed: 10)
        for _ in 0..<6 {
            bench.tick()
            bench.north -= 10
            bench.fix(speed: 10)
        }
        #expect(incident(bench) == .missingDistance)
    }

    @Test("A-10 : vitesse reçue nulle en roulant, dès le départ ou en route", arguments: [0, 20], [8.0, 14])
    func wrongZeroSpeed(secondsBefore: Int, speed: Double) {
        let bench = Bench()
        bench.start()
        if secondsBefore > 0 { bench.drive(seconds: secondsBefore) }
        let total = bench.total
        for _ in 0..<30 { bench.tick(); bench.north += speed; bench.fix(speed: 0) }
        #expect(bench.total == total)
        #expect(incident(bench) == .missingDistance)
    }

    @Test("A-10 : une vitesse absente sur dix fait perdre des segments, l'écran le dit")
    func occasionalMissingSpeed() {
        let bench = driving()
        for second in 0..<100 {
            bench.tick()
            bench.north += 14
            bench.fix(accuracy: 15, speed: second % 10 == 0 ? -1 : 14)
        }
        #expect(bench.total < 300 + 0.95 * 1_400)
        #expect(incident(bench) == .missingDistance)
    }

    @Test("Une position aberrante emporte deux segments en mouvement, rien à l'arrêt", arguments: [(25.0, true), (8, false), (0, false)])
    func outlier(speed: Double, isReported: Bool) {
        let bench = driving(speed: 25)
        if speed == 0 { bench.stand(seconds: 20) } else { bench.drive(seconds: 5, speed: speed) }
        bench.tick()
        bench.fix(speed: speed, east: 3_000)
        bench.drive(seconds: 5, speed: speed)
        #expect(incident(bench) == (isReported ? .missingDistance : nil))
    }

    @Test("Téléphone posé, positions bruitées et vitesses parasites : aucune alerte", arguments: [
        "corpus_real_canape_20260611", "corpus_real_canape_20260611_2351", "t01_jitter_sigma8",
        "t02_vitesses_parasites_derive8", "t02_vitesses_parasites_sigma3", "t02_vitesses_parasites_sigma8",
    ])
    func falseSpeedsWhileParked(name: String) throws {
        let url = conformanceRoot.appendingPathComponent("scenarios/\(name).tsv")
        #expect(ApplicationReplay.run(try Scenario(contentsOf: url)).readouts.allSatisfy { $0.incident != .missingDistance })
    }

    /// La position dérive lentement, la vitesse reçue reste celle d'un véhicule arrêté.
    @Test("Une heure à l'arrêt en réception médiocre : aucune alerte, aucune distance", arguments: 1...10)
    func driftWhileParked(seed: UInt64) {
        var random = SeededGenerator(seed)
        let bench = Bench()
        bench.start()
        var (north, east) = (0.0, 0.0)
        for _ in 0..<3_600 {
            // 10 m d'écart type par axe, corrélé sur 2 min.
            north = north * 0.992 + 1.27 * random.gaussian()
            east = east * 0.992 + 1.27 * random.gaussian()
            bench.north = north
            bench.tick()
            bench.fix(accuracy: 15, speed: .random(in: 0...0.4, using: &random), east: east)
        }
        #expect(bench.total == 0)
        #expect(incident(bench) == nil)
        bench.runtime.perform(.sessionAction)
        #expect(incident(bench) == nil)
    }

    @Test("A-4 : NOUVEAU PARCOURS en roulant ne compte rien de ce qui précède la commande", arguments: [Int64(0), 500, 1_000, 1_900])
    func newRunWithSlowDelivery(latency: Int64) {
        let bench = driving()
        bench.runtime.perform(.newRun)
        for _ in 0..<20 { // positions datées `latency` plus tôt que leur livraison
            bench.tick()
            bench.north += 15
            let position = point(north: bench.north - Double(latency) / 1_000 * 15)
            bench.runtime.receive(RawLocationFix(
                latitude: position.latitude, longitude: position.longitude, timestampMillis: bench.clock.wallMillis - latency,
                horizontalAccuracy: 5, speed: 15, speedAccuracy: 0.5
            ))
        }
        #expect(bench.total <= 20 * 15 - Double(latency) / 1_000 * 15 + 0.01)
        #expect(bench.total >= 17 * 15 - 0.01)
    }

    @Test("Un nouveau parcours ou une nouvelle session ne commence jamais incomplet", arguments: [TripCommand.newRun, .stop])
    func freshStart(command: TripCommand) {
        let bench = driving()
        bench.clock.advance(byMillis: 1_700)
        bench.runtime.perform(.sessionAction) // 27 m perdus par la pause : pas assez pour l'alerte
        #expect(incident(bench) == nil)
        bench.runtime.perform(.sessionAction)
        bench.runtime.perform(command)
        if command == .stop { bench.runtime.perform(.sessionAction) }
        bench.clock.advance(byMillis: 1_700)
        bench.fix() // 24 m de plus
        #expect(incident(bench) == nil)
    }

    @Test("DE-02, V-6 : remis à zéro juste après une avancée, un compteur n'est jamais négatif, et la sauvegarde se relit", arguments: 1...20)
    func countersStayPositive(seed: UInt64) throws {
        var random = SeededGenerator(seed)
        let store = JSONFileStore<TripStateSnapshot>(url: try temporaryDirectory().appendingPathComponent("state.json"))
        let bench = Bench()
        bench.start()
        for _ in 0..<30 {
            bench.stand(seconds: 12)
            for _ in 0..<4 { bench.drive(seconds: 1, speed: .random(in: 9...11, using: &random)) }
            bench.runtime.perform(Bool.random(using: &random) ? .resetPartial : .resetTotal)
            for _ in 0..<8 { bench.tick(); bench.fix(speed: 0.8) } // vitesse fausse : le départ se confirme sur place
            #expect(bench.partial >= 0 && bench.total >= 0)
            bench.runtime.flush()
            let saved = bench.store.saved.last!
            try store.save(saved)
            #expect(try store.load() == saved)
        }
    }
}

/// Remise à zéro pendant les 8 s où le filtre hésite entre dérive et départ. La distance
/// déjà parcourue sera créditée d'un bloc : elle ne doit pas revenir dans le compteur que
/// l'utilisateur vient de remettre à zéro (TripState §5.3).
struct ResetDuringDepartureTests {
    /// Arrêt au carrefour puis redémarrage, `seconds` secondes à 10 m/s.
    func departing(seconds: Int) -> Bench {
        let bench = Bench()
        bench.start()
        bench.drive(seconds: 30)
        bench.stand(seconds: 20)
        #expect(abs(bench.total - 450) < 0.01)
        bench.drive(seconds: seconds, speed: 10)
        return bench
    }

    @Test("Partiel remis à zéro : il compte depuis la remise à zéro, le total compte tout", arguments: 1...12)
    func partialReset(seconds: Int) {
        let bench = departing(seconds: seconds)
        bench.runtime.perform(.resetPartial)
        #expect(bench.partial == 0)
        bench.drive(seconds: 20, speed: 10)
        // Sous 15 m, le filtre ne distingue pas encore un départ d'une dérive.
        #expect(abs(bench.partial - 200) <= (seconds == 1 ? 10.01 : 0.01), "\(bench.partial)")
        #expect(abs(bench.total - 450 - Double(seconds + 20) * 10) < 0.01)
    }

    @Test("Total remis à zéro : même règle, le partiel compte tout")
    func totalReset() {
        let bench = departing(seconds: 5)
        bench.runtime.perform(.resetTotal)
        bench.drive(seconds: 20, speed: 10)
        #expect(abs(bench.total - 200) < 0.01)
        #expect(abs(bench.partial - 700) < 0.01)
        let sum = bench.recorder.ticks.suffix(20).reduce(0) { $0 + $1.entry.deltaTotalMeters }
        #expect(abs(sum - bench.total) < 1e-9) // le journal dit ce que l'écran montre
    }

    @Test("La correction faite après la remise à zéro est conservée")
    func resetThenCorrection() {
        let bench = departing(seconds: 5)
        bench.runtime.perform(.resetPartial)
        bench.runtime.perform(.adjustPartialPlus100)
        bench.runtime.perform(.adjustPartialMinus10)
        bench.drive(seconds: 20, speed: 10)
        #expect(abs(bench.partial - 290) < 0.01)
    }

    @Test("Fausse alerte puis vrai départ : rien n'est retiré à tort")
    func abandonedDeparture() {
        let bench = departing(seconds: 3)
        bench.runtime.perform(.resetPartial)
        bench.north -= 30 // retour au point d'arrêt
        bench.stand(seconds: 3)
        bench.drive(seconds: 20, speed: 10)
        #expect(abs(bench.partial - 200) < 0.01)
    }

    @Test("La remise à zéro est oubliée après une pause")
    func resetThenPause() {
        let bench = departing(seconds: 5)
        bench.runtime.perform(.resetPartial)
        bench.runtime.perform(.sessionAction)
        bench.drive(seconds: 5, speed: 10)
        bench.runtime.perform(.sessionAction)
        bench.drive(seconds: 21, speed: 10)
        #expect(abs(bench.partial - 200) < 0.01)
    }
}

/// Ce que l'écran a le droit d'affirmer (contrats LocationEngine §7, DistanceEngine §6).
struct SignalTests {
    func started() -> Bench {
        let bench = Bench()
        bench.runtime.perform(.sessionAction)
        bench.tick()
        return bench
    }

    @Test("LE-16 : à l'arrêt, ni acquisition ni statut")
    func stoppedMeansNoAcquisition() {
        let bench = Bench()
        #expect(!bench.runtime.needsAcquisition)
        bench.fix()
        #expect(bench.runtime.readout.signal == .unknown)
        #expect(bench.recorder.ticks.isEmpty)
        bench.start()
        bench.drive(seconds: 5)
        bench.runtime.perform(.stop)
        #expect(!bench.runtime.needsAcquisition)
        #expect(bench.signal == .unknown)
        #expect(bench.runtime.readout.speedMetersPerSecond == 0)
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

    @Test("Après un refus, l'ancienne bonne précision ne tient pas plus de 3 s", arguments: [80.0, -1])
    func refusalIsNotForgotten(accuracy: Double) {
        let bench = started()
        bench.tick()
        bench.fix(speed: 0)
        bench.tick()
        bench.fix(accuracy: accuracy, speed: 0)
        #expect(bench.lastTick.entry.gpsStatus == .fixed)
        bench.tick(2)
        #expect(bench.signal == .ok(accuracyMeters: 5))
        for _ in 0..<7 {
            bench.tick()
            #expect(bench.signal == .invalid(accuracyMeters: accuracy < 0 ? nil : accuracy))
        }
        bench.fix(accuracy: accuracy, speed: 0)
        #expect(bench.lastTick.entry.gpsStatus == .searching)
        bench.tick()
        bench.tick(10)
        #expect(bench.signal == .lost)
    }

    @Test("Une bonne position efface le refus précédent, même si le GPS se tait ensuite")
    func admissionClearsRefusal() {
        let bench = started()
        bench.tick()
        bench.fix(accuracy: 80, speed: 0)
        #expect(bench.signal == .invalid(accuracyMeters: 80))
        bench.tick()
        bench.fix(speed: 0)
        for _ in 0..<10 {
            #expect(bench.signal == .ok(accuracyMeters: 5))
            bench.tick()
        }
    }

    @Test("Des positions imprécises entre de bonnes ne déclenchent pas d'alerte : la distance est mesurée")
    func interleavedInaccurateFixes() {
        let bench = started()
        bench.tick()
        bench.fix(speed: 0)
        for _ in 0..<60 {
            bench.drive(seconds: 1)
            bench.clock.advance(byMillis: 300)
            bench.fix(accuracy: 65)
            #expect(bench.signal == .ok(accuracyMeters: 5))
        }
        #expect(abs(bench.total - 900) < 0.01)
    }

    @Test("Deux positions sans vitesse sur les dix dernières : signal dégradé, distance incertaine")
    func speedlessSignal() {
        let bench = started()
        func receive(speed: Double) { bench.tick(); bench.fix(speed: speed) }
        receive(speed: -1)
        #expect(bench.signal == .ok(accuracyMeters: 5) && !bench.runtime.readout.isDistanceUncertain)
        for _ in 0..<7 { receive(speed: 15) }
        receive(speed: -1)
        #expect(bench.signal == .degraded(accuracyMeters: 5) && bench.runtime.readout.isDistanceUncertain)
        receive(speed: 15)
        #expect(bench.signal == .degraded(accuracyMeters: 5))
        receive(speed: 15) // la première est sortie de la fenêtre
        #expect(bench.signal == .ok(accuracyMeters: 5) && !bench.runtime.readout.isDistanceUncertain)
        for _ in 0..<2 { receive(speed: -1) }
        #expect(bench.signal == .degraded(accuracyMeters: 5))
        bench.runtime.perform(.sessionAction)
        #expect(!bench.runtime.readout.isDistanceUncertain) // rien n'est mesuré en pause
    }

    @Test("A-11 : quatre vitesses entre l'arrêt et 1,56 m/s sur dix, distance incertaine", arguments: [
        (0.49, false), (0.5, true), (1.55, true), (1.56, false),
    ])
    func crawlingIsUncertain(speed: Double, isUncertain: Bool) {
        let bench = started()
        for _ in 0..<3 { bench.tick(); bench.fix(speed: speed) }
        #expect(!bench.runtime.readout.isDistanceUncertain)
        bench.tick()
        bench.fix(speed: speed)
        #expect(bench.runtime.readout.isDistanceUncertain == isUncertain)
        #expect(bench.signal == .ok(accuracyMeters: 5))
    }

    @Test("A-11 : l'alerte accompagne les vrais trajets sous-comptés, pas les trajets en voiture", arguments: [
        ("route_voiture_20260612_odom_6_80km", 0.0...0.1), // deux minutes au pas, entre 0,6 et 1,5 m/s
        ("urbain_voiture_20260612_140454", 0.0...0.05),
        ("urbain_voiture_20260612_142640", 0.0...0.05), ("urbain_voiture_20260612_odom_8_20km_p4_2", 0.0...0.05),
        ("urbain_voiture_20260615_ref_7_8km", 0.0...0.05), ("urbain_voiture_20260616_ref_7_8km_seg1", 0.0...0.05),
        ("urbain_voiture_20260616_ref_7_8km_seg2", 0.0...0.05), ("marche_lente_20260613_ref_533m_p4_2", 0.8...1),
        ("marche_lente_20260615_ref_784m", 0.8...1),
    ])
    func realRecordings(name: String, expectedShare: ClosedRange<Double>) throws {
        let url = conformanceRoot.appendingPathComponent("scenarios/corpus_real_\(name).tsv")
        let readouts = ApplicationReplay.run(try Scenario(contentsOf: url)).readouts.filter { $0.sessionState == .running }
        let share = Double(readouts.count { $0.isDistanceUncertain }) / Double(readouts.count)
        #expect(expectedShare.contains(share), "\(share)")
        // Les deux marches ont perdu 31 % et 44 % de leur distance, les trajets presque rien.
        #expect((readouts.last?.incident == .missingDistance) == name.hasPrefix("marche"))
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
