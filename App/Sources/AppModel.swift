// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

import Foundation
import Observation
import TripMeterCore
import UIKit

/// Relie l'interface, l'acquisition et `TripRuntime`. Aucune règle de mesure ici.
@MainActor
@Observable
final class AppModel {
    /// Question ou information qui attend une réponse de l'utilisateur.
    enum Prompt: Identifiable {
        case stop, resetTotal, newRun, locationDenied, preciseLocationRequired
        var id: Self { self }
    }

    /// Emplacements des fichiers de l'application.
    struct Storage {
        var privateDirectory: URL
        var publishedDirectory: URL

        static var standard: Storage {
            Storage(
                privateDirectory: .applicationSupportDirectory,
                publishedDirectory: .documentsDirectory.appending(path: "gpslogs", directoryHint: .isDirectory)
            )
        }
    }

    /// Cadence de lecture de l'état par l'écran : 3 Hz (TD-21).
    static let refreshInterval = 1.0 / 3.0

    private(set) var readout: TripReadout
    private(set) var calibration: CalibrationCoefficient
    private(set) var access: LocationAccess
    private(set) var pendingPublications = 0
    /// Journaux de sessions terminées qui n'ont pas pu devenir des traces.
    private(set) var unpublishedLogs = 0
    var prompt: Prompt?

    @ObservationIgnored let archive: SessionTraceArchive
    @ObservationIgnored private let runtime: TripRuntime
    @ObservationIgnored private let source: any LocationSource
    @ObservationIgnored private let calibrationStore: JSONFileStore<CalibrationCoefficient>
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var publication: Task<Void, Never>?
    /// START touché avant que l'autorisation ne soit accordée.
    @ObservationIgnored private var isStartPending = false
    private var hasCalibrationSaveFailure = false
    /// Le coefficient sauvegardé était illisible : l'application est revenue à 1,000.
    private(set) var isCalibrationUnreadable = false

    init(source: any LocationSource, storage: Storage = .standard, clock: any RuntimeClock = SystemClock()) {
        self.source = source
        archive = SessionTraceArchive(
            workDirectory: storage.privateDirectory.appending(path: "sessions", directoryHint: .isDirectory),
            publishedDirectory: storage.publishedDirectory
        )
        runtime = TripRuntime(
            store: JSONFileStore<TripStateSnapshot>(url: storage.privateDirectory.appending(path: "trip-state.json")),
            recorder: FileSessionRecorder(archive: archive, commitHash: BuildInfo.revision, device: BuildInfo.device),
            clock: clock
        )
        calibrationStore = JSONFileStore(url: storage.privateDirectory.appending(path: "calibration.json"))
        do {
            calibration = try calibrationStore.load() ?? .neutral
        } catch {
            calibration = .neutral
            isCalibrationUnreadable = true
        }
        readout = runtime.readout
        access = source.access

        source.onFix = { [weak self] in self?.runtime.receive($0) }
        source.onAccessChange = { [weak self] in self?.accessDidChange() }
        sessionDidChange()
        if runtime.state.sessionState == .stopped { publishFinishedSessions() }
    }

    var display: TripDisplay { TripDisplay(readout, calibration: calibration) }
    var isStopped: Bool { readout.sessionState == .stopped }

    // MARK: - Commandes

    func perform(_ command: TripCommand) {
        if command == .sessionAction, !canStartOrResume() { return }
        let previous = runtime.state.sessionState
        runtime.perform(command)
        if runtime.state.sessionState != previous { sessionDidChange() }
        if command == .stop { publishFinishedSessions() }
        refresh()
    }

    /// Une session ne démarre ni ne reprend sans position précise : elle afficherait une
    /// distance qui n'est pas mesurée.
    private func canStartOrResume() -> Bool {
        guard runtime.state.sessionState != .running else { return true }
        isStartPending = false
        switch source.access {
        case .granted: return true
        case .undetermined:
            isStartPending = true
            source.requestAccess()
        case .reduced:
            isStartPending = true
            requestPreciseAccess()
        case .denied:
            prompt = .locationDenied
        }
        return false
    }

    private func accessDidChange() {
        let previous = access
        access = source.access
        // Autorisation retirée puis rendue en cours de session : l'acquisition repart.
        if access == .granted, runtime.needsAcquisition { startSource() }
        guard isStartPending, access != .undetermined else { return }
        switch access {
        case .granted:
            perform(.sessionAction)
        case .reduced where previous == .undetermined:
            requestPreciseAccess()
        case .reduced:
            break // la réponse à la demande de position exacte n'est pas encore arrivée
        case .denied, .undetermined:
            isStartPending = false
            prompt = .locationDenied
        }
    }

    private func requestPreciseAccess() {
        source.requestPreciseAccess { [weak self] in
            guard let self else { return }
            accessDidChange()
            guard isStartPending else { return }
            isStartPending = false
            prompt = .preciseLocationRequired
        }
    }

    func adjustCalibration(byPerMille step: Int) { setCalibration(calibration.adjusted(byPerMille: step)) }
    func resetCalibration() { setCalibration(.neutral) }

    private func setCalibration(_ value: CalibrationCoefficient) {
        calibration = value
        do {
            try calibrationStore.save(value)
            hasCalibrationSaveFailure = false
            isCalibrationUnreadable = false
        } catch {
            hasCalibrationSaveFailure = true
        }
    }

    var hasPersistenceFailure: Bool { readout.hasPersistenceFailure || hasCalibrationSaveFailure }

    /// À appeler quand l'application quitte l'écran ou se ferme.
    func saveNow() { runtime.flush() }

    // MARK: - Cycle de vie

    private func sessionDidChange() {
        guard runtime.needsAcquisition else {
            source.stop()
            timer?.invalidate()
            timer = nil
            return
        }
        startSource()
        guard timer == nil else { return }
        let timer = Timer(timeInterval: Self.refreshInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.runtime.heartbeat()
                self?.refresh()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func startSource() { source.start(isPaused: runtime.state.sessionState == .paused) }

    private func refresh() {
        let current = runtime.readout
        if current != readout { readout = current }
    }

    private func publishFinishedSessions() {
        let archive = archive
        let logs = archive.pendingLogs()
        guard !logs.isEmpty else { return }
        pendingPublications += 1
        publication = Task { [previous = publication] in
            await previous?.value
            unpublishedLogs = await Task.detached(priority: .userInitiated) { archive.publish(logs) }.value
            pendingPublications -= 1
        }
    }
}

enum BuildInfo {
    /// Version et révision inscrites dans chaque journal de session.
    static var revision: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let commit = info["RTMSourceRevision"] as? String ?? ""
        return commit.isEmpty ? version : "\(version)+\(commit)"
    }

    @MainActor static var device: String {
        var system = utsname()
        uname(&system)
        let model = withUnsafeBytes(of: &system.machine) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
        return "\(model) iOS \(UIDevice.current.systemVersion)"
    }
}
