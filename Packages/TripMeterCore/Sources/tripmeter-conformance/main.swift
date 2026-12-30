// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

import ConformanceKit
import Foundation
import TripMeterCore

// Usage : tripmeter-conformance <dossier conformance> [--report fichier] [--export dossier]
//
// --export produit un JSONL et un GPX avec l'application iOS complète, destinés à être
// relus par les lecteurs Android d'origine (`harness.jar accept`).

let arguments = CommandLine.arguments
guard arguments.count >= 2 else {
    FileHandle.standardError.write(Data("Usage : tripmeter-conformance <dossier> [--report f] [--export d]\n".utf8))
    exit(2)
}
func option(_ name: String) -> URL? {
    guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
    return URL(fileURLWithPath: arguments[index + 1])
}

do {
    let root = URL(fileURLWithPath: arguments[1])
    if let directory = option("--export") { try exportSamples(root: root, to: directory) }

    #if os(macOS)
    let platform = "macOS (bibliothèque mathématique d'Apple)"
    #else
    let platform = "Linux (glibc)"
    #endif
    let report = try ConformanceReport(root: root)
    let text = report.markdown(platform: platform)
    if let url = option("--report") {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }
    print(text.split(separator: "\n").prefix(12).joined(separator: "\n"))
    if !report.isConformant {
        print(text.split(separator: "\n").suffix(40).joined(separator: "\n"))
        exit(1)
    }
} catch {
    FileHandle.standardError.write(Data("Échec du banc : \(error)\n".utf8))
    exit(2)
}

func exportSamples(root: URL, to directory: URL) throws {
    let work = directory.appendingPathComponent("work")
    let archive = SessionTraceArchive(workDirectory: work, publishedDirectory: directory)
    for name in ["m4_pause_en_mouvement", "corpus_real_marche_lente_20260615_ref_784m", "signal_intermittent"] {
        let scenario = try Scenario(contentsOf: root.appendingPathComponent("scenarios/\(name).tsv"))
        RuntimeComparison.replay(scenario, recorder: FileSessionRecorder(
            archive: archive, commitHash: "conformance \"\(name)\"", device: "banc\tiOS é"
        ))
    }
    guard archive.publish(archive.pendingLogs()) == 0 else { throw ConformanceError(description: "Export incomplet") }
    try FileManager.default.removeItem(at: work)
}
