// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

/// Seuils de la couche d'acquisition, repris des contrats LocationEngine §12 et
/// DistanceEngine §5. Ils gouvernent l'admission des échantillons, jamais le filtre.
public struct AcquisitionPolicy: Equatable, Sendable {
    /// Précision jusqu'à laquelle le signal est affiché « GPS OK ».
    public var maxAccuracyOkMeters = 15.0
    /// Au-delà, l'échantillon est refusé (DE-06) : « GPS INVALIDE ».
    public var maxAccuracyDegradedMeters = 30.0
    /// Âge maximal d'une position reçue (STALE_LOCATION).
    public var maxLocationAgeMillis: Int64 = 5_000
    /// Écart entre deux positions admises imposant une nouvelle référence.
    public var discontinuityGapMillis: Int64 = 10_000
    /// Absence de position exploitable déclarant la perte. Distinct du précédent
    /// malgré la même valeur (DE-25, note G5).
    public var gpsLostAfterMillis: Int64 = 10_000
    /// Au-delà, la dernière vitesse n'est plus affichée.
    public var speedTimeoutMillis: Int64 = 3_000
    /// Vitesse sous laquelle l'affichage indique 0 (plancher stationnaire A2).
    public var stationarySpeedMetersPerSecond = 0.5
    /// Silence au-delà duquel un tick sans échantillon est journalisé.
    public var silentTickAfterMillis: Int64 = 1_500

    public init() {}
}

/// Motif de refus d'un échantillon avant le moteur (contrat DistanceEngine §20).
public enum AdmissionRefusal: String, CaseIterable, Sendable {
    case invalidCoordinates = "INVALID_COORDINATES"
    case staleLocation = "STALE_LOCATION"
    case nonMonotonicTimestamp = "NON_MONOTONIC_TIMESTAMP"
    case accuracyTooPoor = "ACCURACY_TOO_POOR"
}

/// Motif d'une rupture de référence de distance (GPS_DISCONTINUITY et TC-16).
public enum ReferenceResetReason: String, CaseIterable, Sendable {
    case sessionStart = "SESSION_START"
    case resume = "RESUME"
    case newRun = "NEW_RUN"
    case timeGap = "TIME_GAP"
    case gpsLost = "GPS_LOST"
    case clockChange = "CLOCK_CHANGE"

    /// Après un départ ou une reprise, rien ne permet de supposer le véhicule en
    /// mouvement : la machine repart à l'arrêt. Les autres ruptures surviennent en
    /// cours de mesure et ne changent que la référence.
    var restartsMachine: Bool { self == .sessionStart || self == .resume }
}
