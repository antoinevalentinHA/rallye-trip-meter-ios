// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

import Foundation
import TripMeterCore

/// Empreinte FNV-1a 64 bits, implémentée à l'identique dans `Harness.kt`.
public struct FNV1a {
    public private(set) var value: UInt64 = 0xcbf2_9ce4_8422_2325

    public init() {}

    public mutating func add(_ byte: UInt8) {
        value = (value ^ UInt64(byte)) &* 0x0000_0100_0000_01b3
    }

    public mutating func add(_ text: String) {
        for byte in text.utf8 { add(byte) }
    }

    public mutating func add(bits: UInt64) {
        for shift in stride(from: 0, through: 56, by: 8) { add(UInt8(truncatingIfNeeded: bits >> UInt64(shift))) }
    }

    public var text: String {
        let hex = String(value, radix: 16)
        return String(repeating: "0", count: 16 - hex.count) + hex
    }

    public static func digest(_ text: String) -> String {
        var hash = FNV1a()
        hash.add(text)
        return hash.text
    }

    /// Identité bit à bit d'un échantillon.
    public static func fingerprint(_ sample: LocationSample?) -> String {
        guard let sample else { return "-" }
        var hash = FNV1a()
        hash.add(bits: sample.point.latitude.bitPattern)
        hash.add(bits: sample.point.longitude.bitPattern)
        hash.add(bits: UInt64(bitPattern: sample.point.timestampMillis ?? -1))
        hash.add(bits: (sample.accuracyMeters ?? -1.0).bitPattern)
        hash.add(bits: (sample.speedMetersPerSecond ?? -1.0).bitPattern)
        return hash.text
    }
}

public struct ConformanceError: Error, CustomStringConvertible {
    public let description: String

    public init(description: String) { self.description = description }
}

/// Suite d'événements rejouée à l'identique par les deux moteurs. Le format est décrit
/// dans `conformance/tools/generate_scenarios.py`.
public struct Scenario: Sendable {
    public enum Event: Sendable {
        case sample(LocationSample, status: GpsStatus, arrivalMillis: Int64)
        case silence(status: GpsStatus, arrivalMillis: Int64)
        case command(TripCommand)
        case calibrate(perMille: Int)
        /// L'équipage change l'heure de l'iPhone.
        case setClock(byMillis: Int64)
    }

    public let name: String
    public let purpose: String
    public let events: [Event]
    /// Faux si un horodatage manque : Core Location en fournit toujours un, le
    /// scénario ne concerne alors que le moteur.
    public let hasTimestamps: Bool

    static let commands: [String: TripCommand] = [
        "MINUS_100": .adjustPartialMinus100, "MINUS_10": .adjustPartialMinus10,
        "PLUS_10": .adjustPartialPlus10, "PLUS_100": .adjustPartialPlus100,
        "RESET_PARTIAL": .resetPartial, "SESSION": .sessionAction, "STOP": .stop,
        "RESET_TOTAL": .resetTotal, "NEW_RUN": .newRun,
    ]

    public init(contentsOf url: URL) throws {
        name = url.deletingPathExtension().lastPathComponent
        var events: [Event] = []
        var purpose = ""
        var hasTimestamps = true
        for line in try String(contentsOf: url, encoding: .utf8).split(separator: "\n") {
            if line.hasPrefix("#") {
                if purpose.isEmpty { purpose = line.dropFirst().trimmingCharacters(in: .whitespaces) }
                continue
            }
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            func required<T>(_ value: T?) throws -> T {
                guard let value else { throw ConformanceError(description: "\(url.lastPathComponent) : ligne illisible « \(line) »") }
                return value
            }
            func number(_ index: Int) throws -> Double? {
                fields[index] == "-" ? nil : try required(Double(fields[index]))
            }
            switch fields[0] {
            case "S":
                let timestamp = fields[2] == "-" ? nil : try required(Int64(fields[2]))
                if timestamp == nil { hasTimestamps = false }
                let sample = LocationSample(
                    point: GeoPoint(
                        latitude: try required(Double(fields[3])),
                        longitude: try required(Double(fields[4])),
                        timestampMillis: timestamp
                    ),
                    accuracyMeters: try number(5),
                    speedMetersPerSecond: try number(6)
                )
                events.append(.sample(
                    sample,
                    status: try required(GpsStatus(rawValue: fields[7])),
                    arrivalMillis: (timestamp ?? 0) + (try required(Int64(fields[1])))
                ))
            case "N":
                events.append(.silence(
                    status: try required(GpsStatus(rawValue: fields[2])),
                    arrivalMillis: try required(Int64(fields[1]))
                ))
            case "C": events.append(.command(try required(Self.commands[fields[1]])))
            case "K": events.append(.calibrate(perMille: try required(Int(fields[1]))))
            case "H": events.append(.setClock(byMillis: try required(Int64(fields[1]))))
            default: throw ConformanceError(description: "Opération inconnue : \(line)")
            }
        }
        self.events = events
        self.purpose = purpose
        self.hasTimestamps = hasTimestamps
    }
}
