// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

/// Codec du schéma JSONL v1, strict par ligne. Portage de `TickLogJsonl.kt`.
///
/// Pour une même entrée, l'écriture est identique à celle d'Android octet pour octet
/// (hors clés `ios_*`). Écrit à la main plutôt que via `JSONEncoder` : ordre des clés
/// fixe, `null` explicites, format des doubles et rejets définis par le contrat.
public enum TickLogJSONL {
    public static let schemaVersion: Int64 = 1

    public struct FormatError: Error, Equatable, CustomStringConvertible {
        public let description: String
    }

    // MARK: - Encodage

    public static func encode(meta: TickLogMeta) -> String {
        var line = LineBuilder()
        line.number("v", String(schemaVersion))
        line.string("type", "meta")
        line.string("commit", meta.commitHash)
        line.string("device", meta.device)
        line.number("started_at_ms", String(meta.startedAtMillis))
        return line.finish()
    }

    /// - Parameter annotations: `nil` pour le jeu de 18 clés strictement Android.
    /// - Throws: `FormatError` si un double n'est pas fini (I5).
    public static func encode(
        entry: TickLogEntry,
        annotations: TickLogAnnotations? = nil
    ) throws -> String {
        var line = LineBuilder()
        line.number("v", String(schemaVersion))
        line.string("type", "tick")
        line.number("tick_elapsed_ms", String(entry.tickElapsedMillis))
        line.number("sample_ts_ms", entry.sampleTimestampMillis.map(String.init))
        line.number("sample_is_new", entry.sampleIsNew.map { $0 ? "true" : "false" })
        try line.double("lat", entry.latitude)
        try line.double("lon", entry.longitude)
        try line.double("accuracy_m", entry.accuracyMeters)
        try line.double("speed_mps", entry.speedMetersPerSecond)
        line.string("gps_status", entry.gpsStatus.rawValue)
        line.string("session_state", entry.sessionState.rawValue)
        line.number("prev_ts_ms", entry.previousTimestampMillis.map(String.init))
        try line.double("segment_m", entry.segmentMeters)
        line.string("verdict", entry.verdict.rawValue)
        try line.double("floor_m", entry.floorMeters)
        try line.double("implied_speed_kmh", entry.impliedSpeedKmh)
        try line.double("delta_total_m", entry.deltaTotalMeters)
        try line.double("total_m", entry.totalMeters)
        if let annotations {
            line.string("ios_refusal", annotations.refusal?.rawValue)
            line.string("ios_reference_reset", annotations.referenceReset?.rawValue)
        }
        return line.finish()
    }

    private struct LineBuilder {
        private var text = "{"

        private mutating func key(_ name: String) {
            if text.utf8.count > 1 { text.append(",") }
            text.append("\"\(name)\":")
        }

        mutating func number(_ name: String, _ raw: String?) {
            key(name)
            text.append(raw ?? "null")
        }

        mutating func double(_ name: String, _ value: Double?) throws {
            if let value, !value.isFinite {
                throw FormatError(description: "Champ '\(name)' non fini : \(value) (JSON strict requis).")
            }
            number(name, value.map(DecimalNotation.javaDescription))
        }

        mutating func string(_ name: String, _ value: String?) {
            guard let value else { return number(name, nil) }
            key(name)
            text.append("\"")
            for scalar in value.unicodeScalars {
                switch scalar {
                case "\\": text.append("\\\\")
                case "\"": text.append("\\\"")
                case "\n": text.append("\\n")
                case "\r": text.append("\\r")
                case "\t": text.append("\\t")
                case _ where scalar.value < 0x20:
                    let hex = String(scalar.value, radix: 16)
                    text.append("\\u" + String(repeating: "0", count: 4 - hex.count) + hex)
                default: text.unicodeScalars.append(scalar)
                }
            }
            text.append("\"")
        }

        func finish() -> String { text + "}" }
    }

    // MARK: - Décodage

    public static func decodeMeta(_ line: String) throws -> TickLogMeta {
        let fields = try Fields(parsing: line, expectedType: "meta")
        return TickLogMeta(
            commitHash: try fields.string("commit"),
            device: try fields.string("device"),
            startedAtMillis: try fields.integer("started_at_ms")
        )
    }

