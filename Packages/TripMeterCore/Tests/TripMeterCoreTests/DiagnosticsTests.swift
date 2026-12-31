// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

import ConformanceKit
import Foundation
import Testing
@testable import TripMeterCore

/// Contrat Observabilité JSONL v0.1 (I1 à I9, C1 à C6).
struct TickLogTests {
    let entry = TickLogEntry(
        tickElapsedMillis: 1_234, sampleTimestampMillis: epoch, sampleIsNew: true,
        latitude: 44.860134898, longitude: -0.56, accuracyMeters: 5.25, speedMetersPerSecond: 0.001,
        gpsStatus: .fixed, sessionState: .running, previousTimestampMillis: epoch - 1000,
        verdict: .acceptedSegment, deltaTotalMeters: 15.0, totalMeters: 12_345_678.9
    )

    func object(_ line: String) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
    }

    @Test("I1 à I4, C2 : JSON plat, versionné, jeu de clés stable même sans valeur")
    func shape() throws {
        let empty = TickLogEntry(
            tickElapsedMillis: 0, gpsStatus: .searching, sessionState: .running,
            verdict: .ignoredNoSample, deltaTotalMeters: 0, totalMeters: 0
        )
        let full = try object(TickLogJSONL.encode(entry: entry, annotations: TickLogAnnotations()))
        let bare = try object(TickLogJSONL.encode(entry: empty, annotations: TickLogAnnotations()))
        #expect(Set(full.keys) == Set(bare.keys))
        #expect(full.keys.count == 26)
        #expect(bare["lat"] is NSNull && bare["ios_admission"] is NSNull)
        for record in [full, bare, try object(TickLogJSONL.encode(meta: .init(commitHash: "a", device: "b", startedAtMillis: 1)))] {
            #expect(record["v"] as? Int == 1)
            #expect(["meta", "tick"].contains(record["type"] as? String))
            #expect(!record.values.contains { $0 is [Any] || $0 is [String: Any] })
        }
    }

    @Test("I7 : aller-retour sans perte ; les clés iOS ne gênent pas un lecteur Android")
    func roundTrip() throws {
        let refused = RawLocationFix(
            latitude: 44.5, longitude: -0.25, timestampMillis: epoch - 42_000,
            horizontalAccuracy: 47, speed: -1, speedAccuracy: -1
        )
        let line = try TickLogJSONL.encode(entry: entry, annotations: TickLogAnnotations(
            admission: .staleLocation, referenceReset: .timeGap, ageMillis: 42_000, unmeasured: refused
        ))
        #expect(try TickLogJSONL.decodeEntry(line) == entry)
        let record = try object(line)
        #expect(record["ios_admission"] as? String == "STALE_LOCATION")
        #expect(record["ios_reference_reset"] as? String == "TIME_GAP")
        #expect(record["ios_age_ms"] as? Int == 42_000)
        #expect(record["ios_fix_ts_ms"] as? Int64 == epoch - 42_000)
        #expect(record["ios_fix_lat"] as? Double == 44.5 && record["ios_fix_lon"] as? Double == -0.25)
        #expect(record["ios_fix_accuracy_m"] as? Double == 47 && record["ios_fix_speed_mps"] as? Double == -1)
        let meta = TickLogMeta(commitHash: "ab\"c\\d", device: "iPhone de « Léa »\n\t\u{1}🏁", startedAtMillis: epoch)
        #expect(try TickLogJSONL.decodeMeta(TickLogJSONL.encode(meta: meta)) == meta)
    }

    @Test("I5 : une valeur non finie n'est jamais écrite", arguments: [Double.nan, .infinity, -.infinity])
    func nonFinite(value: Double) {
        var broken = entry
        broken.deltaTotalMeters = value
        #expect(throws: (any Error).self) { try TickLogJSONL.encode(entry: broken) }
        // Une position invalide peut en porter : elle est journalisée sans ces valeurs.
        let invalid = RawLocationFix(
            latitude: value, longitude: value, timestampMillis: 1, horizontalAccuracy: value, speed: value, speedAccuracy: 0
        )
        #expect(throws: Never.self) {
            let line = try TickLogJSONL.encode(entry: entry, annotations: TickLogAnnotations(unmeasured: invalid))
            #expect(try object(line)["ios_fix_lat"] is NSNull)
        }
    }

    @Test("I6, I8, C1, C3 à C5 : version, énumération, type ou clé non conformes sont refusés", arguments: [
        ("\"v\":1", "\"v\":2"),
        ("ACCEPTED_SEGMENT", "ACCEPTED"),
        ("\"Fixed\"", "\"Lost\""),
        ("\"Running\"", "\"Active\""),
        ("\"total_m\":1.23456789E7", "\"total_m\":null"),
        ("\"total_m\"", "\"totalm\""),
        ("\"sample_is_new\":true", "\"sample_is_new\":1"),
        ("\"type\":\"tick\"", "\"type\":\"meta\""),
    ])
    func strictDecoding(original: String, replacement: String) throws {
        let line = try TickLogJSONL.encode(entry: entry)
        #expect(line.contains(original))
        #expect(throws: (any Error).self) {
            try TickLogJSONL.decodeEntry(line.replacingOccurrences(of: original, with: replacement))
        }
    }

    @Test("I9 : lecture tolérante, première méta gardée, toute autre ligne inexploitable comptée")
    func documentReading() throws {
        let first = TickLogJSONL.encode(meta: .init(commitHash: "un", device: "", startedAtMillis: 1))
        let second = TickLogJSONL.encode(meta: .init(commitHash: "deux", device: "", startedAtMillis: 2))
        let tick = try TickLogJSONL.encode(entry: entry)
        let document = TickLogDocument(parsing: [first, tick, "", second, "{coupé", tick, String(tick.dropLast(30))].joined(separator: "\n"))
        #expect(document.meta?.commitHash == "un")
        #expect(document.entries.count == 2)
        #expect(document.malformedLines.map(\.lineNumber) == [4, 5, 7])
    }

    @Test("I-VERDICT, observabilité : chaque position ou silence en session active donne exactement un tick motivé")
    func oneTickPerEvent() {
        let bench = Bench()
        bench.start()
        bench.drive(seconds: 10)
        #expect(bench.recorder.ticks.count == 12) // dont la seconde d'attente après START
        bench.tick(5) // GPS muet
        #expect(bench.recorder.ticks.count == 16) // la première seconde n'est pas un silence
        #expect(bench.recorder.ticks.last?.entry.verdict == .ignoredNoSample)
        bench.fix(accuracy: 99)
        #expect(bench.lastTick.annotations.admission == .accuracyTooPoor)
        #expect(bench.lastTick.annotations.unmeasured?.horizontalAccuracy == 99)
        #expect(bench.lastTick.annotations.ageMillis == 100)
        #expect(bench.lastTick.entry.latitude == nil) // hors de la trace GPX
        #expect(bench.recorder.ticks.first?.annotations.referenceReset == .sessionStart)
        let sum = bench.recorder.ticks.reduce(0) { $0 + $1.entry.deltaTotalMeters }
        #expect(abs(sum - bench.total) < 1e-9)
    }

    @Test("Interdiction ferme : aucun tick en pause, un seul journal de START à STOP")
    func pausedSessionIsNotLogged() {
        let bench = Bench()
        bench.runtime.perform(.sessionAction)
        bench.drive(seconds: 5)
        bench.runtime.perform(.sessionAction)
        let count = bench.recorder.ticks.count
        bench.drive(seconds: 20)
        #expect(bench.recorder.ticks.count == count)
        #expect(bench.recorder.isOpen)
        bench.runtime.perform(.sessionAction)
        bench.drive(seconds: 1)
        #expect(bench.recorder.ticks.last?.annotations.referenceReset == .resume)
        bench.runtime.perform(.stop)
        #expect(!bench.recorder.isOpen)
        #expect(bench.recorder.openCount == 1)
    }
}

