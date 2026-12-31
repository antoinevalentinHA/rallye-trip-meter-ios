// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

import Testing
@testable import TripMeterCore

/// Contrats LocationEngine et DistanceEngine §5 à §8, adaptés à Core Location par
/// `docs/contrats/acquisition_ios.md`.
struct SampleAdmissionTests {
    func fix(
        _ position: GeoPoint = point(), age: Int64 = 0, accuracy: Double = 5,
        speed: Double = 10, speedAccuracy: Double = 1
    ) -> RawLocationFix {
        RawLocationFix(
            latitude: position.latitude, longitude: position.longitude,
            timestampMillis: (position.timestampMillis ?? 0) - age,
            horizontalAccuracy: accuracy, speed: speed, speedAccuracy: speedAccuracy
        )
    }

    /// Décision pour une position isolée, reçue bien après le début de la mesure.
    func outcome(_ fix: RawLocationFix, wall: Int64 = epoch) -> AdmissionOutcome {
        var admission = SampleAdmission()
        return admission.evaluate(fix, wallMillis: wall, monotonicMillis: 0).outcome
    }

    @Test("DE-18 : coordonnées invalides refusées", arguments: [
        (Double.nan, 0.0), (0, .nan), (90.0001, 0), (-90.0001, 0), (0, 180.0001), (0, -180.0001), (.infinity, 0),
    ])
    func invalidCoordinates(latitude: Double, longitude: Double) {
        let position = GeoPoint(latitude: latitude, longitude: longitude, timestampMillis: epoch)
        #expect(outcome(fix(position)) == .invalidCoordinates)
    }

    @Test("Précision négative ou non finie : position invalide", arguments: [-1, .nan, .infinity])
    func invalidAccuracy(accuracy: Double) {
        #expect(outcome(fix(accuracy: accuracy)) == .invalidCoordinates)
    }

    @Test("LE-05, LE-06 : une vitesse invalide devient absente, jamais nulle", arguments: [
        (-1.0, 1.0), (10.0, -1.0), (.nan, 1.0),
    ])
    func invalidSpeedIsAbsent(speed: Double, speedAccuracy: Double) {
        #expect(fix(speed: speed, speedAccuracy: speedAccuracy).sample?.speedMetersPerSecond == nil)
        #expect(fix(speed: speed, speedAccuracy: speedAccuracy).sample != nil)
        #expect(fix(speed: 0, speedAccuracy: 0).sample?.speedMetersPerSecond == 0)
    }

    @Test("DE §7.2, DE-25 : une position de plus de 5 s est refusée, avant même sa précision", arguments: [
        (Int64(5_000), true), (5_001, false), (-5_000, true), (-5_001, false), (678_000, false),
    ])
    func staleness(age: Int64, isAdmitted: Bool) {
        #expect(outcome(fix(age: age)) == (isAdmitted ? .measured : .staleLocation))
        #expect(outcome(fix(age: age, accuracy: 200)) == (isAdmitted ? .accuracyTooPoor : .staleLocation))
    }

    @Test("Une date absurde est refusée sans arrêter l'application", arguments: [Int64.min, -1, 0, .max])
    func absurdTimestamps(timestamp: Int64) {
        #expect(outcome(fix(point(at: timestamp))) == .staleLocation)
    }

    @Test("DE-06 : au-delà de 30 m d'incertitude, refus", arguments: [(30.0, true), (30.01, false), (1500, false)])
    func accuracyLimit(accuracy: Double, isAdmitted: Bool) {
        #expect(outcome(fix(accuracy: accuracy)) == (isAdmitted ? .measured : .accuracyTooPoor))
    }

    @Test("DE-17 : horodatage non croissant refusé ; relecture exacte ignorée")
    func monotonicity() {
        var admission = SampleAdmission()
        let first = fix()
        func next(_ fix: RawLocationFix) -> AdmissionOutcome {
            admission.evaluate(fix, wallMillis: epoch + 500, monotonicMillis: 500).outcome
        }
        #expect(next(first) == .measured)
        #expect(next(first) == .duplicate)
        #expect(next(fix(point(north: 4))) == .nonMonotonicTimestamp)
        #expect(next(fix(age: 1)) == .nonMonotonicTimestamp)
    }

    @Test("A-3 : une position refusée ne devient jamais la référence temporelle")
    func refusedFixLeavesNoTrace() {
        var admission = SampleAdmission()
        _ = admission.evaluate(fix(), wallMillis: epoch, monotonicMillis: 0)
        _ = admission.evaluate(fix(point(at: epoch + 3_000), accuracy: 200), wallMillis: epoch + 3_000, monotonicMillis: 3_000)
        let next = admission.evaluate(fix(point(at: epoch + 2_000)), wallMillis: epoch + 3_000, monotonicMillis: 3_000)
        #expect(next.outcome == .measured && next.reset == nil)
    }

