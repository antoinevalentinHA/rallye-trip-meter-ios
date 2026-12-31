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
    /// Pas de mesure. Android lit la dernière position chaque seconde ; Core Location
    /// peut en livrer davantage, que le filtre prendrait pour du surplace. La marge de
    /// 100 ms évite de sauter une position sur deux quand la cadence de 1 Hz fluctue.
    public var samplingIntervalMillis: Int64 = 900
    /// Écart entre deux positions admises imposant une nouvelle référence.
    public var discontinuityGapMillis: Int64 = 10_000
    /// Absence de position exploitable déclarant la perte. Distinct du précédent
    /// malgré la même valeur (DE-25, note G5).
    public var gpsLostAfterMillis: Int64 = 10_000
    /// Au-delà, la dernière vitesse et la dernière bonne précision ne sont plus affichées.
    public var speedTimeoutMillis: Int64 = 3_000
    /// Nombre des dernières positions mesurées dont la vitesse est jugée.
    public var speedReviewWindow = 10
    /// Sans vitesse, le plancher du filtre monte à l'incertitude de la position et la
    /// distance devient sous-comptée : à partir de ce nombre, le signal est « dégradé ».
    public var maxSpeedlessSamples = 1
    /// De l'arrêt au plancher de mouvement (1,4 m par pas de 900 ms), le filtre peut
    /// perdre toute la distance ou, si la vitesse est fausse, croire à un départ.
    public var ambiguousSpeedMetersPerSecond = 0.5..<1.56
    public var maxAmbiguousSamples = 3
    /// Distance perdue que l'écran annonce, au-delà de l'écart ordinaire du compteur. Plus
    /// bas, l'alerte s'afficherait à chaque manœuvre et ne serait plus lue.
    public var lossAlertMeters = 30.0
    /// Écart ordinaire : 1 % de la distance comptée, pour les virages coupés.
    public var ordinaryLossShare = 0.01
    /// Attente ordinaire d'une position livrée chaque seconde, jusqu'à 1 s après sa date.
    public var ordinarySilenceMillis: Int64 = 2_000
    /// Écart ordinaire entre un segment compté et la vitesse reçue.
    public var lossNoiseMeters = 5.0
    /// Vitesse prouvant un déplacement : des téléphones posés ont reçu jusqu'à 3,1 m/s.
    public var certainMotionMetersPerSecond = 4.0
    /// Déplacement qu'aucune dérive de position admise n'explique.
    public var driftMeters = 100.0
    /// Vitesse sous laquelle l'affichage indique 0 (plancher stationnaire A2).
    public var stationarySpeedMetersPerSecond = 0.5
    /// Silence au-delà duquel un tick sans échantillon est journalisé.
    public var silentTickAfterMillis: Int64 = 1_500

    public init() {}
}

/// Ce que l'acquisition a décidé d'une position reçue (clé JSONL `ios_admission`).
/// Les refus portent le nom du contrat DistanceEngine §20.
public enum AdmissionOutcome: String, CaseIterable, Sendable {
    /// Transmise au filtre.
    case measured = "MEASURED"
    /// Exploitable, mais trop proche de la précédente mesure pour en être une nouvelle.
    case betweenSamples = "BETWEEN_SAMPLES"
    /// Relecture exacte de la dernière position admise.
    case duplicate = "DUPLICATE"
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
    /// L'heure de l'iPhone étant fausse, la référence datait d'avant START ou REPRISE.
    case staleReference = "STALE_REFERENCE"

    /// Une nouvelle session repart de l'état initial du filtre, à l'arrêt. Les autres
    /// ruptures, reprise comprise, ne changent que la référence : remettre la machine à
    /// l'arrêt imposerait huit secondes de confirmation à un véhicule qui roule.
    var restartsMachine: Bool { self == .sessionStart }
}
