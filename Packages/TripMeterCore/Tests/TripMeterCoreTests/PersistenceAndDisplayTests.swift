// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

import ConformanceKit
import Foundation
import Testing
@testable import TripMeterCore

struct PersistenceTests {
    struct DiskFull: Error {}
    let snapshot = TripStateSnapshot(totalDistanceMeters: 1234.5, partialDistanceMeters: 67.25, sessionState: .paused)

    @Test("I-17, TC-17 : une session active interrompue revient en pause, distances intactes")
    func runningIsRestoredPaused() {
        let bench = Bench(restoring: .init(totalDistanceMeters: 900, partialDistanceMeters: 40, sessionState: .running))
        #expect(bench.runtime.state.sessionState == .paused)
        #expect(bench.runtime.restoredInterruptedSession)
        #expect((bench.total, bench.partial) == (900, 40))
        #expect(bench.store.saved.last?.sessionState == .paused)
        #expect(bench.runtime.needsAcquisition)
        bench.drive(seconds: 30)
        #expect(bench.total == 900)
        bench.runtime.perform(.sessionAction)
        bench.drive(seconds: 31)
        #expect(abs(bench.total - 900 - 450) < 0.01)
    }

    @Test("Pause et arrêt sont restaurés tels quels", arguments: [SessionState.paused, .stopped])
    func otherStatesAreRestoredAsIs(session: SessionState) {
        let bench = Bench(restoring: .init(totalDistanceMeters: 900, partialDistanceMeters: 40, sessionState: session))
        #expect(bench.runtime.state.sessionState == session)
        #expect(!bench.runtime.restoredInterruptedSession)
        #expect(bench.runtime.needsAcquisition == (session == .paused))
    }

    @Test("I-20, TC-04, TC-23 : toute commande est écrite aussitôt", arguments: TripControllerTests.everyCommand)
    func commandsAreSavedImmediately(command: TripCommand) {
        let bench = Bench(restoring: .init(totalDistanceMeters: 900, partialDistanceMeters: 400, sessionState: .paused))
        let writes = bench.store.saved.count
        bench.runtime.perform(command)
        #expect(bench.store.saved.count == writes + 1)
        #expect(bench.store.saved.last == TripStateSnapshot(bench.runtime.state))
    }

    @Test("TC-23 : une coupure ne perd jamais plus de 5 s de distance, et l'écriture reste espacée")
    func accumulationIsSavedPeriodically() {
        let bench = Bench()
        bench.runtime.perform(.sessionAction)
        bench.fix(speed: 0)
        bench.drive(seconds: 20)
        let writes = bench.store.saved.count
        for _ in 0..<100 {
            bench.drive(seconds: 1)
            #expect(bench.total - bench.store.saved.last!.totalDistanceMeters <= 5 * 15 + 0.01)
        }
        #expect(bench.store.saved.count - writes <= 21)
    }

    @Test("TC-22 : un échec d'écriture est signalé et ne modifie pas la mesure")
    func saveFailureNeverRollsBack() {
        let bench = Bench()
        bench.runtime.perform(.sessionAction)
        bench.fix(speed: 0)
        bench.drive(seconds: 20)
        bench.store.failure = DiskFull()
        bench.runtime.perform(.adjustPartialPlus100)
        #expect(bench.runtime.readout.hasPersistenceFailure)
        #expect(abs(bench.partial - 400) < 0.01)
        bench.drive(seconds: 10)
        #expect(abs(bench.total - 450) < 0.01)
        bench.store.failure = nil
        bench.runtime.perform(.adjustPartialPlus10)
        #expect(!bench.runtime.readout.hasPersistenceFailure)
    }

