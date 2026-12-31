// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

import Foundation
import TripMeterCore

/// Conformité des formats : JSONL, GPX et écriture des nombres, octet pour octet.
public struct FormatComparison: Sendable {
    public private(set) var comparedValues = 0
    public private(set) var comparedLogs = 0
    public private(set) var divergences: [String] = []

    public init(root: URL) throws {
        try compareNumbers(root)
        try compareLogs(root)
        if comparedValues < 3_020 { divergences.append("\(comparedValues) nombres sur 3 020 attendus") }
        if comparedLogs < 12 { divergences.append("\(comparedLogs) journaux sur 12 attendus") }
    }

    private mutating func compareNumbers(_ root: URL) throws {
        let table = try String(contentsOf: root.appendingPathComponent("golden/numbers.txt"), encoding: .utf8)
        for line in table.split(separator: "\n") where !line.hasPrefix("#") {
            let f = line.split(separator: "\t").map(String.init)
            guard f.count == 6, let bits = UInt64(f[0], radix: 16) else {
                throw ConformanceError(description: "numbers.txt : ligne illisible « \(line) »")
            }
            let value = Double(bitPattern: bits)
            let written = [
                DecimalNotation.javaDescription(value), DecimalNotation.fixed(value, decimals: 7),
                TripDisplay.kilometers(value, .neutral), TripDisplay.speed(value), TripDisplay.accuracy(value),
            ]
            comparedValues += 1
            for (ours, theirs) in zip(written, f[1...]) where ours != theirs {
                divergences.append("nombre \(value) : iOS « \(ours) », Android « \(theirs) »")
            }
        }
    }

    private mutating func compareLogs(_ root: URL) throws {
        let table = try String(contentsOf: root.appendingPathComponent("golden/codec.txt"), encoding: .utf8)
        for line in table.split(separator: "\n") where !line.hasPrefix("#") {
            let f = line.split(separator: "\t").map(String.init)
            guard f.count == 6 else { throw ConformanceError(description: "codec.txt : ligne illisible « \(line) »") }
            let url = root.appendingPathComponent("corpus").appendingPathComponent(f[0])
            let document = TickLogDocument(parsing: try String(contentsOf: url, encoding: .utf8))
            guard let meta = document.meta else { throw ConformanceError(description: "\(f[0]) : méta absente") }
            let lines = [TickLogJSONL.encode(meta: meta)] + (try document.entries.map { try TickLogJSONL.encode(entry: $0) })
            let jsonl = lines.map { $0 + "\n" }.joined()
            let gpx = GpxWriter.gpx(
                from: document.entries,
                trackName: url.deletingPathExtension().lastPathComponent,
                creator: "rallye-trip-meter-android"
            ) ?? ""
            let track = GpxTrack(parsing: gpx)
            let ours = [
                f[0], String(document.entries.count), FNV1a.digest(jsonl), FNV1a.digest(gpx),
                String(track.points.count), track.durationMillis.map(String.init) ?? "null",
            ]
            comparedLogs += 1
            if !document.malformedLines.isEmpty {
                divergences.append("\(f[0]) : \(document.malformedLines.count) lignes rejetées par le codec iOS")
            }
            for (name, (mine, theirs)) in zip(["fichier", "ticks", "JSONL", "GPX", "points", "durée"], zip(ours, f)) where mine != theirs {
                divergences.append("\(f[0]), \(name) : iOS \(mine), Android \(theirs)")
            }
        }
    }
}
