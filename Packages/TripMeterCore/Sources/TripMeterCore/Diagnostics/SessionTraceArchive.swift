// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

import Foundation

/// Fichiers de session : un JSONL en cours d'écriture dans un dossier privé, puis,
/// une fois la session terminée, le couple JSONL + GPX dans le dossier publié.
///
/// La séparation porte une règle produit ferme (contrat fonctionnel, « Interdiction
/// ferme ») : aucune trace n'est consultable tant que la session n'est pas arrêtée.
public struct SessionTraceArchive: Sendable {
    public struct TraceFile: Identifiable, Hashable, Sendable {
        public let url: URL
        public let modifiedAt: Date
        public var id: URL { url }
        public var displayName: String { url.lastPathComponent }
    }

    public let workDirectory: URL
    public let publishedDirectory: URL

    private static let logExtension = "jsonl"
    private static let traceExtension = "gpx"
    private static let maxCollisionSuffix = 99

    public init(workDirectory: URL, publishedDirectory: URL) {
        self.workDirectory = workDirectory
        self.publishedDirectory = publishedDirectory
    }

    /// Emplacement libre `gpslog_yyyyMMdd_HHmmss[_n].jsonl` (heure locale), ou `nil`.
    func newLogURL(startedAtMillis: Int64, timeZone: TimeZone = .current) throws -> URL? {
        try FileManager.default.createDirectory(at: workDirectory, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let date = Date(timeIntervalSince1970: Double(startedAtMillis) / 1000.0)
        let base = "gpslog_" + formatter.string(from: date)
        let name = Self.freeName(base: base, in: [workDirectory, publishedDirectory])
        return name.map { workDirectory.appendingPathComponent($0).appendingPathExtension(Self.logExtension) }
    }

    private static func freeName(base: String, in directories: [URL]) -> String? {
        let candidates = [base] + (1...maxCollisionSuffix).map { "\(base)_\($0)" }
        return candidates.first { name in
            !directories.contains { directory in
                let url = directory.appendingPathComponent(name).appendingPathExtension(logExtension)
                return FileManager.default.fileExists(atPath: url.path)
            }
        }
    }

    /// Journaux non encore publiés. À relever à l'instant de l'arrêt : une session
    /// démarrée ensuite ouvre son propre journal, qui ne doit pas être publié.
    public func pendingLogs() -> [URL] {
        files(in: workDirectory, withExtension: Self.logExtension).map(\.url)
    }

    /// Publie des journaux terminés.
    ///
    /// Rejouable : le GPX est écrit avant le déplacement du journal, si bien qu'une
    /// interruption laisse le journal en attente jusqu'à l'appel suivant.
    /// - Returns: le nombre de journaux restés en attente à cause d'une erreur.
    @discardableResult
    public func publish(_ logs: [URL]) -> Int {
        var failures = 0
        for log in logs where FileManager.default.fileExists(atPath: log.path) {
            do { try publish(log) } catch { failures += 1 }
        }
        return failures
    }

    private func publish(_ log: URL) throws {
        try FileManager.default.createDirectory(at: publishedDirectory, withIntermediateDirectories: true)
        let base = log.deletingPathExtension().lastPathComponent
        guard let name = Self.freeName(base: base, in: [publishedDirectory]) else {
            throw CocoaError(.fileWriteFileExists)
        }
        let target = publishedDirectory.appendingPathComponent(name)
        let document = TickLogDocument(parsing: String(decoding: try Data(contentsOf: log), as: UTF8.self))
        if let gpx = GpxWriter.gpx(from: document.entries, trackName: name) {
            try Data(gpx.utf8).write(
                to: target.appendingPathExtension(Self.traceExtension), options: .atomic
            )
        }
        try FileManager.default.moveItem(at: log, to: target.appendingPathExtension(Self.logExtension))
    }

    /// Traces publiées, la plus récente d'abord.
    public func traces() -> [TraceFile] {
        files(in: publishedDirectory, withExtension: Self.traceExtension)
            .sorted { ($0.modifiedAt, $0.displayName) > ($1.modifiedAt, $1.displayName) }
    }

    /// Fichiers à exporter : le GPX et, s'il existe encore, son journal JSONL.
    public func files(of trace: TraceFile) -> [URL] {
        let log = trace.url.deletingPathExtension().appendingPathExtension(Self.logExtension)
        return FileManager.default.fileExists(atPath: log.path) ? [trace.url, log] : [trace.url]
    }

    /// Trace vide si le fichier est illisible : l'écran l'annonce comme inexploitable.
    public func track(of trace: TraceFile) -> GpxTrack {
        guard let data = try? Data(contentsOf: trace.url) else { return GpxTrack() }
        return GpxTrack(parsing: String(decoding: data, as: UTF8.self))
    }

    private func files(in directory: URL, withExtension pathExtension: String) -> [TraceFile] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey]
        )) ?? []
        return urls
            .filter { $0.pathExtension.lowercased() == pathExtension }
            .map { url in
                let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
                return TraceFile(url: url, modifiedAt: values?.contentModificationDate ?? .distantPast)
            }
    }
}
