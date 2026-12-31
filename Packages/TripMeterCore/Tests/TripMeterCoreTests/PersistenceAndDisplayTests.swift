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
        #expect(bench.runtime.readout.incident == .interruptedSession)
        #expect((bench.total, bench.partial) == (900, 40))
        #expect(bench.store.saved.last?.sessionState == .paused)
        #expect(bench.runtime.needsAcquisition)
        bench.drive(seconds: 30)
        #expect(bench.signal == .ok(accuracyMeters: 5)) // le statut GPS vit dès la restauration
        #expect(bench.total == 900)
        bench.runtime.perform(.sessionAction)
        bench.drive(seconds: 31)
        #expect(abs(bench.total - 900 - 450) < 0.01)
    }

    @Test("Pause et arrêt sont restaurés tels quels", arguments: [SessionState.paused, .stopped])
    func otherStatesAreRestoredAsIs(session: SessionState) {
        let bench = Bench(restoring: .init(totalDistanceMeters: 900, partialDistanceMeters: 40, sessionState: session))
        #expect(bench.runtime.state.sessionState == session)
        #expect(bench.runtime.readout.incident == nil)
        #expect(bench.runtime.needsAcquisition == (session == .paused))
    }

    @Test("L'interruption reste signalée d'un lancement à l'autre, jusqu'à ce que l'utilisateur reprenne la main", arguments: [
        TripCommand.sessionAction, .stop, .newRun,
    ])
    func incidentSurvivesRelaunch(command: TripCommand) {
        let first = Bench(restoring: .init(totalDistanceMeters: 900, partialDistanceMeters: 40, sessionState: .running))
        first.runtime.perform(.adjustPartialPlus10) // une correction ne vaut pas reprise
        let second = Bench(restoring: first.store.saved.last)
        #expect(second.runtime.readout.incident == .interruptedSession)
        second.runtime.perform(command)
        #expect(second.runtime.readout.incident == nil)
        #expect(second.store.saved.last?.incident == nil)
    }

    @Test("V-4 : quitter l'écran écrit l'état en mémoire")
    func flushSaves() {
        let bench = Bench()
        bench.start()
        bench.drive(seconds: 12)
        #expect(bench.store.saved.last!.totalDistanceMeters != bench.total)
        bench.runtime.flush()
        #expect(bench.store.saved.last!.totalDistanceMeters == bench.total)
    }

    @Test("TC-23 : une écriture périodique ratée est retentée, même véhicule arrêté")
    func periodicSaveIsRetried() {
        let bench = Bench()
        bench.start()
        bench.drive(seconds: 20)
        bench.store.failure = DiskFull()
        bench.drive(seconds: 10)
        bench.stand(seconds: 10) // la valeur finale a déjà été tentée, en vain
        #expect(bench.runtime.readout.hasPersistenceFailure)
        bench.store.failure = nil
        bench.stand(seconds: 6)
        #expect(!bench.runtime.readout.hasPersistenceFailure)
        #expect(bench.store.saved.last!.totalDistanceMeters == bench.total)
    }

    @Test("I-20, TC-04, TC-23 : toute commande est écrite aussitôt", arguments: TripControllerTests.everyCommand)
    func commandsAreSavedImmediately(command: TripCommand) {
        let bench = Bench(restoring: .init(totalDistanceMeters: 900, partialDistanceMeters: 400, sessionState: .paused))
        let writes = bench.store.saved.count
        bench.runtime.perform(command)
        #expect(bench.store.saved.count == writes + 1)
        #expect(bench.store.saved.last == TripStateSnapshot(
            totalDistanceMeters: bench.total, partialDistanceMeters: bench.partial,
            sessionState: bench.runtime.state.sessionState
        ))
    }

    @Test("TC-23 : une coupure ne perd jamais plus de 5 s de distance, et l'écriture reste espacée")
    func accumulationIsSavedPeriodically() {
        let bench = Bench()
        bench.start()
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
        bench.start()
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

    @Test("V-6 : une lecture qui échoue un instant n'autorise pas à écraser les compteurs")
    func transientReadFailure() throws {
        let url = try temporaryDirectory().appendingPathComponent("state.json")
        let healthy = JSONFileStore<TripStateSnapshot>(url: url)
        try healthy.save(snapshot)
        let content = try Data(contentsOf: url)

        try Data("illisible".utf8).write(to: url)
        let store = JSONFileStore<TripStateSnapshot>(url: url)
        #expect(throws: (any Error).self) { try store.load() }
        try content.write(to: url) // le fichier redevient lisible
        try store.save(.init(totalDistanceMeters: 0, partialDistanceMeters: 0, sessionState: .stopped))
        #expect(try Data(contentsOf: url.appendingPathExtension("unreadable")) == content)
        try store.save(snapshot)
        #expect(!FileManager.default.fileExists(atPath: url.appendingPathExtension("unreadable-2").path))
    }

    @Test("V-6 : disque plein pendant la mise de côté, la copie entamée est effacée et l'original intact")
    func partialCopyIsRemoved() throws {
        let url = try temporaryDirectory().appendingPathComponent("state.json")
        try Data("illisible".utf8).write(to: url)
        let store = JSONFileStore<TripStateSnapshot>(url: url)
        #expect(throws: (any Error).self) { try store.load() }
        store.copy = { _, target in
            try Data("illi".utf8).write(to: target)
            throw CocoaError(.fileWriteOutOfSpace)
        }
        #expect(throws: (any Error).self) { try store.save(TripStateSnapshot(totalDistanceMeters: 0, partialDistanceMeters: 0, sessionState: .stopped)) }
        #expect(!FileManager.default.fileExists(atPath: url.appendingPathExtension("unreadable").path))
        #expect(try Data(contentsOf: url) == Data("illisible".utf8))
    }

    @Test("V-6 : si la copie est impossible, rien n'est écrit et l'original reste en place")
    func impossibleCopy() throws {
        let url = try temporaryDirectory().appendingPathComponent("state.json")
        try Data("illisible".utf8).write(to: url)
        for name in ["unreadable"] + (2...99).map({ "unreadable-\($0)" }) {
            try Data().write(to: url.appendingPathExtension(name))
        }
        let runtime = TripRuntime(store: JSONFileStore<TripStateSnapshot>(url: url), clock: ScriptedClock())
        runtime.flush()
        #expect(runtime.readout.hasPersistenceFailure)
        #expect(try Data(contentsOf: url) == Data("illisible".utf8))
    }

    @Test("Fichier illisible : signalé d'un lancement à l'autre, mis de côté, jamais effacé", arguments: [
        "", "{", "{\"version\":1}", "\u{0}\u{1}",
        "{\"version\":99,\"value\":{\"totalDistanceMeters\":1,\"partialDistanceMeters\":1,\"sessionState\":\"Paused\"}}",
    ])
    func corruptedFileIsKeptAside(content: String) throws {
        let url = try temporaryDirectory().appendingPathComponent("state.json")
        func launch() -> TripRuntime {
            TripRuntime(store: JSONFileStore<TripStateSnapshot>(url: url), clock: ScriptedClock())
        }
        for copy in ["unreadable", "unreadable-2"] {
            try Data(content.utf8).write(to: url)
            #expect(launch().readout.incident == .unreadableState)
            let runtime = launch()
            #expect(runtime.readout.incident == .unreadableState)
            #expect(runtime.state == TripState())
            runtime.flush() // passage en arrière-plan
            #expect(!runtime.readout.hasPersistenceFailure)
            #expect(try Data(contentsOf: url.appendingPathExtension(copy)) == Data(content.utf8))
            #expect(launch().readout.incident == .unreadableState)
            runtime.perform(.sessionAction)
            #expect(runtime.readout.incident == nil)
        }
        #expect(try Data(contentsOf: url.appendingPathExtension("unreadable")) == Data(content.utf8))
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

    @Test("TD-08, TD-10 : chaque état GPS a le texte du contrat, et sa précision", arguments: [
        (GpsSignal.unknown, "GPS ?", nil as String?), (.searching, "GPS RECHERCHE", nil), (.lost, "GPS PERDU", nil),
        (.ok(accuracyMeters: 4.4), "GPS OK", "±4 m"), (.degraded(accuracyMeters: 22), "GPS DÉGRADÉ", "±22 m"),
        (.invalid(accuracyMeters: 80.6), "GPS INVALIDE", "±81 m"), (.invalid(accuracyMeters: nil), "GPS INVALIDE", nil),
    ])
    func signalTexts(signal: GpsSignal, text: String, accuracy: String?) {
        #expect(display(signal: signal).signalText == text)
        #expect(display(signal: signal).accuracyText == accuracy)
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

    @Test("TD-14 : état et commande de session textuels", arguments: [
        (SessionState.stopped, "ARRÊTÉ", "START"), (.running, "ACTIF", "PAUSE"), (.paused, "PAUSE", "REPRISE"),
    ])
    func sessionAction(session: SessionState, status: String, action: String) {
        #expect(display(session: session).sessionText == status)
        #expect(display(session: session).sessionActionText == action)
    }

    @Test("Écritures décimales : arrondi exact de la valeur décimale la plus courte", arguments: [
        (1.005, 2, "1.01"), (0.125, 2, "0.13"), (2.675, 2, "2.68"), (9.995, 2, "10.00"),
        (0.0, 2, "0.00"), (1e21, 2, "1000000000000000000000.00"), (1e-9, 2, "0.00"), (-1.5, 0, "-2"),
    ])
    func fixedNotation(value: Double, decimals: Int, text: String) {
        #expect(DecimalNotation.fixed(value, decimals: decimals) == text)
    }
}