struct TraceArchiveTests {
    func archive() throws -> SessionTraceArchive {
        let root = try temporaryDirectory()
        return SessionTraceArchive(workDirectory: root.appendingPathComponent("work"), publishedDirectory: root.appendingPathComponent("gpslogs"))
    }

    func bench(_ archive: SessionTraceArchive) -> (TripRuntime, ScriptedClock) {
        let clock = ScriptedClock(wallMillis: epoch)
        let recorder = FileSessionRecorder(archive: archive, commitHash: "test", device: "banc")
        return (TripRuntime(store: MemoryStore(), recorder: recorder, clock: clock), clock)
    }

    func drive(_ runtime: TripRuntime, _ clock: ScriptedClock, seconds: Int) {
        for second in 0..<seconds {
            clock.advance(byMillis: 1000)
            let position = point(north: Double(second) * 15)
            runtime.receive(RawLocationFix(
                latitude: position.latitude, longitude: position.longitude, timestampMillis: clock.wallMillis,
                horizontalAccuracy: 5, speed: 15, speedAccuracy: 1
            ))
        }
    }

    @Test("Interdiction ferme : aucune trace consultable tant que la session n'est pas arrêtée")
    func nothingIsPublishedBeforeStop() throws {
        let archive = try archive()
        let (runtime, clock) = bench(archive)
        runtime.perform(.sessionAction)
        drive(runtime, clock, seconds: 40)
        #expect(archive.traces().isEmpty)
        runtime.perform(.sessionAction)
        #expect(archive.traces().isEmpty)
        runtime.perform(.stop)
        #expect(archive.publish(archive.pendingLogs()) == 0)
        let trace = try #require(archive.traces().first)
        #expect(archive.track(of: trace).points.count == 40)
        #expect(archive.track(of: trace).durationMillis == 39_000)
        let log = trace.url.deletingPathExtension().appendingPathExtension("jsonl")
        let document = TickLogDocument(parsing: try String(contentsOf: log, encoding: .utf8))
        #expect(document.entries.count == 40)
        #expect(document.malformedLines.isEmpty)
        #expect(archive.files(of: trace).map(\.pathExtension) == ["gpx", "jsonl"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: archive.workDirectory.path).isEmpty)
    }

