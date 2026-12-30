// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

import Foundation
import TripMeterCore

/// Exécution complète du banc et rapport Markdown.
public struct ConformanceReport: Sendable {
    public let engine: [EngineComparison]
    public let application: [ApplicationComparison]
    public let formats: FormatComparison

    /// En dessous de ces volumes, une référence a disparu : le banc ne prouve plus rien.
    static let minimumScenarios = 61, minimumApplicationScenarios = 60

    /// - Parameter root: dossier `conformance/` (scénarios, références, corpus).
    public init(root: URL) throws {
        func tables(_ directory: String) throws -> [URL] {
            try FileManager.default
                .contentsOfDirectory(at: root.appendingPathComponent(directory), includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "tsv" }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
        }
        engine = try tables("scenarios").map { url in
            EngineComparison(
                scenario: try Scenario(contentsOf: url),
                golden: try GoldenTrace(contentsOf: root.appendingPathComponent("golden/\(url.lastPathComponent)"))
            )
        }
        application = try tables("application").map { url in
            ApplicationComparison(
                scenario: try Scenario(contentsOf: root.appendingPathComponent("scenarios/\(url.lastPathComponent)")),
                decisions: try ExpectedDecisions(contentsOf: url),
                golden: try GoldenTrace(contentsOf: root.appendingPathComponent("golden-application/\(url.lastPathComponent)"))
            )
        }
        formats = try FormatComparison(root: root)
    }

    /// Vide si le banc est conforme.
    public var failures: [String] {
        var failures = engine.flatMap { item in item.divergences.prefix(5).map { "moteur, \(item.scenario) : \($0)" } }
        failures += application.flatMap { item in item.divergences.prefix(5).map { "application, \(item.trace.scenario) : \($0)" } }
        failures += formats.divergences.prefix(10)
        if engine.count < Self.minimumScenarios { failures.append("\(engine.count) scénarios sur \(Self.minimumScenarios) attendus") }
        if application.count < Self.minimumApplicationScenarios {
            failures.append("\(application.count) scénarios d'application sur \(Self.minimumApplicationScenarios) attendus")
        }
        return failures
    }

    public var isConformant: Bool { failures.isEmpty }

    public func markdown(platform: String) -> String {
        func meters(_ value: Double) -> String { value.formatted(decimals: 1) }
        func sum<T>(_ items: [T], _ value: (T) -> Int) -> Int { items.reduce(0) { $0 + value($1) } }
        let traces = engine + application.map(\.trace)
        let deviation = traces.map(\.maxDeviationMeters).max() ?? 0
        let ratio = traces.map(\.maxToleranceRatio).max() ?? 0
        var lines = [
            "# Rapport de conformité Android/iOS",
            "",
            "Généré par `tripmeter-conformance` sur \(platform). Tolérances : `docs/conformite/tolerances.md`.",
            "",
            "**Résultat : \(isConformant ? "conforme" : "NON CONFORME")**",
            "",
            "| Contrôle | Volume | Divergences |",
            "|---|---|---:|",
            "| Moteur seul | \(engine.count) scénarios, \(sum(engine) { $0.events }) événements, dont \(sum(engine) { $0.comparedRows }) avec distances et textes | \(sum(engine) { $0.divergences.count }) |",
            "| Application complète | \(application.count) scénarios, \(sum(application) { $0.trace.events }) événements, dont \(sum(application) { $0.trace.comparedRows }) avec distances et textes | \(sum(application) { $0.divergences.count }) |",
            "| Nombres écrits (JSONL, GPX, écran) | \(formats.comparedValues) valeurs | \(formats.divergences.count) |",
            "| Journaux réencodés et GPX dérivés | \(formats.comparedLogs) fichiers | inclus ci-dessus |",
            "",
            "Écart numérique maximal sur un compteur : \(deviation) m, soit \((ratio * 100).formatted(decimals: 1)) % de la tolérance au même événement.",
        ]
        if !failures.isEmpty { lines += ["", "## Divergences", ""] + failures.map { "- \($0)" } }
        lines += [
            "",
            "## 1. Moteur seul, entrées identiques",
            "",
            "Verdict, machine, compteurs d'hystérésis, ancre, centre : identité stricte à chaque événement.",
            "",
            "| Scénario | Objet | Événements | Acceptés | Total (m) | Écart max (m) |",
            "|---|---|---:|---:|---:|---:|",
        ]
        for item in engine {
            let accepted = item.verdicts[SampleVerdict.acceptedSegment.rawValue] ?? 0
            lines.append("| \(item.scenario) | \(item.purpose) | \(item.events) | \(accepted) | \(meters(item.expectedTotalMeters)) | \(item.maxDeviationMeters) |")
        }
        let verdicts = engine.reduce(into: [String: Int]()) { $0.merge($1.verdicts, uniquingKeysWith: +) }
        lines += ["", "Verdicts exercés : " + SampleVerdict.allCases.map { "`\($0.rawValue)` \(verdicts[$0.rawValue] ?? 0)" }.joined(separator: ", ") + ".", ""]
        lines += [
            "## 2. Application complète",
            "",
            "Même scénario, avec les règles d'acquisition iOS. La référence est calculée par le moteur Android à partir des seules positions que le contrat d'acquisition laisse passer (`oracle_application.py`). La colonne « Android » rappelle le total du moteur seul : l'écart entre les deux est l'effet voulu de ces règles.",
            "",
            "| Scénario | Android (m) | iOS (m) | Écart voulu (m) | Positions non mesurées et ruptures |",
            "|---|---:|---:|---:|---|",
        ]
        let android = Dictionary(uniqueKeysWithValues: engine.map { ($0.scenario, $0.expectedTotalMeters) })
        for item in application {
            let (theirs, ours) = (android[item.trace.scenario] ?? .nan, item.trace.expectedTotalMeters)
            let details = item.interventions.sorted { $0.key < $1.key }.map { "\($0.key) ×\($0.value)" }.joined(separator: ", ")
            lines.append("| \(item.trace.scenario) | \(meters(theirs)) | \(meters(ours)) | \(meters(ours - theirs)) | \(details.isEmpty ? "aucune" : details) |")
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

extension Double {
    func formatted(decimals: Int) -> String {
        let text = DecimalNotation.fixed(self, decimals: decimals)
        return text == "-0.0" ? "0.0" : text
    }
}