    @Test("I-02 : une sauvegarde aberrante est refusée", arguments: ["-1", "1e999", "null", "\"x\""])
    func invalidSnapshotIsRejected(distance: String) {
        let json = "{\"totalDistanceMeters\":\(distance),\"partialDistanceMeters\":0,\"sessionState\":\"Paused\"}"
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(TripStateSnapshot.self, from: Data(json.utf8))
        }
    }

    @Test("Aller-retour fichier exact, y compris les doubles non représentables en décimal court")
    func fileRoundTrip() throws {
        let store = JSONFileStore<TripStateSnapshot>(url: try temporaryDirectory().appendingPathComponent("a/state.json"))
        #expect(try store.load() == nil)
        var value = snapshot
        value.totalDistanceMeters = 0.1 + 0.2
        try store.save(value)
        #expect(try store.load() == value)
        let calibration = JSONFileStore<CalibrationCoefficient>(url: store.url.deletingLastPathComponent().appendingPathComponent("c.json"))
        try calibration.save(CalibrationCoefficient(perMille: 1_013))
        #expect(try calibration.load()?.perMille == 1_013)
    }

    @Test("Fichier corrompu : signalé, mis de côté, jamais écrasé", arguments: ["", "{", "{\"version\":1}", "\u{0}\u{1}"])
    func corruptedFileIsKeptAside(content: String) throws {
        let url = try temporaryDirectory().appendingPathComponent("state.json")
        try Data(content.utf8).write(to: url)
        let runtime = TripRuntime(store: JSONFileStore<TripStateSnapshot>(url: url), clock: ScriptedClock())
        #expect(runtime.readout.hasPersistenceFailure)
        #expect(runtime.state.sessionState == .stopped)
        runtime.perform(.adjustPartialPlus10)
        #expect(!runtime.readout.hasPersistenceFailure)
        #expect(try Data(contentsOf: url.appendingPathExtension("unreadable")) == Data(content.utf8))
        #expect(try JSONFileStore<TripStateSnapshot>(url: url).load()?.partialDistanceMeters == 10)
    }
}

struct DisplayTests {
    func display(
        total: Double = 0, partial: Double = 0, speed: Double? = 0,
        signal: GpsSignal = .unknown, session: SessionState = .running
    ) -> TripDisplay {
        TripDisplay(TripReadout(
            sessionState: session, totalDistanceMeters: total, partialDistanceMeters: partial,
            speedMetersPerSecond: speed, signal: signal
        ))
    }

    @Test("TD-15 : distances en km, deux décimales, arrondi au plus proche", arguments: [
        (0.0, "0.00 km"), (4.99, "0.00 km"), (5, "0.01 km"), (12_844.9, "12.84 km"),
        (12_845, "12.85 km"), (999_994.9, "999.99 km"), (1_234_567, "1234.57 km"),
    ])
    func kilometers(meters: Double, text: String) {
        #expect(display(partial: meters).partialText == text)
        #expect(display(total: meters).totalText == text)
    }

    @Test("TD-16 : vitesse en km/h sans décimale ; inconnue, elle n'est pas remplacée par 0", arguments: [
        (0.0 as Double?, "0 km/h"), (13.9, "50 km/h"), (25, "90 km/h"), (nil, "—"),
    ])
    func speed(value: Double?, text: String) {
        #expect(display(speed: value).speedText == text)
    }

    @Test("TD-08, TD-10 : chaque état GPS a un texte distinct, sans dépendre d'une couleur")
    func signalTexts() {
        let signals: [GpsSignal] = [
            .unknown, .searching, .ok(accuracyMeters: 5), .degraded(accuracyMeters: 22),
            .invalid(accuracyMeters: 80), .lost,
        ]
        let texts = signals.map { display(signal: $0).signalText }
        #expect(Set(texts).count == signals.count)
        #expect(display(signal: .degraded(accuracyMeters: 22)).accuracyText?.contains("22") == true)
        #expect(display(signal: .lost).accuracyText == nil)
    }

    @Test("Une distance figée faute de GPS est annoncée comme non mesurée", arguments: SessionState.allCases)
    func suspendedMeasurement(session: SessionState) {
        for signal: GpsSignal in [.unknown, .searching, .invalid(accuracyMeters: 80), .lost] {
            #expect(display(signal: signal, session: session).isMeasurementSuspended == (session == .running))
        }
        for signal: GpsSignal in [.ok(accuracyMeters: 5), .degraded(accuracyMeters: 22)] {
            #expect(!display(signal: signal, session: session).isMeasurementSuspended)
        }
    }

    @Test("TD-14 : commande de session textuelle", arguments: [
        (SessionState.stopped, "START"), (.running, "PAUSE"), (.paused, "REPRISE"),
    ])
    func sessionAction(session: SessionState, text: String) {
        #expect(display(session: session).sessionActionText == text)
    }

    @Test("Écritures décimales : arrondi exact de la valeur décimale la plus courte", arguments: [
        (1.005, 2, "1.01"), (0.125, 2, "0.13"), (2.675, 2, "2.68"), (9.995, 2, "10.00"),
        (0.0, 2, "0.00"), (1e21, 2, "1000000000000000000000.00"), (1e-9, 2, "0.00"), (-1.5, 0, "-2"),
    ])
    func fixedNotation(value: Double, decimals: Int, text: String) {
        #expect(DecimalNotation.fixed(value, decimals: decimals) == text)
    }
}
