// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

import Foundation

/// Sauvegarde d'une valeur. Un échec est signalé par une erreur : il doit rester
/// visible (contrat TripController §17).
public protocol ValueStore<Value> {
    associatedtype Value
    func load() throws -> Value?
    func save(_ value: Value) throws
}

/// Ce que l'équipage doit savoir de ses compteurs. Conservé d'un lancement à l'autre,
/// jusqu'à ce qu'il reprenne la main.
public enum TripIncident: String, Codable, Sendable {
    /// Une session active a été interrompue : une distance peut manquer.
    case interruptedSession
    /// La sauvegarde était illisible : les compteurs sont repartis de zéro.
    case unreadableState
    /// Une distance a été parcourue sans être mesurée. Toute commande vaut acquittement.
    case missingDistance
}

/// Champs durables du trip meter. L'état du filtre n'en fait pas partie.
public struct TripStateSnapshot: Codable, Equatable, Sendable {
    public var totalDistanceMeters: Double
    public var partialDistanceMeters: Double
    public var sessionState: SessionState
    public var incident: TripIncident?

    public init(
        totalDistanceMeters: Double,
        partialDistanceMeters: Double,
        sessionState: SessionState,
        incident: TripIncident? = nil
    ) {
        self.totalDistanceMeters = totalDistanceMeters
        self.partialDistanceMeters = partialDistanceMeters
        self.sessionState = sessionState
        self.incident = incident
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func distance(_ key: CodingKeys) throws -> Double {
            let value = try container.decode(Double.self, forKey: key)
            guard value.isFinite, value >= 0 else {
                throw DecodingError.dataCorruptedError(
                    forKey: key, in: container, debugDescription: "Distance invalide : \(value)"
                )
            }
            return value
        }
        self.init(
            totalDistanceMeters: try distance(.totalDistanceMeters),
            partialDistanceMeters: try distance(.partialDistanceMeters),
            sessionState: try container.decode(SessionState.self, forKey: .sessionState),
            incident: try container.decodeIfPresent(TripIncident.self, forKey: .incident)
        )
    }
}

extension CalibrationCoefficient: Codable {
    public init(from decoder: any Decoder) throws {
        self.init(perMille: try decoder.singleValueContainer().decode(Int.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(perMille)
    }
}

/// Fichier JSON remplacé de façon atomique : une coupure laisse l'ancienne version ou
/// la nouvelle, jamais un fichier tronqué. `load` doit précéder `save`.
public final class JSONFileStore<Value: Codable>: ValueStore {
    public let url: URL
    /// La lecture a échoué : le fichier en place doit être mis de côté, même s'il
    /// redevient lisible entre-temps.
    private var mustSetAside = false
    /// Remplaçable par les essais, pour simuler un disque plein.
    var copy: (URL, URL) throws -> Void = { try FileManager.default.copyItem(at: $0, to: $1) }

    public init(url: URL) { self.url = url }

    /// - Returns: `nil` si rien n'a encore été sauvegardé.
    /// - Throws: si le fichier existe mais n'a pas pu être lu. Il reste en place : la
    ///   prochaine sauvegarde le mettra de côté.
    public func load() throws -> Value? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            let envelope = try JSONDecoder().decode(Envelope.self, from: Data(contentsOf: url))
            guard envelope.version == Envelope.currentVersion else {
                throw UnknownVersion(version: envelope.version)
            }
            return envelope.value
        } catch {
            mustSetAside = true
            throw error
        }
    }

    public func save(_ value: Value) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        if mustSetAside {
            try setAside()
            mustSetAside = false
        }
        var options: Data.WritingOptions = [.atomic]
        #if os(iOS)
        // Écran verrouillé en cours de session : la sauvegarde doit rester possible.
        options.insert(.completeFileProtectionUntilFirstUserAuthentication)
        #endif
        try JSONEncoder().encode(Envelope(value: value)).write(to: url, options: options)
    }

    /// Copie le fichier en `.unreadable`, `.unreadable-2`… sans effacer de copie
    /// précédente. L'original n'est remplacé que par une écriture réussie : disque plein,
    /// il reste en place et l'alerte revient au lancement suivant.
    private func setAside() throws {
        let names = ["unreadable"] + (2...99).map { "unreadable-\($0)" }
        let free = names.map(url.appendingPathExtension).first { !FileManager.default.fileExists(atPath: $0.path) }
        guard let free else { throw CocoaError(.fileWriteFileExists) }
        do {
            try copy(url, free)
        } catch {
            // Disque plein : une copie entamée occuperait un nom à chaque essai.
            try? FileManager.default.removeItem(at: free)
            throw error
        }
    }

    struct UnknownVersion: Error { var version: Int }

    /// `version` change quand un fichier écrit par une ancienne version de l'application
    /// ne peut plus être lu tel quel. `load` doit alors convertir l'ancien format : une
    /// version inconnue est traitée comme un fichier illisible, jamais devinée.
    private struct Envelope: Codable {
        static var currentVersion: Int { 1 }
        var version = Envelope.currentVersion
        var value: Value
    }
}

/// Espace les sauvegardes de la distance accumulée (contrat TripController §16.2).
/// Les commandes utilisateur ne passent pas par lui : elles sont écrites aussitôt.
struct PeriodicSaveThrottle {
    static let defaultIntervalMillis: Int64 = 5_000

    private var lastAttemptAtMillis: Int64?
    private var lastSaved: TripStateSnapshot?

    mutating func shouldSave(_ snapshot: TripStateSnapshot, atMillis now: Int64) -> Bool {
        guard snapshot.sessionState == .running, snapshot != lastSaved else { return false }
        if let lastAttemptAtMillis, now - lastAttemptAtMillis < Self.defaultIntervalMillis { return false }
        lastAttemptAtMillis = now
        return true
    }

    /// À n'appeler qu'après une écriture réussie : un échec doit être retenté.
    mutating func didSave(_ snapshot: TripStateSnapshot) { lastSaved = snapshot }
}