    @Test("LE-11 : plus de 10 s entre deux positions exploitables rompt la référence", arguments: [
        (Int64(10_000), nil as ReferenceResetReason?), (10_001, .timeGap),
    ])
    func timeGap(gap: Int64, reset: ReferenceResetReason?) {
        var admission = SampleAdmission()
        _ = admission.evaluate(fix(), wallMillis: epoch, monotonicMillis: 0)
        let next = admission.evaluate(fix(point(at: epoch + gap)), wallMillis: epoch + gap, monotonicMillis: gap)
        #expect(next.outcome == .measured && next.reset == reset)
    }

    @Test("LE-15, A-5 : un recul de l'heure de l'iPhone ne fige pas le compteur", arguments: [Int64(3_000), 30_000, 3_600_000])
    func clockSetBack(by offset: Int64) {
        var admission = SampleAdmission()
        _ = admission.evaluate(fix(), wallMillis: epoch, monotonicMillis: 0)
        let wall = epoch - offset + 1_000
        let next = admission.evaluate(fix(point(at: wall)), wallMillis: wall, monotonicMillis: 1_000)
        #expect(next.outcome == .measured && next.reset == .clockChange)
    }

    @Test("A-9 : une position toutes les 900 ms au plus atteint le filtre ; les autres restent admises", arguments: [
        (Int64(100), 9), (250, 4), (500, 2), (899, 2), (900, 1), (1_000, 1), (2_000, 1),
    ])
    func sampling(interval: Int64, oneIn stride: Int) {
        var admission = SampleAdmission()
        for index in 0..<40 {
            let elapsed = Int64(index) * interval
            let decision = admission.evaluate(
                fix(point(at: epoch + elapsed)), wallMillis: epoch + elapsed, monotonicMillis: elapsed
            )
            #expect(decision.outcome == (index % stride == 0 ? .measured : .betweenSamples))
            #expect(decision.sample != nil && decision.reset == nil)
        }
    }

    @Test("A-4 : une position datée d'avant START ou REPRISE est refusée, même récente", arguments: [
        (Int64(300), false), (4_900, false), (299, true), (0, true),
    ])
    func positionFromBeforeStart(age: Int64, isAdmitted: Bool) {
        var admission = SampleAdmission()
        admission.beginMeasuring(atMonotonicMillis: 10_000)
        let decision = admission.evaluate(fix(age: age), wallMillis: epoch, monotonicMillis: 10_299)
        #expect(decision.outcome == (isAdmitted ? .measured : .staleLocation))
    }

    @Test("A-5 : un flux vivant daté avec un décalage constant est reconnu en 3 s", arguments: [
        Int64(-3_600_000), -6_000, 6_000, 60_000,
    ])
    func constantClockOffset(offset: Int64) {
        var admission = SampleAdmission()
        let outcomes = (0..<8).map { second in
            let elapsed = Int64(second) * 1_000
            return admission.evaluate(
                fix(point(at: epoch + offset + elapsed)), wallMillis: epoch + elapsed, monotonicMillis: elapsed
            ).outcome
        }
        #expect(outcomes == Array(repeating: .staleLocation, count: 3) + Array(repeating: .measured, count: 5))
    }

    @Test("A-5 : même reconnaissance quand le délai de livraison varie de 50 ms à 1,5 s")
    func irregularDelivery() {
        var random = SeededGenerator(41)
        for _ in 0..<200 {
            var admission = SampleAdmission()
            let outcomes = (0..<6).map { second in
                let dated = Int64(second) * 1_000
                let delivered = dated + .random(in: 50...1_500, using: &random)
                return admission.evaluate(
                    fix(point(at: epoch - 60_000 + dated)), wallMillis: epoch + delivered, monotonicMillis: delivered
                ).outcome
            }
            #expect(outcomes.last == .measured)
        }
    }