    @Test("Interdiction ferme : une session redémarrée pendant la publication n'est pas publiée")
    func newSessionIsNotPublished() throws {
        let archive = try archive()
        let (runtime, clock) = bench(archive)
        runtime.perform(.sessionAction)
        drive(runtime, clock, seconds: 5)
        runtime.perform(.stop)
        let finished = archive.pendingLogs()
        runtime.perform(.sessionAction)
        drive(runtime, clock, seconds: 40)
        #expect(archive.publish(finished) == 0)
        #expect(archive.publish(finished) == 0) // déjà publié : sans effet
        #expect(archive.traces().count == 1)
        #expect(archive.pendingLogs().count == 1)
    }

    @Test("Un journal interrompu par la mort de l'application est publié plus tard, ligne coupée comprise")
    func crashedLogIsRecovered() throws {
        let archive = try archive()
        do {
            let (runtime, clock) = bench(archive)
            runtime.perform(.sessionAction)
            drive(runtime, clock, seconds: 65) // deux lots écrits, le dernier perdu
        }
        let log = try #require(FileManager.default.contentsOfDirectory(at: archive.workDirectory, includingPropertiesForKeys: nil).first)
        let handle = try FileHandle(forWritingTo: log)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"v\":1,\"type\":\"ti".utf8))
        try handle.close()
        #expect(archive.publish(archive.pendingLogs()) == 0)
        let trace = try #require(archive.traces().first)
        #expect(archive.track(of: trace).points.count == 60)
    }

    @Test("Le journal écrit contient les décisions iOS ; pause et sauvegarde forcée le vident sur disque")
    func writtenLog() throws {
        let archive = try archive()
        let (runtime, clock) = bench(archive)
        func lines() throws -> [String] {
            let log = try #require(archive.pendingLogs().first)
            return try String(contentsOf: log, encoding: .utf8).split(separator: "\n").map(String.init)
        }
        runtime.perform(.sessionAction)
        drive(runtime, clock, seconds: 3)
        runtime.flush()
        #expect(try lines().count == 4)
        #expect(try lines()[1].contains("\"ios_admission\":\"MEASURED\",\"ios_reference_reset\":\"SESSION_START\""))
        drive(runtime, clock, seconds: 2)
        runtime.perform(.sessionAction)
        #expect(try lines().count == 6)
    }

    @Test("Traces listées par date de session, la plus récente d'abord, même publiées le même jour")
    func traceOrder() throws {
        let archive = try archive()
        try FileManager.default.createDirectory(at: archive.publishedDirectory, withIntermediateDirectories: true)
        for name in ["gpslog_20260613_080000", "gpslog_20260615_101500", "gpslog_20260614_235959_1"] {
            try Data().write(to: archive.publishedDirectory.appendingPathComponent(name + ".gpx"))
        }
        let traces = archive.traces()
        #expect(traces.map { $0.displayName.prefix(15) } == ["gpslog_20260615", "gpslog_20260614", "gpslog_20260613"])
        let day = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: traces[0].startedAt)
        #expect(day == DateComponents(year: 2026, month: 6, day: 15, hour: 10, minute: 15))
    }

    @Test("Deux sessions démarrées la même seconde donnent deux fichiers")
    func nameCollision() throws {
        let archive = try archive()
        for _ in 0..<3 {
            let (runtime, clock) = bench(archive)
            runtime.perform(.sessionAction)
            drive(runtime, clock, seconds: 5)
            runtime.perform(.stop)
            archive.publish(archive.pendingLogs())
        }
        #expect(archive.traces().count == 3)
    }

    @Test("Une session sans aucune position ne crée pas de GPX vide, mais garde son journal")
    func sessionWithoutPosition() throws {
        let archive = try archive()
        let (runtime, clock) = bench(archive)
        runtime.perform(.sessionAction)
        for _ in 0..<5 { clock.advance(byMillis: 1000); runtime.heartbeat() }
        runtime.perform(.stop)
        archive.publish(archive.pendingLogs())
        #expect(archive.traces().isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: archive.publishedDirectory.path).count == 1)
    }

    @Test("Journal impossible à ouvrir : signalé, et la mesure continue")
    func recorderFailureIsHarmless() throws {
        let blocker = try temporaryDirectory().appendingPathComponent("fichier")
        try Data().write(to: blocker)
        let (runtime, clock) = bench(SessionTraceArchive(workDirectory: blocker, publishedDirectory: blocker))
        #expect(!runtime.readout.isLogInterrupted)
        runtime.perform(.sessionAction)
        #expect(runtime.readout.isLogInterrupted)
        drive(runtime, clock, seconds: 31)
        #expect(abs(runtime.state.totalDistanceMeters - 450) < 0.01)
        runtime.perform(.stop)
        #expect(!runtime.readout.isLogInterrupted)
    }

    @Test("Fin du journal impossible à écrire : signalée jusqu'à la session suivante")
    func lastLinesFailure() throws {
        let archive = SessionTraceArchive(workDirectory: try temporaryDirectory(), publishedDirectory: try temporaryDirectory())
        let recorder = FileSessionRecorder(archive: archive, commitHash: "essai", device: "essai")
        var opened: FileHandle?
        recorder.open = { url in
            opened = try FileHandle(forWritingTo: url)
            return opened!
        }
        recorder.begin(startedAtMillis: 0)
        #expect(!recorder.isInterrupted)
        recorder.record(
            TickLogEntry(
                tickElapsedMillis: 0, gpsStatus: .fixed, sessionState: .running, verdict: .ignoredNoSample,
                deltaTotalMeters: 0, totalMeters: 0
            ),
            annotations: TickLogAnnotations()
        )
        try opened?.close() // l'écriture suivante échoue
        recorder.finish()
        #expect(recorder.isInterrupted)
        recorder.begin(startedAtMillis: 1_000)
        #expect(!recorder.isInterrupted)
    }

    @Test("Écriture du journal refusée en cours de route : signalée jusqu'à l'arrêt")
    func writeFailureIsReported() throws {
        let archive = SessionTraceArchive(workDirectory: try temporaryDirectory(), publishedDirectory: try temporaryDirectory())
        let recorder = FileSessionRecorder(archive: archive, commitHash: "essai", device: "essai")
        recorder.open = { try FileHandle(forReadingFrom: $0) } // toute écriture y échoue
        recorder.begin(startedAtMillis: 0)
        #expect(recorder.isInterrupted)
        recorder.open = { try FileHandle(forWritingTo: $0) }
        recorder.begin(startedAtMillis: 1_000) // la reprise ouvre un second journal : le premier reste incomplet
        #expect(recorder.isInterrupted)
        recorder.finish()
        #expect(!recorder.isInterrupted)
    }

    @Test("GPX : XML valide, caractères échappés, relecture fidèle")
    func gpxRoundTrip() throws {
        let entry = TickLogEntry(
            tickElapsedMillis: 0, sampleTimestampMillis: epoch, latitude: -44.86013489, longitude: 0.5,
            gpsStatus: .fixed, sessionState: .running, verdict: .acceptedSegment, deltaTotalMeters: 0, totalMeters: 0
        )
        let name = "A & B <c> \"d\" 'é'"
        let gpx = try #require(GpxWriter.gpx(from: [entry], trackName: name))
        let track = GpxTrack(parsing: gpx)
        #expect(track.name == name)
        #expect(track.points == [GpxTrackPoint(latitude: -44.8601349, longitude: 0.5, timeMillis: epoch)])
        #expect(gpx.contains("A &amp; B &lt;c&gt;"))
        #expect(GpxWriter.gpx(from: [], trackName: name) == nil)
    }

    @Test("GPX illisible : trace vide, jamais d'arrêt brutal", arguments: ["", "<gpx>", "<trkpt lat=\"x\" lon=\"1\">", "\u{0}"])
    func unreadableGpx(content: String) {
        #expect(GpxTrack(parsing: content).points.isEmpty)
    }
}
