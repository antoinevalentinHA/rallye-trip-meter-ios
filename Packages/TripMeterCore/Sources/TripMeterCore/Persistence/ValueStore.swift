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

/// Champs durables du trip meter. L'état du filtre n'en fait pas partie.
public struct TripStateSnapshot: Codable, Equatable, Sendable {
    public var totalDistanceMeters: Double
    public var partialDistanceMeters: Double
    public var sessionState: SessionState

    public init(totalDistanceMeters: Double, partialDistanceMeters: Double, sessionState: SessionState) {
        self.totalDistanceMeters = totalDistanceMeters
        self.partialDistanceMeters = partialDistanceMeters
        self.sessionState = sessionState
    }

    init(_ state: TripState) {
        self.init(
            totalDistanceMeters: state.totalDistanceMeters,
            partialDistanceMeters: state.partialDistanceMeters,
            sessionState: state.sessionState
        )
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
            sessionState: try container.decode(SessionState.self, forKey: .sessionState)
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
    /// - Throws: si le fichier existe mais est illisible. Il est alors mis de côté
    ///   (`.unreadable`) pour ne pas être écrasé par la sauvegarde suivante.
    public func load() throws -> Value? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            return try JSONDecoder().decode(Envelope.self, from: Data(contentsOf: url)).value
        } catch {
            let aside = url.appendingPathExtension("unreadable")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: url, to: aside)
            throw error
        }
    }

    public func save(_ value: Value) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        var options: Data.WritingOptions = [.atomic]
        #if os(iOS)
        // Écran verrouillé en cours de session : la sauvegarde doit rester possible.
        options.insert(.completeFileProtectionUntilFirstUserAuthentication)
        #endif
        try JSONEncoder().encode(Envelope(value: value)).write(to: url, options: options)
    }

    /// Les fragments JSON de premier niveau ne sont pas acceptés partout.
    private struct Envelope: Codable {
        var version = 1
        var value: Value
    }
}

/// Espace les sauvegardes de la distance accumulée (contrat TripController §16.2).
/// Les commandes utilisateur ne passent pas par lui : elles sont écrites aussitôt.
struct PeriodicSaveThrottle {
    static let defaultIntervalMillis: Int64 = 5_000

    var intervalMillis = Self.defaultIntervalMillis
    private var lastSaveAtMillis: Int64?
    private var lastSaved: TripStateSnapshot?

    init(intervalMillis: Int64 = Self.defaultIntervalMillis) {
        self.intervalMillis = intervalMillis
    }

    mutating func shouldSave(_ snapshot: TripStateSnapshot, atMillis now: Int64) -> Bool {
        guard snapshot.sessionState == .running, snapshot != lastSaved else { return false }
        if let lastSaveAtMillis, now - lastSaveAtMillis < intervalMillis { return false }
        lastSaveAtMillis = now
        lastSaved = snapshot
        return true
    }
}
