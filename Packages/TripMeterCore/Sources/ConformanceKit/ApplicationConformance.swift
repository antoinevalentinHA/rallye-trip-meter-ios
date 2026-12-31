// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

import Foundation
import TripMeterCore

/// Horloge pilotée par le scénario.
public final class ScriptedClock: RuntimeClock {
    public var wallMillis: Int64
    public var monotonicMillis: Int64 = 0

    public init(wallMillis: Int64 = 1_790_000_000_000) { self.wallMillis = wallMillis }

    public func advance(byMillis delta: Int64) {
        wallMillis += delta
        monotonicMillis += delta
    }
}

public final class MemoryStore: ValueStore {
    public private(set) var saved: [TripStateSnapshot] = []
    public var failure: (any Error)?

    public init(_ initial: TripStateSnapshot? = nil) { saved = initial.map { [$0] } ?? [] }

    public func load() throws -> TripStateSnapshot? { saved.last }

    public func save(_ value: TripStateSnapshot) throws {
        if let failure { throw failure }
        saved.append(value)
    }
}

public final class MemoryRecorder: SessionRecorder {
    public private(set) var ticks: [(entry: TickLogEntry, annotations: TickLogAnnotations)] = []
    public private(set) var openCount = 0
    public private(set) var isOpen = false
    public let isInterrupted = false

    public init() {}

    public func begin(startedAtMillis: Int64) {
        if !isOpen { openCount += 1 }
        isOpen = true
    }

    public func record(_ entry: TickLogEntry, annotations: TickLogAnnotations) { ticks.append((entry, annotations)) }
    public func flush() {}
    public func finish() { isOpen = false }
}

/// Application iOS complète (admission, ruptures, surveillance, filtre) pilotée par un
/// scénario, sans Core Location.
public enum ApplicationReplay {
    public struct Result: Sendable {
        /// Mêmes colonnes que la trace de référence. Les textes de vitesse, de précision
        /// et de statut n'y figurent pas : Android n'a pas d'équivalent à comparer.
        public var rows: [TraceRow] = []
        /// Sort de la position de chaque événement, tel que journalisé.
        public var outcomes: [String] = []
        /// Ce que l'écran affirme après chaque événement.
        public var readouts: [TripReadout] = []
    }

    public static func run(_ scenario: Scenario) -> Result {
        let recorder = MemoryRecorder()
        var result = Result()
        var calibration = CalibrationCoefficient.neutral
        var trail = FNV1a()
        var ticksBefore = 0
        play(scenario, recorder: recorder) { index, event, runtime in
            if case .calibrate(let step) = event { calibration = calibration.adjusted(byPerMille: step) }
            let ticks = recorder.ticks[ticksBefore...]
            ticksBefore = recorder.ticks.count
            let judged = ticks.last { $0.annotations.admission != nil }
            let measured = judged.flatMap { $0.annotations.admission == .measured ? $0.entry : nil }
            result.outcomes.append(judged?.annotations.admission?.rawValue ?? "-")

            result.readouts.append(runtime.readout)

            let (state, filter) = (runtime.state, runtime.filterState)
            let decisions: [String] = [
                state.sessionState.rawValue, measured?.verdict.rawValue ?? "-",
                measured?.sampleIsNew.map { String($0) } ?? "-",
                measured?.previousTimestampMillis.map { String($0) } ?? "-",
                filter.machineState.rawValue, String(filter.movingStreak), String(filter.stationaryStreak),
                FNV1a.fingerprint(filter.anchor), FNV1a.fingerprint(filter.stationaryCenter),
            ]
            trail.add(([decisions[0], decisions[1]] + decisions[4...]).joined(separator: "|"))
            let display = TripDisplay(runtime.readout, calibration: calibration)
            // Un gain hors d'une position mesurée serait une faute : il ferait diverger le total.
            let gain = ticks.reduce(0) { $0 + $1.entry.deltaTotalMeters }
            result.rows.append(TraceRow(
                event: index, totalMeters: state.totalDistanceMeters, partialMeters: state.partialDistanceMeters,
                deltaMeters: gain, verdict: decisions[1],
                exact: decisions + [
                    display.partialText, display.totalText, "-", "-", "-",
                    display.sessionText, display.sessionActionText, display.calibrationText ?? "-", trail.text,
                ]
            ))
        }
        return result
    }