    public static func decodeEntry(_ line: String) throws -> TickLogEntry {
        try entry(from: Fields(parsing: line, expectedType: "tick"))
    }

    /// Clés `ios_*` d'une ligne tick. Absentes d'un journal Android : tout `nil`.
    public static func decodeAnnotations(_ line: String) throws -> TickLogAnnotations {
        let fields = try Fields(parsing: line, expectedType: "tick")
        return TickLogAnnotations(
            refusal: try fields.additionalEnumeration("ios_refusal"),
            referenceReset: try fields.additionalEnumeration("ios_reference_reset")
        )
    }

    private static func entry(from fields: Fields) throws -> TickLogEntry {
        TickLogEntry(
            tickElapsedMillis: try fields.integer("tick_elapsed_ms"),
            sampleTimestampMillis: try fields.optionalInteger("sample_ts_ms"),
            sampleIsNew: try fields.optionalBoolean("sample_is_new"),
            latitude: try fields.optionalDouble("lat"),
            longitude: try fields.optionalDouble("lon"),
            accuracyMeters: try fields.optionalDouble("accuracy_m"),
            speedMetersPerSecond: try fields.optionalDouble("speed_mps"),
            gpsStatus: try fields.enumeration("gps_status"),
            sessionState: try fields.enumeration("session_state"),
            previousTimestampMillis: try fields.optionalInteger("prev_ts_ms"),
            segmentMeters: try fields.optionalDouble("segment_m"),
            verdict: try fields.enumeration("verdict"),
            floorMeters: try fields.optionalDouble("floor_m"),
            impliedSpeedKmh: try fields.optionalDouble("implied_speed_kmh"),
            deltaTotalMeters: try fields.double("delta_total_m"),
            totalMeters: try fields.double("total_m")
        )
    }

    private enum RawValue {
        case text(String)
        case number(String)
        case boolean(Bool)
        case null
    }

    private struct Fields {
        private let values: [String: RawValue]

        init(parsing line: String, expectedType: String) throws {
            var parser = FlatObjectParser(line)
            values = try parser.parse()
            let version = try integer("v")
            guard version == TickLogJSONL.schemaVersion else {
                throw FormatError(description: "Version de schéma inattendue : \(version).")
            }
            let type = try string("type")
            guard type == expectedType else {
                throw FormatError(description: "Type de ligne inattendu : '\(type)' (attendu '\(expectedType)').")
            }
        }

        private func raw(_ name: String) throws -> RawValue {
            guard let value = values[name] else { throw FormatError(description: "Champ manquant : '\(name)'.") }
            return value
        }

        private func isNull(_ name: String) throws -> Bool {
            if case .null = try raw(name) { return true }
            return false
        }

        func string(_ name: String) throws -> String {
            guard case .text(let value) = try raw(name) else {
                throw FormatError(description: "Champ '\(name)' : chaîne attendue.")
            }
            return value
        }

        func integer(_ name: String) throws -> Int64 {
            guard case .number(let raw) = try raw(name), let value = Int64(raw) else {
                throw FormatError(description: "Champ '\(name)' : entier attendu.")
            }
            return value
        }

        func double(_ name: String) throws -> Double {
            guard case .number(let raw) = try raw(name), let value = Double(raw) else {
                throw FormatError(description: "Champ '\(name)' : nombre attendu.")
            }
            return value
        }

        func optionalInteger(_ name: String) throws -> Int64? {
            try isNull(name) ? nil : integer(name)
        }

        func optionalDouble(_ name: String) throws -> Double? {
            try isNull(name) ? nil : double(name)
        }

        func optionalBoolean(_ name: String) throws -> Bool? {
            switch try raw(name) {
            case .null: return nil
            case .boolean(let value): return value
            default: throw FormatError(description: "Champ '\(name)' : booléen attendu.")
            }
        }

