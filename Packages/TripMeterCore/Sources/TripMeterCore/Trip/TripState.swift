// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

public enum SessionState: String, CaseIterable, Codable, Sendable {
    case stopped = "Stopped"
    case running = "Running"
    case paused = "Paused"
}

/// Statut GPS du schéma JSONL v1 (énumération fermée, I8). L'affichage utilise la
/// qualification plus fine `GpsSignal`, propre à iOS.
public enum GpsStatus: String, CaseIterable, Sendable {
    case unavailable = "Unavailable"
    case searching = "Searching"
    case fixed = "Fixed"
}

/// Instantané métier du trip meter. Distances brutes, en mètres, non calibrées.
public struct TripState: Equatable, Sendable {
    public var sessionState: SessionState
    public var gpsStatus: GpsStatus
    public var totalDistanceMeters: Double
    public var partialDistanceMeters: Double
    public var accuracyMeters: Double?
    public var speedMetersPerSecond: Double?

    public init(
        sessionState: SessionState = .stopped,
        gpsStatus: GpsStatus = .unavailable,
        totalDistanceMeters: Double = 0.0,
        partialDistanceMeters: Double = 0.0,
        accuracyMeters: Double? = nil,
        speedMetersPerSecond: Double? = nil
    ) {
        self.sessionState = sessionState
        self.gpsStatus = gpsStatus
        self.totalDistanceMeters = totalDistanceMeters
        self.partialDistanceMeters = partialDistanceMeters
        self.accuracyMeters = accuracyMeters
        self.speedMetersPerSecond = speedMetersPerSecond
    }
}