    /// Rejoue un scénario, puis arrête la session.
    public static func record(_ scenario: Scenario, with recorder: any SessionRecorder) {
        var last: TripRuntime?
        play(scenario, recorder: recorder) { _, _, runtime in last = runtime }
        if let last, last.state.sessionState != .stopped { last.perform(.stop) }
    }

    private static func play(
        _ scenario: Scenario, recorder: any SessionRecorder, after: (Int, Scenario.Event, TripRuntime) -> Void
    ) {
        let first = scenario.events.lazy.compactMap { event -> Int64? in
            switch event {
            case .sample(_, _, let arrival), .silence(_, let arrival): arrival
            default: nil
            }
        }.first ?? 0
        // Une seconde s'écoule entre START et la première position.
        let clock = ScriptedClock(wallMillis: first - 1000)
        let runtime = TripRuntime(store: MemoryStore(), recorder: recorder, clock: clock)
        for (index, event) in scenario.events.enumerated() {
            switch event {
            case .command(let command): runtime.perform(command)
            case .calibrate: break
            case .setClock(let millis): clock.wallMillis += millis
            case .sample(let sample, _, let arrival):
                elapse(to: arrival, clock, runtime)
                runtime.receive(fix(from: sample))
            case .silence(_, let arrival): elapse(to: arrival, clock, runtime)
            }
            after(index, event, runtime)
        }
    }

    private static func elapse(to arrival: Int64, _ clock: ScriptedClock, _ runtime: TripRuntime) {
        while arrival - clock.wallMillis > 1000 {
            clock.advance(byMillis: 1000)
            runtime.heartbeat()
        }
        clock.advance(byMillis: max(0, arrival - clock.wallMillis))
    }

    private static func fix(from sample: LocationSample) -> RawLocationFix {
        RawLocationFix(
            latitude: sample.point.latitude,
            longitude: sample.point.longitude,
            timestampMillis: sample.point.timestampMillis ?? 0,
            horizontalAccuracy: sample.accuracyMeters ?? -1,
            speed: sample.speedMetersPerSecond ?? -1,
            speedAccuracy: sample.speedMetersPerSecond == nil ? -1 : 0.5
        )
    }
}

/// Décisions attendues, écrites d'après le contrat par `oracle_application.py`.
public struct ExpectedDecisions: Sendable {
    public let outcomes: [String]
    public let resets: [String]

    public init(contentsOf url: URL) throws {
        let rows = try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map { $0.split(separator: "\t").map(String.init) }
        guard rows.allSatisfy({ $0.count == 2 }) else {
            throw ConformanceError(description: "\(url.lastPathComponent) : décisions illisibles")
        }
        outcomes = rows.map { $0[0] }
        resets = rows.map { $0[1] }
    }
}

/// Compare l'application iOS à ce que calcule le moteur Android quand on ne lui transmet
/// que ce que le contrat d'acquisition iOS autorise. Aucune cause n'est demandée à
/// l'application : décisions et états attendus viennent d'ailleurs.
public struct ApplicationComparison: Sendable {
    public let trace: EngineComparison
    /// Nombre de positions par sort, et de ruptures par motif.
    public let interventions: [String: Int]
    public let divergences: [String]

    public init(scenario: Scenario, decisions: ExpectedDecisions, golden: GoldenTrace) {
        let result = ApplicationReplay.run(scenario)
        trace = EngineComparison(scenario: scenario, golden: golden, rows: result.rows)
        var divergences = trace.divergences
        if decisions.outcomes.count != result.outcomes.count {
            divergences.append("\(decisions.outcomes.count) décisions attendues, \(result.outcomes.count) événements")
        }
        for (index, (ours, wanted)) in zip(result.outcomes, decisions.outcomes).enumerated() where ours != wanted {
            divergences.append("événement \(index), admission : iOS « \(ours) », attendu « \(wanted) »")
        }
        self.divergences = divergences
        interventions = (decisions.outcomes + decisions.resets)
            .filter { !["-", "MEASURED", "SESSION_START"].contains($0) }
            .reduce(into: [:]) { $0[$1, default: 0] += 1 }
    }
}
