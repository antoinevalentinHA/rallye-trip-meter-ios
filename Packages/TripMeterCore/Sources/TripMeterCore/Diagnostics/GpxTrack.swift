// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

import Foundation

public struct GpxTrackPoint: Equatable, Sendable {
    public var latitude: Double
    public var longitude: Double
    public var timeMillis: Int64?

    public init(latitude: Double, longitude: Double, timeMillis: Int64?) {
        self.latitude = latitude
        self.longitude = longitude
        self.timeMillis = timeMillis
    }
}

/// Trace relue depuis un fichier GPX, pour consultation après session.
public struct GpxTrack: Equatable, Sendable {
    public var name: String?
    public var points: [GpxTrackPoint]

    public var startTimeMillis: Int64? { points.lazy.compactMap(\.timeMillis).first }
    public var endTimeMillis: Int64? { points.last { $0.timeMillis != nil }?.timeMillis }

    /// `nil` si les horodatages manquent ou se contredisent.
    public var durationMillis: Int64? {
        guard let start = startTimeMillis, let end = endTimeMillis, end >= start else { return nil }
        return end - start
    }

    public init(name: String? = nil, points: [GpxTrackPoint] = []) {
        self.name = name
        self.points = points
    }

    /// Analyse tolérante, limitée au sous-ensemble GPX produit par l'application.
    /// Portage de `GpxTrackReader.kt` : un point invalide est ignoré, jamais fatal.
    public init(parsing gpx: String) {
        let bytes = Array(gpx.utf8)
        var parsed: [GpxTrackPoint] = []
        var cursor = 0
        while let open = bytes.firstRange(of: "<trkpt", from: cursor),
              let tagEnd = bytes.firstRange(of: ">", from: open.upperBound) {
            let isSelfClosing = bytes[tagEnd.lowerBound - 1] == UInt8(ascii: "/")
            var body = tagEnd.upperBound..<tagEnd.upperBound
            cursor = tagEnd.upperBound
            if !isSelfClosing {
                guard let close = bytes.firstRange(of: "</trkpt>", from: tagEnd.upperBound) else { break }
                body = tagEnd.upperBound..<close.lowerBound
                cursor = close.upperBound
            }
            let tag = open.lowerBound..<tagEnd.upperBound
            guard let latitude = bytes.text(between: "lat=\"", and: "\"", in: tag).flatMap(Double.init),
                  let longitude = bytes.text(between: "lon=\"", and: "\"", in: tag).flatMap(Double.init),
                  isValidCoordinate(latitude: latitude, longitude: longitude)
            else { continue }
            let time = bytes.text(between: "<time>", and: "</time>", in: body)
                .flatMap { UTCTimestamp.epochMillis(iso8601: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            parsed.append(GpxTrackPoint(latitude: latitude, longitude: longitude, timeMillis: time))
        }
        points = parsed

        let nameStart = bytes.firstRange(of: "<trk>", from: 0)?.lowerBound ?? 0
        name = bytes.text(between: "<name>", and: "</name>", in: nameStart..<bytes.count).map(Self.unescaped)
    }

    private static func unescaped(_ text: String) -> String {
        // `&amp;` en dernier : sinon `&amp;lt;` serait décodé deux fois.
        [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'"), ("&amp;", "&")]
            .reduce(text) { $0.replacing($1.0, with: $1.1) }
    }
}

private extension Array where Element == UInt8 {
    func firstRange(of pattern: StaticString, from start: Int, to end: Int? = nil) -> Range<Int>? {
        let limit = (end ?? count) - pattern.utf8CodeUnitCount
        guard start <= limit else { return nil }
        return pattern.withUTF8Buffer { pattern in
            for candidate in start...limit {
                var offset = 0
                while offset < pattern.count, self[candidate + offset] == pattern[offset] { offset += 1 }
                if offset == pattern.count { return candidate..<(candidate + offset) }
            }
            return nil
        }
    }

    func text(between open: StaticString, and close: StaticString, in range: Range<Int>) -> String? {
        guard let start = firstRange(of: open, from: range.lowerBound, to: range.upperBound),
              let end = firstRange(of: close, from: start.upperBound, to: range.upperBound)
        else { return nil }
        return String(decoding: self[start.upperBound..<end.lowerBound], as: UTF8.self)
    }
}
