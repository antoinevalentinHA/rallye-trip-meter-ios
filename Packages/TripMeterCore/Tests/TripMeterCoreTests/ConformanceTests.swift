// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

import ConformanceKit
import Foundation
import Testing
@testable import TripMeterCore

/// Banc interplateforme, et preuve que le banc sait échouer.
struct ConformanceTests {
    @Test("Moteur, application et formats conformes à la référence Android")
    func fullBench() throws {
        let report = try ConformanceReport(root: conformanceRoot)
        #expect(report.isConformant, "\(report.markdown(platform: "test"))")
        #expect(report.engine.count >= 50)
        let exercised = Set(report.engine.flatMap { $0.verdicts.keys })
        #expect(exercised.isSuperset(of: SampleVerdict.allCases.map(\.rawValue)))
    }

    static let reference = "corpus_real_urbain_voiture_20260612_142640"

    /// Altère une colonne d'une ligne de la référence.
    func comparison(altering column: Int, with change: (String) -> String) throws -> EngineComparison {
        let scenario = try Scenario(contentsOf: conformanceRoot.appendingPathComponent("scenarios/\(Self.reference).tsv"))
        let text = try String(contentsOf: conformanceRoot.appendingPathComponent("golden/\(Self.reference).tsv"), encoding: .utf8)
        var lines = text.split(separator: "\n").map(String.init)
        let target = try #require(lines.firstIndex { $0.contains("ACCEPTED_SEGMENT") }) + 40
        var fields = lines[target].split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        fields[column] = change(fields[column])
        lines[target] = fields.joined(separator: "\t")
        let url = try temporaryDirectory().appendingPathComponent("\(Self.reference).tsv")
        try Data(lines.joined(separator: "\n").utf8).write(to: url)
        return EngineComparison(scenario: scenario, golden: try GoldenTrace(contentsOf: url))
    }

    @Test("Le banc détecte l'altération d'une seule colonne d'une seule ligne", arguments: [1, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 21])
    func benchDetectsAnyAlteredDecision(column: Int) throws {
        #expect(try comparison(altering: column) { $0 }.divergences.isEmpty)
        #expect(try comparison(altering: column) { $0 + "x" }.divergences.count == 1)
    }

    @Test("Le banc détecte un écart d'un milliardième de mètre", arguments: [2, 3, 4])
    func benchDetectsTinyDistanceDrift(column: Int) throws {
        let result = try comparison(altering: column) { String(Double($0)! + 1e-9) }
        #expect(result.divergences.count == 1)
    }

    @Test("Le banc détecte une référence tronquée")
    func benchDetectsMissingRows() throws {
        let scenario = try Scenario(contentsOf: conformanceRoot.appendingPathComponent("scenarios/seuils.tsv"))
        let other = try GoldenTrace(contentsOf: conformanceRoot.appendingPathComponent("golden/\(Self.reference).tsv"))
        #expect(!EngineComparison(scenario: scenario, golden: other).divergences.isEmpty)
    }
}

/// Bandes de non-régression du dépôt Android (`LowSpeedRegressionReplayTest` et
/// `RealLogReplayTest`), et reprises à chaud des captures réelles.
struct CorpusTests {
    func document(_ name: String) throws -> TickLogDocument {
        let document = TickLogDocument(parsing: try String(contentsOf: conformanceRoot.appendingPathComponent("corpus/\(name).jsonl"), encoding: .utf8))
        #expect(document.malformedLines.isEmpty && !document.entries.isEmpty)
        return document
    }

    func replay(_ entries: some Sequence<TickLogEntry>, _ state: inout TripState, _ memory: inout FilterState) {
        for entry in entries {
            let outcome = MeasurementPipeline().process(
                sample: sample(from: entry), gpsStatus: entry.gpsStatus, state: state, filterState: memory
            )
            state = outcome.state
            memory = outcome.filterState
        }
    }

    func sample(from entry: TickLogEntry) -> LocationSample? {
        guard let latitude = entry.latitude, let longitude = entry.longitude else { return nil }
        return LocationSample(
            point: GeoPoint(latitude: latitude, longitude: longitude, timestampMillis: entry.sampleTimestampMillis),
            accuracyMeters: entry.accuracyMeters, speedMetersPerSecond: entry.speedMetersPerSecond
        )
    }

    @Test("Arrêts : zéro exact ; trajets : dans la bande Android", arguments: [
        ("sample_canape_synthetique", 0.0...0.0),
        ("real_canape_20260611", 0.0...0.0),
        ("real_canape_20260611_2351", 0.0...0.0),
        ("real_route_voiture_20260612_odom_6_80km", 6_630.0...6_800.0),
        ("real_urbain_voiture_20260612_odom_8_20km_p4_2", 7_954.0...8_200.0),
        ("real_marche_lente_20260613_ref_533m_p4_2", 240.0.nextUp...533.0),
    ])
    func regressionBands(name: String, band: ClosedRange<Double>) throws {
        var state = TripState(sessionState: .running)
        var memory = FilterState()
        replay(try document(name).entries, &state, &memory)
        #expect(band.contains(state.totalDistanceMeters), "\(state.totalDistanceMeters)")
    }

