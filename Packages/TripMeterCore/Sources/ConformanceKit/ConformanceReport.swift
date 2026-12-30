// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

import Foundation
import TripMeterCore

/// Exécution complète du banc et rapport Markdown.
public struct ConformanceReport: Sendable {
    public let engine: [EngineComparison]
    public let runtime: [RuntimeComparison]
    public let formats: FormatComparison

    /// - Parameter root: dossier `conformance/` (scénarios, références, corpus).
    public init(root: URL) throws {
        let urls = try FileManager.default
            .contentsOfDirectory(at: root.appendingPathComponent("scenarios"), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "tsv" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        var engine: [EngineComparison] = []
        var runtime: [RuntimeComparison] = []
        for url in urls {
            let scenario = try Scenario(contentsOf: url)
            let golden = try GoldenTrace(contentsOf: root.appendingPathComponent("golden/\(url.lastPathComponent)"))
            engine.append(EngineComparison(scenario: scenario, golden: golden))
            if scenario.hasTimestamps, golden.rows.count == scenario.events.count {
                runtime.append(RuntimeComparison(scenario: scenario, golden: golden))
            }
        }
        self.engine = engine
        self.runtime = runtime
        formats = try FormatComparison(root: root)
    }

    public var isConformant: Bool {
        !engine.isEmpty && engine.allSatisfy(\.divergences.isEmpty)
            && runtime.allSatisfy(\.unexplained.isEmpty) && formats.divergences.isEmpty
    }

    public func markdown(platform: String) -> String {
        func meters(_ value: Double) -> String { value.formatted(decimals: 1) }
        let events = engine.reduce(0) { $0 + $1.events }
        let engineFailures = engine.reduce(0) { $0 + $1.divergences.count }
        let runtimeFailures = runtime.reduce(0) { $0 + $1.unexplained.count }
        let deviation = engine.map(\.maxDeviationMeters).max() ?? 0
        let ratio = engine.map(\.maxToleranceRatio).max() ?? 0
        var lines = [
            "# Rapport de conformité Android/iOS",
            "",
            "Généré par `tripmeter-conformance` sur \(platform). Tolérances : `docs/conformite/tolerances.md`.",
            "",
            "**Résultat : \(isConformant ? "conforme" : "NON CONFORME")**",
            "",
            "| Contrôle | Volume | Divergences |",
            "|---|---:|---:|",
            "| Moteur seul, entrées identiques | \(engine.count) scénarios, \(events) événements | \(engineFailures) |",
            "| Application complète, écarts sans cause | \(runtime.count) scénarios | \(runtimeFailures) |",
            "| Nombres écrits (JSONL, GPX, écran) | \(formats.comparedValues) valeurs | \(formats.divergences.count) |",
            "| Journaux réencodés et GPX dérivés | \(formats.comparedLogs) fichiers | inclus ci-dessus |",
            "",
            "Écart numérique maximal sur un compteur : \(deviation) m, soit \((ratio * 100).formatted(decimals: 1)) % de la tolérance au même événement.",
            "",
            "## 1. Moteur seul",
            "",
            "Verdict, machine, compteurs d'hystérésis, ancre, centre et textes : identité stricte à chaque événement.",
            "",
            "| Scénario | Objet | Événements | Acceptés | Total Android (m) | Écart max (m) | Divergences |",
            "|---|---|---:|---:|---:|---:|---:|",
        ]
        for item in engine {
            let accepted = item.verdicts[SampleVerdict.acceptedSegment.rawValue] ?? 0
            lines.append("| \(item.scenario) | \(item.purpose) | \(item.events) | \(accepted) | \(meters(item.androidTotalMeters)) | \(item.maxDeviationMeters) | \(item.divergences.count) |")
        }
        let verdicts = engine.reduce(into: [String: Int]()) { $0.merge($1.verdicts, uniquingKeysWith: +) }
        lines += ["", "Verdicts exercés : " + SampleVerdict.allCases.map { "`\($0.rawValue)` \(verdicts[$0.rawValue] ?? 0)" }.joined(separator: ", ") + ".", ""]
        lines += [
            "## 2. Application iOS complète",
            "",
            "Mêmes positions, mais avec les règles d'acquisition des contrats, absentes du code Android. Chaque écart est rattaché à la décision iOS qui l'a ouvert.",
            "",
            "| Scénario | Android (m) | iOS (m) | Écart (m) | Causes (écart en m) |",
            "|---|---:|---:|---:|---|",
        ]
        for item in runtime {
            let causes = Dictionary(grouping: item.episodes, by: \.cause)
                .map { ($0.key, $0.value.count, $0.value.reduce(0) { $0 + $1.differenceMeters }) }
                .sorted { $0.0 < $1.0 }
                .map { "\($0.0) ×\($0.1) (\(meters($0.2)))" }
            lines.append("| \(item.scenario) | \(meters(item.androidMeters)) | \(meters(item.iosMeters)) | \(meters(item.iosMeters - item.androidMeters)) | \(causes.isEmpty ? "aucun écart" : causes.joined(separator: ", ")) |")
        }
        let failures = engine.flatMap { item in item.divergences.prefix(5).map { "\(item.scenario) : \($0)" } }
            + runtime.flatMap { item in item.unexplained.prefix(5).map { "\(item.scenario) : \($0)" } }
            + formats.divergences.prefix(10)
        if !failures.isEmpty { lines += ["", "## Divergences", ""] + failures.map { "- \($0)" } }
        return lines.joined(separator: "\n") + "\n"
    }
}

extension Double {
    func formatted(decimals: Int) -> String {
        let text = DecimalNotation.fixed(self, decimals: decimals)
        return text == "-0.0" ? "0.0" : text
    }
}
