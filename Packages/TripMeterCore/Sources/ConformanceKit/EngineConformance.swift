// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

import Foundation
import TripMeterCore

/// État observable après un événement. Mêmes colonnes que `Harness.kt`.
public struct TraceRow: Sendable {
    public var event: Int
    public var totalMeters: Double
    public var partialMeters: Double
    public var deltaMeters: Double?
    public var verdict: String
    /// Toutes les colonnes soumises à l'identité stricte, avec leur nom.
    public var exact: [String]

    static let exactNames = [
        "session", "verdict", "nouveau", "ancre précédente", "machine", "compteur mouvement",
        "compteur arrêt", "ancre", "centre", "texte partiel", "texte total", "texte vitesse",
        "texte précision", "texte GPS", "texte session", "texte commande", "texte calibration",
        "empreinte cumulée",
    ]

    public var anchor: String { exact[7] }
}

/// Trace de référence écrite par le moteur Android d'origine.
public struct GoldenTrace: Sendable {
    public let rows: [TraceRow]

    public init(contentsOf url: URL) throws {
        rows = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
            .filter { !$0.hasPrefix("#") }
            .map { line -> TraceRow in
                let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
                guard f.count == 22, let event = Int(f[0]), let total = Double(f[2]), let partial = Double(f[3]) else {
                    throw ConformanceError(description: "\(url.lastPathComponent) : ligne de référence illisible")
                }
                let exact: [String] = [f[1]] + Array(f[5...12]) + Array(f[13...21])
                return TraceRow(
                    event: event, totalMeters: total, partialMeters: partial, deltaMeters: Double(f[4]),
                    verdict: f[5], exact: exact
                )
            }
    }
}

/// Rejeu par le moteur iOS seul : `TripController` et `MeasurementPipeline`, sans la
/// couche d'acquisition. C'est l'équivalent exact de `TripRuntime.onEvent` d'Android.
public enum EngineReplay {
    public static func run(_ scenario: Scenario) -> [TraceRow] {
        let pipeline = MeasurementPipeline()
        var state = TripState()
        var filter = FilterState()
        var calibration = CalibrationCoefficient.neutral
        var trail = FNV1a()

        return scenario.events.enumerated().map { index, event in
            var outcome: MeasurementPipeline.Outcome?
            switch event {
            case .sample(let sample, let status, _):
                outcome = pipeline.process(sample: sample, gpsStatus: status, state: state, filterState: filter)
            case .silence(let status, _):
                outcome = pipeline.process(sample: nil, gpsStatus: status, state: state, filterState: filter)
            case .command(let command): state = TripController.apply(command, to: state)
            case .calibrate(let step): calibration = calibration.adjusted(byPerMille: step)
            case .setClock: break
            }
            if let outcome {
                state = outcome.state
                filter = outcome.filterState
            }
            let verdict = outcome?.verdict.rawValue ?? "-"
            let anchor = FNV1a.fingerprint(filter.anchor)
            let center = FNV1a.fingerprint(filter.stationaryCenter)
            let machine = filter.machineState.rawValue
            trail.add([
                state.sessionState.rawValue, verdict, machine, String(filter.movingStreak),
                String(filter.stationaryStreak), anchor, center,
            ].joined(separator: "|"))

            let decisions: [String] = [
                state.sessionState.rawValue, verdict,
                outcome?.sampleIsNew.map(String.init) ?? "-",
                outcome?.previousAnchor?.point.timestampMillis.map { String($0) } ?? "-",
                machine, String(filter.movingStreak), String(filter.stationaryStreak), anchor, center,
            ]
            return TraceRow(
                event: index,
                totalMeters: state.totalDistanceMeters,
                partialMeters: state.partialDistanceMeters,
                deltaMeters: outcome?.deltaTotalMeters,
                verdict: verdict,
                exact: decisions + displayTexts(state, calibration) + [trail.text]
            )
        }
    }