    @Test("Sortie du 2026-06-16 rejouée avec sa pause : total enregistré par le téléphone Android")
    func pausedOutingMatchesRecordedTotal() throws {
        var state = TripState(sessionState: .running)
        var memory = FilterState()
        for segment in ["seg1", "seg2"] {
            let entries = try document("real_urbain_voiture_20260616_ref_7_8km_\(segment)").entries
            replay(entries, &state, &memory)
            #expect(abs(state.totalDistanceMeters - entries.last!.totalMeters) < 1e-8)
        }
        #expect(abs(state.totalDistanceMeters - 7_706.375678299286) < 1e-8)
    }

    @Test("Captures démarrées en mouvement : total enregistré retrouvé", arguments: [
        ("real_marche_lente_20260615_ref_784m", 799.8934019340321),
        ("real_urbain_voiture_20260615_ref_7_8km", 7_742.979098937874),
    ])
    func hotReplayMatchesRecordedTotal(name: String, recorded: Double) throws {
        let entries = try document(name).entries
        let first = sample(from: entries[0])
        var state = TripState(sessionState: .running, totalDistanceMeters: entries[0].totalMeters)
        var memory = FilterState(anchor: first, machineState: .moving, stationaryCenter: first)
        replay(entries.dropFirst(), &state, &memory)
        #expect(abs(state.totalDistanceMeters - recorded) < 1e-8)
    }
}

/// Batterie T1 à T10 spécifiée le 2026-06-15 côté Android et jamais implémentée là-bas.
/// Acceptation reprise du document quand le moteur la satisfait ; sinon l'écart est
/// écrit dans le test et dans `docs/conformite/batterie_t1_t10.md`.
struct SpecificationBatteryTests {
    func rows(_ name: String) throws -> [TraceRow] {
        EngineReplay.run(try Scenario(contentsOf: conformanceRoot.appendingPathComponent("scenarios/\(name).tsv")))
    }

    func total(_ name: String) throws -> Double { try #require(rows(name).last).totalMeters }

    @Test("T1, T2 : bruit à l'arrêt, avec ou sans vitesse parasite, total ≤ 5 m", arguments: [
        "t01_jitter_sigma3", "t01_jitter_sigma8", "t01_jitter_sans_vitesse",
        "t02_vitesses_parasites_sigma3", "t02_vitesses_parasites_sigma8",
    ])
    func stationaryNoise(name: String) throws { #expect(try total(name) <= 5) }

    @Test("T3 : une excursion de 10 m aller-retour ne compte rien")
    func excursion() throws { #expect(try total("t03_excursion_retour") == 0) }

    @Test("T4 : à 1,5 m/s la distance est exacte ; à 1 m/s le plancher de 1,4 m la perd (limite connue)")
    func slowWalk() throws {
        #expect(abs(try total("t04_marche_1_5mps") - 450) < 0.01)
        // La spécification attendait [294 ; 300] m : le moteur de référence ne l'atteint pas.
        #expect(try total("t04_marche_1mps") < 30)
    }

    @Test("T5 : dix cycles arrêt/départ, distance vraie retrouvée et rien pendant les arrêts")
    func stopAndGo() throws { #expect(abs(try total("t05_stop_and_go") - 600) < 5) }

    @Test("T6 : aucun crédit pendant la convergence du premier fix")
    func degradedFirstFix() throws { #expect(try total("t06_premier_fix_degrade") == 0) }

    @Test("T9 : à l'arrêt un point aberrant ne déplace pas l'ancre ; en mouvement elle avance (I-AVANCE-MOUV)")
    func outliers() throws {
        let rows = try rows("t09_outliers")
        #expect(abs(rows.last!.totalMeters - 885) < 0.01)
        let outlier = rows.count - 21
        #expect(rows[outlier].verdict == SampleVerdict.rejectedStationary.rawValue)
        #expect(rows[outlier].anchor == rows[outlier - 1].anchor)
    }

    @Test("T10 : à 0,5 Hz comme à 1 Hz ; à 2 Hz la marche passe sous le plancher par segment (limite connue)")
    func cadence() throws {
        #expect(try total("t10_jitter_05hz") == 0)
        #expect(try total("t10_jitter_2hz") == 0)
        #expect(abs(try total("t10_marche_05hz") - 450) < 0.01)
        #expect(try total("t10_marche_2hz") < 400)
    }
}

struct LongSessionTests {
    @Test("Dix heures à 1 Hz avec pannes : total exact au regard de la trajectoire réellement mesurable")
    func tenHours() {
        let bench = Bench()
        var generator = SeededGenerator(2026)
        bench.runtime.perform(.sessionAction)
        bench.fix(speed: 0)
        var expected = 0.0
        var previous = 0.0
        while bench.clock.monotonicMillis < 36_000_000 {
            let speed = Double.random(in: 4...40, using: &generator)
            let seconds = Int.random(in: 20...120, using: &generator)
            bench.drive(seconds: seconds, speed: speed)
            expected += speed * Double(seconds)
            bench.stand(seconds: Int.random(in: 10...60, using: &generator))
            if Int.random(in: 0..<10, using: &generator) == 0 { // tunnel : non mesurable
                bench.tick(Int.random(in: 15...90, using: &generator))
                bench.north += 800
                bench.fix(speed: 0)
            }
            #expect(bench.total >= previous)
            previous = bench.total
        }
        #expect(expected > 300_000)
        #expect(abs(bench.total - expected) < 0.01)
        #expect(abs(bench.partial - bench.total) < 1e-6)
    }
}