        func enumeration<T: RawRepresentable>(_ name: String) throws -> T where T.RawValue == String {
            let raw = try string(name)
            guard let value = T(rawValue: raw) else {
                throw FormatError(description: "Champ '\(name)' : valeur d'énumération inconnue '\(raw)'.")
            }
            return value
        }

        func additionalEnumeration<T: RawRepresentable>(_ name: String) throws -> T? where T.RawValue == String {
            guard values[name] != nil, try !isNull(name) else { return nil }
            return try enumeration(name) as T
        }
    }

    /// Analyseur d'un objet JSON plat sur une ligne : aucune imbrication admise (I3).
    private struct FlatObjectParser {
        private let units: [UInt16]
        private var index = 0

        init(_ line: String) { units = Array(line.utf16) }

        private func malformed(_ detail: String) -> FormatError {
            FormatError(description: "Ligne JSONL malformée : \(detail).")
        }

        private var current: UInt16? { index < units.count ? units[index] : nil }

        private mutating func advance() throws -> UInt16 {
            guard let unit = current else { throw malformed("fin de ligne inattendue") }
            index += 1
            return unit
        }

        private mutating func expect(_ character: Unicode.Scalar) throws {
            guard try advance() == UInt16(character.value) else { throw malformed("'\(character)' attendu") }
        }

        private mutating func skipSpaces() {
            while current == 0x20 { index += 1 }
        }

        mutating func parse() throws -> [String: RawValue] {
            var fields: [String: RawValue] = [:]
            skipSpaces()
            try expect("{")
            skipSpaces()
            if current == 0x7D {
                index += 1
            } else {
                while true {
                    skipSpaces()
                    let key = try readString()
                    skipSpaces()
                    try expect(":")
                    skipSpaces()
                    fields[key] = try readValue()
                    skipSpaces()
                    let separator = try advance()
                    if separator == 0x7D { break }
                    guard separator == 0x2C else { throw malformed("',' ou '}' attendu") }
                }
            }
            skipSpaces()
            guard index == units.count else { throw malformed("contenu inattendu après l'objet") }
            return fields
        }

        private mutating func readString() throws -> String {
            try expect("\"")
            var collected: [UInt16] = []
            while true {
                let unit = try advance()
                switch unit {
                case 0x22: return String(decoding: collected, as: UTF16.self)
                case 0x5C: collected.append(try readEscape())
                default: collected.append(unit)
                }
            }
        }

        private mutating func readEscape() throws -> UInt16 {
            switch UnicodeScalar(try advance()) {
            case "\"": return 0x22
            case "\\": return 0x5C
            case "/": return 0x2F
            case "n": return 0x0A
            case "r": return 0x0D
            case "t": return 0x09
            case "b": return 0x08
            case "f": return 0x0C
            case "u":
                var code: UInt16 = 0
                for _ in 0..<4 {
                    guard let scalar = UnicodeScalar(try advance()),
                          let digit = Character(scalar).hexDigitValue, scalar.isASCII
                    else { throw malformed("séquence \\u invalide") }
                    code = code << 4 | UInt16(digit)
                }
                return code
            default: throw malformed("échappement inconnu")
            }
        }

        private mutating func readValue() throws -> RawValue {
            guard let unit = current, let scalar = UnicodeScalar(unit) else {
                throw malformed("valeur attendue")
            }
            switch scalar {
            case "\"": return .text(try readString())
            case "t": try readLiteral("true"); return .boolean(true)
            case "f": try readLiteral("false"); return .boolean(false)
            case "n": try readLiteral("null"); return .null
            case "-", "0"..."9": return .number(readNumber())
            default: throw malformed("valeur inattendue")
            }
        }

        private mutating func readLiteral(_ literal: String) throws {
            for scalar in literal.unicodeScalars { try expect(scalar) }
        }

        private mutating func readNumber() -> String {
            let start = index
            while let unit = current, let scalar = UnicodeScalar(unit) {
                switch scalar {
                case "0"..."9", "-", "+", ".", "e", "E": index += 1
                default: return String(decoding: units[start..<index], as: UTF16.self)
                }
            }
            return String(decoding: units[start..<index], as: UTF16.self)
        }
    }
}
