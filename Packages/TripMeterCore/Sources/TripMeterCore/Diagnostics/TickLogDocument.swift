// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

/// Lecteur d'un journal complet, tolérant au niveau fichier (contrat JSONL §4.3).
///
/// Une ligne corrompue n'interrompt pas la lecture : elle est consignée.
public struct TickLogDocument: Sendable {
    public struct MalformedLine: Equatable, Sendable {
        public let lineNumber: Int
        public let reason: String
    }

    public private(set) var meta: TickLogMeta?
    public private(set) var entries: [TickLogEntry] = []
    public private(set) var malformedLines: [MalformedLine] = []

    public init(parsing text: String) {
        let lines = text.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r\n" }
        for (offset, slice) in lines.enumerated() {
            let line = String(slice)
            if line.allSatisfy(\.isWhitespace) { continue }
            do {
                entries.append(try TickLogJSONL.decodeEntry(line))
            } catch {
                guard let parsed = try? TickLogJSONL.decodeMeta(line) else {
                    malformedLines.append(MalformedLine(lineNumber: offset + 1, reason: "\(error)"))
                    continue
                }
                if meta == nil {
                    meta = parsed
                } else {
                    malformedLines.append(MalformedLine(lineNumber: offset + 1, reason: "méta dupliquée"))
                }
            }
        }
    }
}
