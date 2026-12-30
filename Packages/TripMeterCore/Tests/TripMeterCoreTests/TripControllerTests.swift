// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

import Testing
@testable import TripMeterCore

/// Contrats TripController et TripState : commandes utilisateur.
struct TripControllerTests {
    static let corrections: [(TripCommand, Double)] = [
        (.adjustPartialMinus100, -100), (.adjustPartialMinus10, -10),
        (.adjustPartialPlus10, 10), (.adjustPartialPlus100, 100),
    ]
    static let everyCommand = corrections.map(\.0) + [.resetPartial, .sessionAction, .stop, .resetTotal, .newRun]

    func state(_ session: SessionState, partial: Double = 432.5) -> TripState {
        TripState(sessionState: session, totalDistanceMeters: 5_000.25, partialDistanceMeters: partial)
    }

    @Test("I-08, TC-10, TD-05 : corriger le partiel ne touche jamais au total",
          arguments: corrections, SessionState.allCases)
    func correctionOnlyTouchesPartial(correction: (TripCommand, Double), session: SessionState) {
        let before = state(session)
        let after = TripController.apply(correction.0, to: before)
        #expect(after.partialDistanceMeters == 432.5 + correction.1)
        var expected = before
        expected.partialDistanceMeters = after.partialDistanceMeters
        #expect(after == expected)
    }

    @Test("I-03 : une correction s'arrête à zéro")
    func correctionStopsAtZero() {
        #expect(TripController.apply(.adjustPartialMinus100, to: state(.running, partial: 60)).partialDistanceMeters == 0)
        #expect(TripController.apply(.adjustPartialMinus10, to: state(.running, partial: 0)).partialDistanceMeters == 0)
    }

    @Test("I-07, TC-09 : remettre le partiel à zéro ne touche jamais au total", arguments: SessionState.allCases)
    func resetPartial(session: SessionState) {
        #expect(TripController.apply(.resetPartial, to: state(session)) == state(session, partial: 0))
    }

    @Test("Remise à zéro du total seul : le partiel et la session sont conservés", arguments: SessionState.allCases)
    func resetTotal(session: SessionState) {
        let after = TripController.apply(.resetTotal, to: state(session))
        #expect(after.totalDistanceMeters == 0)
        #expect(after.partialDistanceMeters == 432.5)
        #expect(after.sessionState == session)
    }

    @Test("I-14, TC-08 : nouveau parcours, les deux compteurs à zéro, session conservée", arguments: SessionState.allCases)
    func newRun(session: SessionState) {
        let after = TripController.apply(.newRun, to: state(session))
        #expect(after.totalDistanceMeters == 0)
        #expect(after.partialDistanceMeters == 0)
        #expect(after.sessionState == session)
    }

    @Test("I-01, I-11, I-13 : transitions de session, distances conservées", arguments: [
        (SessionState.stopped, TripCommand.sessionAction, SessionState.running),
        (.running, .sessionAction, .paused),
        (.paused, .sessionAction, .running),
        (.running, .stop, .stopped),
        (.paused, .stop, .stopped),
        (.stopped, .stop, .stopped),
    ])
    func sessionTransitions(from: SessionState, command: TripCommand, to: SessionState) {
        let after = TripController.apply(command, to: state(from))
        #expect(after.sessionState == to)
        #expect(after.totalDistanceMeters == 5_000.25)
        #expect(after.partialDistanceMeters == 432.5)
    }

    @Test("TC-06 : remises à zéro et arrêt répétés sont sans effet", arguments: [
        TripCommand.resetPartial, .stop, .resetTotal, .newRun,
    ])
    func idempotence(command: TripCommand) {
        let once = TripController.apply(command, to: state(.running))
        #expect(TripController.apply(command, to: once) == once)
    }

    @Test("I-05, I-05b, I-06, TC-24 : seules les remises à zéro explicites font baisser un compteur")
    func countersOnlyDecreaseOnExplicitReset() {
        var generator = SeededGenerator(99)
        var current = state(.stopped)
        for _ in 0..<5_000 {
            let command = Self.everyCommand.randomElement(using: &generator)!
            let next = TripController.apply(command, to: current)
            #expect(next.totalDistanceMeters >= 0 && next.partialDistanceMeters >= 0)
            if next.totalDistanceMeters < current.totalDistanceMeters {
                #expect(command == .resetTotal || command == .newRun)
            }
            if next.partialDistanceMeters < current.partialDistanceMeters {
                #expect([.resetPartial, .newRun, .adjustPartialMinus10, .adjustPartialMinus100].contains(command))
            }
            current = next
            current.totalDistanceMeters += 7
            current.partialDistanceMeters += 7
        }
    }
}

struct CalibrationTests {
    @Test("I-15, TC-12 : le coefficient reste strictement positif et borné", arguments: [
        (-50_000, 900), (0, 900), (899, 900), (900, 900), (1_100, 1_100), (1_101, 1_100), (50_000, 1_100),
    ])
    func bounds(requested: Int, stored: Int) {
        #expect(CalibrationCoefficient(perMille: requested).perMille == stored)
        #expect(CalibrationCoefficient(perMille: requested).value > 0)
    }

    @Test("Mille allers-retours de réglage reviennent exactement au neutre")
    func noDrift() {
        var coefficient = CalibrationCoefficient.neutral
        for _ in 0..<1_000 { coefficient = coefficient.adjusted(byPerMille: 1).adjusted(byPerMille: 10) .adjusted(byPerMille: -11) }
        #expect(coefficient == .neutral)
        #expect(coefficient.value == 1.0)
        #expect(!coefficient.isActive)
    }

    @Test("DE-14, I-16, I-SEP : le coefficient multiplie l'affichage des deux distances, pas la vitesse")
    func displayOnly() {
        let readout = TripReadout(
            sessionState: .running, totalDistanceMeters: 10_000, partialDistanceMeters: 1_000,
            speedMetersPerSecond: 10, signal: .ok(accuracyMeters: 5)
        )
        let neutral = TripDisplay(readout)
        let calibrated = TripDisplay(readout, calibration: CalibrationCoefficient(perMille: 1_050))
        #expect((neutral.totalText, neutral.partialText) == ("10.00 km", "1.00 km"))
        #expect((calibrated.totalText, calibrated.partialText) == ("10.50 km", "1.05 km"))
        #expect(calibrated.speedText == neutral.speedText)
        #expect(calibrated.calibrationText == "CAL 1.050")
        #expect(neutral.calibrationText == nil)
    }
}