    @Test("A-5 : iPhone en retard de quelques secondes, une position redonnée n'est pas prise pour un recul d'horloge")
    func slightlyLateClock() {
        var admission = SampleAdmission()
        for second in 0..<20 {
            let elapsed = Int64(second) * 1_000
            let position = fix(point(at: epoch + 2_000 + elapsed))
            var again = position
            again.latitude += 1e-5
            #expect(admission.evaluate(position, wallMillis: epoch + elapsed, monotonicMillis: elapsed).reset == nil)
            #expect(admission.evaluate(again, wallMillis: epoch + elapsed + 300, monotonicMillis: elapsed + 300)
                == .init(.nonMonotonicTimestamp))
        }
    }

    /// Un flux d'une position par seconde, livrée `latency` ms après sa date, sur un iPhone
    /// dont l'heure avance de `shift` ms.
    struct Flow {
        var admission = SampleAdmission()
        let shift: Int64, latency: Int64

        mutating func deliver(dated: Int64) -> AdmissionOutcome {
            let arrival = dated + latency
            return admission.evaluate(
                RawLocationFix(
                    latitude: 44.86, longitude: -0.56, timestampMillis: epoch + dated,
                    horizontalAccuracy: 5, speed: 15, speedAccuracy: 0.5
                ),
                wallMillis: epoch + arrival + shift, monotonicMillis: arrival
            ).outcome
        }

        /// Dates mesurées après une reprise à l'instant `resume`, 20 s après le départ.
        mutating func datesMeasured(resumingAt resume: Int64) -> [Int64] {
            var dates: [Int64] = []
            var hasResumed = false
            for second in Int64(0)..<40 {
                if !hasResumed, second * 1_000 + latency >= resume {
                    admission.beginMeasuring(atMonotonicMillis: resume)
                    hasResumed = true
                }
                if deliver(dated: second * 1_000) == .measured, hasResumed { dates.append(second * 1_000) }
            }
            return dates
        }
    }

    @Test("A-4, A-5 : heure fausse et livraison lente, aucune position d'avant la reprise n'est mesurée",
          arguments: [Int64(0), 1_500, 4_000, 60_000, -2_500, -4_000, -60_000], [Int64(100), 600, 1_000, 1_500, 1_900])
    func nothingBeforeResume(shift: Int64, latency: Int64) {
        for phase in Int64(0)..<10 {
            var flow = Flow(shift: shift, latency: latency)
            let resume = 20_000 + phase * 100
            let dates = flow.datesMeasured(resumingAt: resume)
            #expect(dates.first! >= resume)
            #expect(dates.first! <= resume + 4_000) // le prix du doute reste borné
        }
    }

    @Test("A-5 : iPhone à l'heure, la reprise est immédiate", arguments: [Int64(-150), 0, 40])
    func correctClockLosesNothing(shift: Int64) {
        var flow = Flow(shift: shift, latency: 100)
        #expect(flow.datesMeasured(resumingAt: 19_950).first == 20_000)
    }

    @Test("A-5 : l'écart d'heure reste connu d'une session à l'autre")
    func offsetSurvivesSessions() {
        var flow = Flow(shift: 3_600_000, latency: 100)
        flow.admission.beginMeasuring(atMonotonicMillis: 0)
        let first = (Int64(1)...10).map { flow.deliver(dated: $0 * 1_000) }
        #expect(first.prefix(3).allSatisfy { $0 == .staleLocation } && first.last == .measured)
        flow.admission.beginMeasuring(atMonotonicMillis: 60_050)
        #expect(flow.deliver(dated: 60_000) == .staleLocation)
        #expect(flow.deliver(dated: 61_000) == .staleLocation) // 2 s de doute
        #expect(flow.deliver(dated: 62_000) == .measured)
    }

    @Test("A-4, A-5 : iPhone en retard, une position en cache prise pour référence est remplacée", arguments: [Int64(4_500), 15_000])
    func cachedReferenceIsReplaced(delay: Int64) {
        var admission = SampleAdmission()
        func receive(north: Double, dated: Int64, at now: Int64) -> SampleAdmission.Decision {
            admission.evaluate(fix(point(north: north, at: epoch + dated)), wallMillis: epoch + now - delay, monotonicMillis: now)
        }
        admission.beginMeasuring(atMonotonicMillis: 0)
        // Vieille de `delay`, elle paraît prise à l'instant.
        #expect(receive(north: 0, dated: -delay, at: 0).outcome == .measured)
        let live = (Int64(1)...12).map { receive(north: 100 + 25 * Double($0), dated: $0 * 1_000, at: $0 * 1_000) }
            .filter { $0.outcome == .measured }
        #expect(live.first?.reset == .staleReference)
        #expect(live.count > 5 && live.dropFirst().allSatisfy { $0.reset == nil })
    }

    @Test("A-5 : ni une position en cache répétée, ni un lot livré en retard ne passent pour un flux vivant")
    func staleFlowIsNotLive() {
        var admission = SampleAdmission()
        for second in 0..<60 { // toujours la même date
            let elapsed = Int64(second) * 1_000
            let cached = fix(point(north: Double(second), at: epoch - 60_000))
            #expect(admission.evaluate(cached, wallMillis: epoch + elapsed, monotonicMillis: elapsed).outcome == .staleLocation)
        }
        for second in 0..<60 { // une minute de positions, livrée en 6 s
            let late = fix(point(at: epoch + Int64(second) * 1_000))
            let now = Int64(120_000 + second * 100)
            #expect(admission.evaluate(late, wallMillis: epoch + now, monotonicMillis: now).outcome == .staleLocation)
        }
    }
}
