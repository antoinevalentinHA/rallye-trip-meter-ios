// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

/// Textes affichés, dérivés de l'état. Seul endroit où la calibration s'applique
/// (I-SEP) : distances uniquement, jamais la vitesse ni le GPS.
public struct TripDisplay: Equatable, Sendable {
    public var partialText: String
    public var totalText: String
    public var speedText: String
    public var signalText: String
    public var accuracyText: String?
    public var sessionText: String
    public var sessionActionText: String
    /// `CAL 1.015`, ou `nil` au coefficient neutre (TripDisplay §17).
    public var calibrationText: String?

    /// Session active, mais aucune distance ne peut être mesurée en ce moment.
    public var isMeasurementSuspended: Bool

    public init(_ readout: TripReadout, calibration: CalibrationCoefficient = .neutral) {
        partialText = Self.kilometers(readout.partialDistanceMeters, calibration)
        totalText = Self.kilometers(readout.totalDistanceMeters, calibration)
        speedText = Self.speed(readout.speedMetersPerSecond)
        let accuracy: Double?
        switch readout.signal {
        case .unknown: (signalText, accuracy) = ("GPS ?", nil)
        case .searching: (signalText, accuracy) = ("GPS RECHERCHE", nil)
        case .ok(let value): (signalText, accuracy) = ("GPS OK", value)
        case .degraded(let value): (signalText, accuracy) = ("GPS DÉGRADÉ", value)
        case .invalid(let value): (signalText, accuracy) = ("GPS INVALIDE", value)
        case .lost: (signalText, accuracy) = ("GPS PERDU", nil)
        }
        accuracyText = accuracy.map(Self.accuracy)
        switch readout.sessionState {
        case .stopped: (sessionText, sessionActionText) = ("ARRÊTÉ", "START")
        case .running: (sessionText, sessionActionText) = ("ACTIF", "PAUSE")
        case .paused: (sessionText, sessionActionText) = ("PAUSE", "REPRISE")
        }
        calibrationText = calibration.isActive ? "CAL \(calibration.text)" : nil
        switch readout.signal {
        case .ok, .degraded: isMeasurementSuspended = false
        case .unknown, .searching, .invalid, .lost: isMeasurementSuspended = readout.sessionState == .running
        }
    }

    public static func kilometers(_ meters: Double, _ calibration: CalibrationCoefficient) -> String {
        DecimalNotation.fixed(meters * calibration.value / 1000.0, decimals: 2) + " km"
    }

    /// Une vitesse absente n'est jamais présentée comme nulle.
    public static func speed(_ metersPerSecond: Double?) -> String {
        guard let metersPerSecond else { return "—" }
        return "\(DecimalNotation.rounded(metersPerSecond * 3.6)) km/h"
    }

    public static func accuracy(_ meters: Double) -> String {
        "±\(DecimalNotation.rounded(meters)) m"
    }
}
