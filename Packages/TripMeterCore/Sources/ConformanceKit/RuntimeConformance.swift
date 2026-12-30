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

    public init() {}

    public func begin(startedAtMillis: Int64) {
        if !isOpen { openCount += 1 }
        isOpen = true
    }

    public func record(_ entry: TickLogEntry, annotations: TickLogAnnotations) { ticks.append((entry, annotations)) }
    public func flush() {}
    public func finish() { isOpen = false }
}

/// Écarts entre l'application iOS complète et Android sur les mêmes positions.
///
/// L'application iOS applique des règles contractuelles absentes du code Android. Elle
/// doit donc parfois différer, mais seulement à cause d'elles. Chaque écart est rattaché
/// à la décision iOS qui l'a ouvert ; il se referme quand les deux filtres retrouvent le
/// même état. Un écart sans cause est un échec.
public struct RuntimeComparison: Sendable {
    public struct Episode: Sendable {
        public var cause: String
        public var firstEvent: Int
        public var events = 0
        /// Distance créditée par iOS moins distance créditée par Android.
        public var differenceMeters = 0.0
    }

    public let scenario: String
    public let androidMeters: Double
    public let iosMeters: Double
    public let episodes: [Episode]
    public let unexplained: [String]

    public init(scenario: Scenario, golden: GoldenTrace) {
        let clock = ScriptedClock()
        let recorder = MemoryRecorder()
        let runtime = TripRuntime(store: MemoryStore(), recorder: recorder, clock: clock)
        var episodes: [Episode] = []
        var unexplained: [String] = []
        var isOpen = false
        var android = 0.0
        var ios = 0.0
        let arrivals = scenario.events.lazy.compactMap { event -> Int64? in
            switch event {
            case .sample(_, _, let arrival), .silence(_, let arrival): arrival
            default: nil
            }
        }
        clock.wallMillis = arrivals.first ?? clock.wallMillis

        for (event, reference) in zip(scenario.events, golden.rows) {
            let ticksBefore = recorder.ticks.count
            var gain = 0.0
            switch event {
            case .command(let command): runtime.perform(command)
            case .calibrate: break
            case .sample(let sample, _, let arrival):
                Self.elapse(to: arrival, clock, runtime)
                runtime.receive(Self.fix(from: sample))
            case .silence(_, let arrival):
                Self.elapse(to: arrival, clock, runtime)
            }
            let ticks = recorder.ticks[ticksBefore...]
            gain = ticks.reduce(0) { $0 + $1.entry.deltaTotalMeters }
            ios += gain
            android += reference.deltaMeters ?? 0

            let cause = Self.cause(ticks, session: runtime.state.sessionState, event: event)
            let sameFilter = Self.filterFields(runtime.filterState) == reference.filterFields
            let tolerance = 0x1p-48 * abs(gain) + reference.totalMeters.ulp + runtime.state.totalDistanceMeters.ulp
            let sameGain = abs(gain - (reference.deltaMeters ?? 0)) <= tolerance

            if !sameFilter || !sameGain {
                if !isOpen {
                    if let cause {
                        episodes.append(Episode(cause: cause, firstEvent: reference.event))
                        isOpen = true
                    } else {
                        unexplained.append("événement \(reference.event) : iOS +\(gain) m, Android +\(reference.deltaMeters ?? 0) m")
                    }
                }
                if isOpen {
                    episodes[episodes.count - 1].events += 1
                    episodes[episodes.count - 1].differenceMeters += gain - (reference.deltaMeters ?? 0)
                }
            }
            if sameFilter { isOpen = false }
        }
        self.scenario = scenario.name
        androidMeters = android
        iosMeters = ios
        self.episodes = episodes
        self.unexplained = unexplained
    }

    /// Rejoue un scénario dans l'application complète, puis arrête la session.
    public static func replay(_ scenario: Scenario, recorder: any SessionRecorder) {
        let clock = ScriptedClock()
        let runtime = TripRuntime(store: MemoryStore(), recorder: recorder, clock: clock)
        for event in scenario.events {
            switch event {
            case .command(let command): runtime.perform(command)
            case .calibrate: break
            case .sample(let sample, _, let arrival):
                if clock.monotonicMillis == 0 { clock.wallMillis = arrival - 1 }
                elapse(to: arrival, clock, runtime)
                runtime.receive(fix(from: sample))
            case .silence(_, let arrival): elapse(to: arrival, clock, runtime)
            }
        }
        if runtime.state.sessionState != .stopped { runtime.perform(.stop) }
    }

    private static func elapse(to arrival: Int64, _ clock: ScriptedClock, _ runtime: TripRuntime) {
        while arrival - clock.wallMillis > 1000 {
            clock.advance(byMillis: 1000)
            runtime.heartbeat()
        }
        clock.advance(byMillis: max(0, arrival - clock.wallMillis))
    }

    static func fix(from sample: LocationSample) -> RawLocationFix {
        RawLocationFix(
            latitude: sample.point.latitude,
            longitude: sample.point.longitude,
            timestampMillis: sample.point.timestampMillis ?? 0,
            horizontalAccuracy: sample.accuracyMeters ?? -1,
            speed: sample.speedMetersPerSecond ?? -1,
            speedAccuracy: sample.speedMetersPerSecond == nil ? -1 : 0.5
        )
    }

    private static func filterFields(_ state: FilterState) -> [String] {
        [
            state.machineState.rawValue, String(state.movingStreak), String(state.stationaryStreak),
            FNV1a.fingerprint(state.anchor), FNV1a.fingerprint(state.stationaryCenter),
        ]
    }

    private static func cause(
        _ ticks: ArraySlice<(entry: TickLogEntry, annotations: TickLogAnnotations)>,
        session: SessionState,
        event: Scenario.Event
    ) -> String? {
        if case .command(let command) = event, command != .resetTotal {
            switch command {
            case .sessionAction, .stop: return "transition de session"
            case .newRun: return "NEW_RUN"
            default: break
            }
        }
        if session != .running { return "hors session active" }
        for tick in ticks.reversed() {
            if let refusal = tick.annotations.refusal { return refusal.rawValue }
            if let reset = tick.annotations.referenceReset { return reset.rawValue }
            if tick.entry.verdict == .ignoredDuplicate { return "relecture du même fix" }
        }
        return nil
    }
}
