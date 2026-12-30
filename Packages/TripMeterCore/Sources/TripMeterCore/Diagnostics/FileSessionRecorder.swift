// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

import Foundation

/// Écrit le journal JSONL de la session en cours, par lots.
///
/// À la première erreur d'entrée-sortie, il se neutralise : la mesure continue sans
/// journal, comme `FileTickLogSink.kt`, mais l'interruption est signalée à l'écran.
public final class FileSessionRecorder: SessionRecorder {
    static let entriesPerFlush = 30

    private let archive: SessionTraceArchive
    private let commitHash: String
    private let device: String
    /// Remplacée dans les essais pour simuler un disque qui refuse l'écriture.
    var open: (URL) throws -> FileHandle = { try FileHandle(forWritingTo: $0) }
    private var handle: FileHandle?
    private var pending: [String] = []
    private var isBetweenSessions = true
    public private(set) var isInterrupted = false

    public init(archive: SessionTraceArchive, commitHash: String, device: String) {
        self.archive = archive
        self.commitHash = commitHash
        self.device = device
    }

    public func begin(startedAtMillis: Int64) {
        guard handle == nil else { return }
        // Un journal repris après une erreur d'écriture reste incomplet jusqu'à STOP.
        let isIncomplete = isInterrupted && !isBetweenSessions
        isBetweenSessions = false
        isInterrupted = true
        guard let url = try? archive.newLogURL(startedAtMillis: startedAtMillis),
              FileManager.default.createFile(atPath: url.path, contents: nil),
              let opened = try? open(url)
        else { return }
        handle = opened
        isInterrupted = isIncomplete
        let meta = TickLogMeta(commitHash: commitHash, device: device, startedAtMillis: startedAtMillis)
        pending = [TickLogJSONL.encode(meta: meta)]
        flush()
    }

    public func record(_ entry: TickLogEntry, annotations: TickLogAnnotations) {
        guard handle != nil, let line = try? TickLogJSONL.encode(entry: entry, annotations: annotations) else { return }
        pending.append(line)
        if pending.count >= Self.entriesPerFlush { flush() }
    }

    public func flush() {
        guard let handle, !pending.isEmpty else { return }
        let block = pending.map { $0 + "\n" }.joined()
        pending.removeAll(keepingCapacity: true)
        do {
            try handle.write(contentsOf: Data(block.utf8))
        } catch {
            try? handle.close()
            self.handle = nil
            isInterrupted = true
        }
    }

    public func finish() {
        // Une alerte déjà affichée pendant la session s'éteint avec elle ; un échec sur les
        // dernières lignes n'a pas encore été vu.
        isInterrupted = false
        flush()
        try? handle?.close()
        handle = nil
        isBetweenSessions = true
    }
}
