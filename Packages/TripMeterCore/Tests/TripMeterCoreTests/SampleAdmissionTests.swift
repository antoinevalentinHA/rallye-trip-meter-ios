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

    func evaluate(_ fix: RawLocationFix, wall: Int64 = epoch) -> SampleAdmission.Decision {
        var admission = SampleAdmission()
        return admission.evaluate(fix, wallMillis: wall)
    }

    @Test("DE-18 : coordonnées invalides refusées", arguments: [
        (Double.nan, 0.0), (0, .nan), (90.0001, 0), (-90.0001, 0), (0, 180.0001), (0, -180.0001), (.infinity, 0),
    ])
    func invalidCoordinates(latitude: Double, longitude: Double) {
        let position = GeoPoint(latitude: latitude, longitude: longitude, timestampMillis: epoch)
        #expect(evaluate(fix(position)) == .refused(.invalidCoordinates))
    }

    @Test("Précision négative : Core Location déclare la position invalide")
    func negativeAccuracyMeansInvalid() {
        #expect(evaluate(fix(accuracy: -1)) == .refused(.invalidCoordinates))
        #expect(evaluate(fix(accuracy: .nan)) == .refused(.invalidCoordinates))
    }

    @Test("LE-05, LE-06 : une vitesse invalide devient absente, jamais nulle", arguments: [
        (-1.0, 1.0), (10.0, -1.0), (.nan, 1.0),
    ])
    func invalidSpeedIsAbsent(speed: Double, speedAccuracy: Double) {
        #expect(fix(speed: speed, speedAccuracy: speedAccuracy).sample?.speedMetersPerSecond == nil)
        #expect(fix(speed: speed, speedAccuracy: speedAccuracy).sample != nil)
        #expect(fix(speed: 0, speedAccuracy: 0).sample?.speedMetersPerSecond == 0)
    }

    @Test("DE §7.2, DE-25 : une position de plus de 5 s est refusée", arguments: [
        (Int64(5_000), true), (5_001, false), (-5_000, true), (-5_001, false), (678_000, false),
    ])
    func staleness(age: Int64, isAdmitted: Bool) {
        let decision = evaluate(fix(age: age))
        #expect((decision == .refused(.staleLocation)) == !isAdmitted)
    }

    @Test("DE-06 : au-delà de 30 m d'incertitude, refus", arguments: [(30.0, true), (30.01, false), (1500, false)])
    func accuracyLimit(accuracy: Double, isAdmitted: Bool) {
        #expect((evaluate(fix(accuracy: accuracy)) == .refused(.accuracyTooPoor)) == !isAdmitted)
    }

    @Test("DE-17 : horodatage non monotone refusé ; relecture exacte ignorée")
    func monotonicity() {
        var admission = SampleAdmission()
        let first = fix()
        _ = admission.evaluate(first, wallMillis: epoch)
        #expect(admission.evaluate(first, wallMillis: epoch + 500) == .duplicate(first.sample!))
        #expect(admission.evaluate(fix(point(north: 4)), wallMillis: epoch + 500) == .refused(.nonMonotonicTimestamp))
        #expect(admission.evaluate(fix(age: 1), wallMillis: epoch + 500) == .refused(.nonMonotonicTimestamp))
    }

    @Test("DE-05, I-19 : une position refusée ne devient jamais la référence temporelle")
    func refusedFixLeavesNoTrace() {
        var admission = SampleAdmission()
        _ = admission.evaluate(fix(), wallMillis: epoch)
        _ = admission.evaluate(fix(point(at: epoch + 3_000), accuracy: 200), wallMillis: epoch + 3_000)
        let next = fix(point(at: epoch + 2_000))
        #expect(admission.evaluate(next, wallMillis: epoch + 3_000) == .admitted(next.sample!, reset: nil))
    }

    @Test("LE-11 : plus de 10 s entre deux positions exploitables rompt la référence", arguments: [
        (Int64(10_000), nil as ReferenceResetReason?), (10_001, .timeGap),
    ])
    func timeGap(gap: Int64, reset: ReferenceResetReason?) {
        var admission = SampleAdmission()
        _ = admission.evaluate(fix(), wallMillis: epoch)
        let next = fix(point(at: epoch + gap))
        #expect(admission.evaluate(next, wallMillis: epoch + gap) == .admitted(next.sample!, reset: reset))
    }

    @Test("LE-15 : un recul de l'horloge murale ne fige pas le compteur")
    func clockSetBack() {
        var admission = SampleAdmission()
        _ = admission.evaluate(fix(), wallMillis: epoch)
        let hourEarlier = fix(point(at: epoch - 3_600_000))
        #expect(admission.evaluate(hourEarlier, wallMillis: epoch - 3_600_000)
            == .admitted(hourEarlier.sample!, reset: .clockChange))
    }
}