    /// Android affiche directement l'état du moteur ; on reproduit ici sa projection
    /// à trois statuts avec les fonctions de texte de l'application iOS.
    private static func displayTexts(_ state: TripState, _ calibration: CalibrationCoefficient) -> [String] {
        let signal: GpsSignal = switch state.gpsStatus {
        case .unavailable: .unknown
        case .searching: .searching
        case .fixed: .ok(accuracyMeters: state.accuracyMeters ?? 0)
        }
        let display = TripDisplay(
            TripReadout(
                sessionState: state.sessionState,
                totalDistanceMeters: state.totalDistanceMeters,
                partialDistanceMeters: state.partialDistanceMeters,
                speedMetersPerSecond: state.speedMetersPerSecond,
                signal: signal
            ),
            calibration: calibration
        )
        return [
            display.partialText, display.totalText, display.speedText,
            state.accuracyMeters.map(TripDisplay.accuracy) ?? "-",
            display.signalText, display.sessionText, display.sessionActionText,
            display.calibrationText ?? "-",
        ]
    }
}

public struct EngineComparison: Sendable {
    public let scenario: String
    public let purpose: String
    public let events: Int
    public let comparedRows: Int
    public let verdicts: [String: Int]
    /// Dernier total de la référence.
    public let expectedTotalMeters: Double
    public let maxDeviationMeters: Double
    /// Plus grand écart rapporté à la tolérance du même événement ; doit rester ≤ 1.
    public let maxToleranceRatio: Double
    public let divergences: [String]

    /// docs/conformite/tolerances.md §2.
    static let segmentTolerance = 0x1p-48

    public init(scenario: Scenario, golden: GoldenTrace) {
        self.init(scenario: scenario, golden: golden, rows: EngineReplay.run(scenario))
    }

    init(scenario: Scenario, golden: GoldenTrace, rows: [TraceRow]) {
        var divergences: [String] = []
        var accepted = 0
        var distance = 0.0
        var peak = 0.0
        var maxDeviation = 0.0
        var maxRatio = 0.0
        var verdicts: [String: Int] = [:]
        var reference = golden.rows.makeIterator()
        var expected = reference.next()
        var compared = 0

        for row in rows {
            if !(row.totalMeters >= 0 && row.partialMeters >= 0) {
                divergences.append("événement \(row.event) : compteur négatif")
            }
            verdicts[row.verdict, default: 0] += 1
            if row.verdict == SampleVerdict.acceptedSegment.rawValue {
                accepted += 1
                distance += row.deltaMeters ?? 0
            }
            peak = max(peak, row.totalMeters, row.partialMeters)
            guard let wanted = expected, wanted.event == row.event else { continue }
            expected = reference.next()
            compared += 1

            for (name, (ours, theirs)) in zip(TraceRow.exactNames, zip(row.exact, wanted.exact)) where ours != theirs {
                divergences.append("événement \(row.event), \(name) : iOS « \(ours) », Android « \(theirs) »")
            }
            let tolerance = Self.segmentTolerance * distance + Double(accepted) * peak.ulp
            for (name, ours, theirs) in [
                ("total", row.totalMeters, wanted.totalMeters),
                ("partiel", row.partialMeters, wanted.partialMeters),
                ("incrément", row.deltaMeters ?? 0, wanted.deltaMeters ?? 0),
            ] {
                let deviation = abs(ours - theirs)
                if deviation == 0 { continue }
                maxDeviation = max(maxDeviation, deviation)
                maxRatio = max(maxRatio, tolerance > 0 ? deviation / tolerance : .infinity)
                if !(deviation <= tolerance) {
                    divergences.append("événement \(row.event), \(name) : écart \(deviation) m > \(tolerance) m")
                }
            }
        }
        if expected != nil || compared != golden.rows.count {
            divergences.append("\(golden.rows.count - compared) lignes de référence sans événement correspondant")
        }
        self.scenario = scenario.name
        purpose = scenario.purpose
        events = rows.count
        comparedRows = compared
        self.verdicts = verdicts
        expectedTotalMeters = golden.rows.last?.totalMeters ?? 0
        maxDeviationMeters = maxDeviation
        maxToleranceRatio = maxRatio
        self.divergences = divergences
    }
}
