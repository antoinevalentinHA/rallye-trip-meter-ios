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
        #expect(report.failures == [])
        #expect(report.markdown(platform: "test").contains("**Résultat : conforme**"))
        let exercised = Set(report.engine.flatMap { $0.verdicts.keys })
        #expect(exercised.isSuperset(of: SampleVerdict.allCases.map(\.rawValue)))
    }

    static let reference = "corpus_real_urbain_voiture_20260612_142640"

    /// Copie la référence en altérant une colonne d'une ligne où un segment est accepté.
    func altered(_ directory: String, column: Int, with change: (String) -> String) throws -> GoldenTrace {
        let file = conformanceRoot.appendingPathComponent("\(directory)/\(Self.reference).tsv")
        var lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init)
        let target = try #require(lines.firstIndex { $0.contains("ACCEPTED_SEGMENT") }) + 40
        var fields = lines[target].split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        fields[column] = change(fields[column])
        lines[target] = fields.joined(separator: "\t")
        let url = try temporaryDirectory().appendingPathComponent("\(Self.reference).tsv")
        try Data(lines.joined(separator: "\n").utf8).write(to: url)
        return try GoldenTrace(contentsOf: url)
    }

    func scenario(_ name: String = Self.reference) throws -> Scenario {
        try Scenario(contentsOf: conformanceRoot.appendingPathComponent("scenarios/\(name).tsv"))
    }

    func decisions(_ change: (String) -> String = { $0 }) throws -> ExpectedDecisions {
        let text = try String(contentsOf: conformanceRoot.appendingPathComponent("application/\(Self.reference).tsv"), encoding: .utf8)
        let url = try temporaryDirectory().appendingPathComponent("d.tsv")
        try Data(change(text).utf8).write(to: url)
        return try ExpectedDecisions(contentsOf: url)
    }

    /// Divergences du moteur seul et de l'application pour une même altération.
    func divergences(altering column: Int, with change: (String) -> String) throws -> [Int] {
        let engine = EngineComparison(scenario: try scenario(), golden: try altered("golden", column: column, with: change))
        let application = ApplicationComparison(
            scenario: try scenario(), decisions: try decisions(),
            golden: try altered("golden-application", column: column, with: change)
        )
        return [engine.divergences.count, application.divergences.count]
    }

    @Test("Le banc détecte l'altération d'une seule colonne d'une seule ligne", arguments: [1, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 21])
    func benchDetectsAnyAlteredDecision(column: Int) throws {
        #expect(try divergences(altering: column) { $0 } == [0, 0])
        #expect(try divergences(altering: column) { $0 + "x" } == [1, 1])
    }

    @Test("Le banc détecte un écart d'un milliardième de mètre", arguments: [2, 3, 4])
    func benchDetectsTinyDistanceDrift(column: Int) throws {
        #expect(try divergences(altering: column) { String(Double($0)! + 1e-9) } == [1, 1])
    }

    @Test("Le banc détecte une position jugée autrement que prévu, ou une décision manquante")
    func benchDetectsAdmissionChange() throws {
        let golden = try GoldenTrace(contentsOf: conformanceRoot.appendingPathComponent("golden-application/\(Self.reference).tsv"))
        func count(_ change: (String) -> String) throws -> Int {
            ApplicationComparison(scenario: try scenario(), decisions: try decisions(change), golden: golden).divergences.count
        }
        #expect(try count { $0 } == 0)
        #expect(try count { $0.replacingOccurrences(of: "DUPLICATE", with: "MEASURED") } == 1)
        #expect(try count { String($0.dropLast("MEASURED\t-\n".count)) } == 1)
    }

    @Test("Le banc détecte un nombre ou un journal altéré, et une référence vidée", arguments: ["numbers.txt", "codec.txt"])
    func benchDetectsFormatChange(table: String) throws {
        let root = try temporaryDirectory()
        try FileManager.default.createDirectory(at: root.appendingPathComponent("golden"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("corpus"), withDestinationURL: conformanceRoot.appendingPathComponent("corpus")
        )
        func divergences(_ change: (inout [String]) -> Void) throws -> Int {
            for name in ["numbers.txt", "codec.txt"] {
                let text = try String(contentsOf: conformanceRoot.appendingPathComponent("golden/\(name)"), encoding: .utf8)
                var lines = text.split(separator: "\n").map(String.init)
                if name == table { change(&lines) }
                try Data(lines.joined(separator: "\n").utf8).write(to: root.appendingPathComponent("golden/\(name)"))
            }
            return try FormatComparison(root: root).divergences.count
        }
        #expect(try divergences { _ in } == 0)
        #expect(try divergences { $0[$0.count - 1] += "0" } == 1)
        #expect(try divergences { $0.removeLast() } == 1)
        #expect(try divergences { $0 = [] } == 1)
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

    func applicationTotal(_ name: String) throws -> Double {
        let scenario = try Scenario(contentsOf: conformanceRoot.appendingPathComponent("scenarios/\(name).tsv"))
        return try #require(ApplicationReplay.run(scenario).rows.last).totalMeters
    }

    enum Noise: String, CaseIterable { case white3, white8, drift3, drift8 }

    /// Part des arrêts de 600 s qui comptent plus de 5 m, sur 300 tirages, et distance
    /// médiane de ceux-là. Un seul tirage ne prouve rien : à 8 m de bruit, certains passent
    /// et d'autres comptent des kilomètres.
    func failures(_ noise: Noise, speed: (inout SeededGenerator) -> Double?) -> (rate: Double, median: Double) {
        let sigma = noise == .white3 || noise == .drift3 ? 3.0 : 8.0
        let memory = noise == .drift3 || noise == .drift8 ? 0.9 : 0.0
        let innovation = sigma * (1 - memory * memory).squareRoot()
        let totals = (0..<300).map { seed in
            var generator = SeededGenerator(UInt64(seed))
            var state = TripState(sessionState: .running)
            var memoryState = FilterState()
            var (east, north) = (generator.gaussian() * sigma, generator.gaussian() * sigma)
            for second in 0..<600 {
                let outcome = MeasurementPipeline().process(
                    sample: sample(
                        north: north, east: east, second: Double(second),
                        accuracy: .random(in: 5...15, using: &generator), speed: speed(&generator)
                    ),
                    gpsStatus: .fixed, state: state, filterState: memoryState
                )
                (state, memoryState) = (outcome.state, outcome.filterState)
                east = memory * east + generator.gaussian() * innovation
                north = memory * north + generator.gaussian() * innovation
            }
            return state.totalDistanceMeters
        }
        let counted = totals.filter { $0 > 5 }.sorted()
        return (Double(counted.count) / 300, counted.isEmpty ? 0 : counted[counted.count / 2])
    }

    @Test("T1 : à l'arrêt et vitesse nulle, aucun bruit ne compte", arguments: Noise.allCases)
    func stationaryNoise(noise: Noise) { #expect(failures(noise) { _ in 0 }.rate == 0) }

    @Test("T1 bis, T2 : sans vitesse ou avec une vitesse parasite, un bruit de 8 m compte à l'arrêt (limite connue)", arguments: zip(
        Noise.allCases, [0.0...0.0, 0.25...0.40, 0.0...0.05, 0.95...1.0]
    ))
    func stationaryNoiseWithoutReliableSpeed(noise: Noise, rate: ClosedRange<Double>) {
        // La spécification attend 0 partout. Taux repris dans docs/conformite/batterie_t1_t10.md.
        let missing = failures(noise) { _ in nil }
        let spurious = failures(noise) { .random(in: 0.5...1.5, using: &$0) }
        print("BRUIT", noise, "sans vitesse", missing, "parasite", spurious)
        #expect(rate.contains(missing.rate) && rate.contains(spurious.rate))
    }

    @Test("T3 : une excursion de 10 m aller-retour ne compte rien")
    func excursion() throws { #expect(try total("t03_excursion_retour") == 0) }

    @Test("T4 : à 1,5 m/s la distance est exacte ; à 1 m/s le plancher de 1,4 m la perd (limite connue)")
    func slowWalk() throws {
        #expect(abs(try total("t04_marche_1_5mps") - 450) < 0.01)
        // La spécification attendait [294 ; 300] m : le moteur de référence ne l'atteint pas.
        #expect(try total("t04_marche_1mps") < 30)
    }

    @Test("T5 : dix cycles arrêt/départ, distance vraie retrouvée et rien pendant les arrêts")
    func stopAndGo() throws {
        let rows = try rows("t05_stop_and_go")
        #expect(abs(rows.last!.totalMeters - 600) < 5)
        // Chaque cycle : 30 s d'arrêt puis 20 s à 3 m/s, après la commande de départ.
        for cycle in 0..<10 {
            let stop = rows[(cycle * 50 + 2)...(cycle * 50 + 30)]
            #expect(stop.last!.totalMeters == stop.first!.totalMeters)
        }
    }

    @Test("T6 : rien pendant la convergence à vitesse nulle ; avec une vitesse parasite, le moteur compte 40 m et iOS 20 m (limite connue)")
    func degradedFirstFix() throws {
        #expect(try total("t06_premier_fix_degrade") == 0)
        #expect(abs(try total("t06_premier_fix_degrade_vitesse") - 40) < 0.01)
        #expect(abs(try applicationTotal("t06_premier_fix_degrade_vitesse") - 20) < 0.01)
    }

    @Test("T8 : une position périmée fait recompter le trajet au moteur ; l'application iOS la refuse")
    func staleSamples() throws {
        #expect(abs(try total("t08_perimes_dupliques_mouvement") - 840) < 0.01)
        #expect(abs(try applicationTotal("t08_perimes_dupliques_mouvement") - 765) < 0.01) // distance vraie
        #expect(try applicationTotal("t08_perimes_dupliques_arret") == 0)
    }

    @Test("T9 : à l'arrêt un point aberrant ne déplace pas l'ancre ; en mouvement elle avance (I-AVANCE-MOUV)")
    func outliers() throws {
        let rows = try rows("t09_outliers")
        #expect(abs(rows.last!.totalMeters - 885) < 0.01)
        let outlier = rows.count - 21
        #expect(rows[outlier].verdict == SampleVerdict.rejectedStationary.rawValue)
        #expect(rows[outlier].anchor == rows[outlier - 1].anchor)
    }

    @Test("T10 : à 0,5 Hz comme à 1 Hz ; à 2 Hz le moteur perd la marche, l'application iOS non")
    func cadence() throws {
        #expect(try total("t10_jitter_05hz") == 0)
        #expect(try total("t10_jitter_2hz") == 0)
        #expect(abs(try total("t10_marche_05hz") - 450) < 0.01)
        #expect(try total("t10_marche_2hz") < 400)
        #expect(abs(try applicationTotal("t10_marche_2hz") - 450) < 0.01)
    }
}

struct LongSessionTests {
    @Test("Dix heures à 1 Hz avec pannes : total exact au regard de la trajectoire réellement mesurable")
    func tenHours() {
        let bench = Bench()
        var generator = SeededGenerator(2026)
        bench.start()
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
