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

/// Ce que l'utilisateur doit savoir de la dernière fermeture. Conservé d'un lancement à
/// l'autre jusqu'à ce qu'il reprenne la main (reprise, arrêt ou nouveau parcours).
public enum RestorationIncident: String, Codable, Sendable {
    /// Une session active a été interrompue : une distance peut manquer.
    case interruptedSession
    /// La sauvegarde était illisible : les compteurs sont repartis de zéro.
    case unreadableState
}

/// Champs durables du trip meter. L'état du filtre n'en fait pas partie.
public struct TripStateSnapshot: Codable, Equatable, Sendable {
    public var totalDistanceMeters: Double
    public var partialDistanceMeters: Double
    public var sessionState: SessionState
    public var incident: RestorationIncident?

    public init(
        totalDistanceMeters: Double,
        partialDistanceMeters: Double,
        sessionState: SessionState,
        incident: RestorationIncident? = nil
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
            incident: try container.decodeIfPresent(RestorationIncident.self, forKey: .incident)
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
/// la nouvelle, jamais un fichier tronqué.
public struct JSONFileStore<Value: Codable>: ValueStore {
    public let url: URL

    public init(url: URL) { self.url = url }

    /// - Returns: `nil` si rien n'a encore été sauvegardé.
    /// - Throws: si le fichier existe mais est illisible. Il reste en place : la
    ///   prochaine sauvegarde le mettra de côté.
    public func load() throws -> Value? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let envelope = try JSONDecoder().decode(Envelope.self, from: Data(contentsOf: url))
        guard envelope.version == Envelope.currentVersion else {
            throw UnknownVersion(version: envelope.version)
        }
        return envelope.value
    }

    public func save(_ value: Value) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        do { _ = try load() } catch { try setAside() }
        var options: Data.WritingOptions = [.atomic]
        #if os(iOS)
        // Écran verrouillé en cours de session : la sauvegarde doit rester possible.
        options.insert(.completeFileProtectionUntilFirstUserAuthentication)
        #endif
        try JSONEncoder().encode(Envelope(value: value)).write(to: url, options: options)
    }

    /// Renomme un fichier illisible en `.unreadable`, `.unreadable-2`… Aucune copie
    /// précédente n'est effacée.
    private func setAside() throws {
        let names = ["unreadable"] + (2...99).map { "unreadable-\($0)" }
        let free = names.map(url.appendingPathExtension).first { !FileManager.default.fileExists(atPath: $0.path) }
        guard let free else { throw CocoaError(.fileWriteFileExists) }
        try FileManager.default.moveItem(at: url, to: free)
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
