// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

/// Seuils de mesure du filtre d'accumulation (contrat GpsAccumulationFilter §8).
///
/// Ce sont des seuils, jamais des coefficients de correction (I-SEP). Les valeurs
/// par défaut sont verrouillées par `FilterTuningTests` (I-TUNING-FIGÉ).
public struct FilterTuning: Equatable, Sendable {
    /// Plancher de bruit minimal (m).
    public var noiseFloorMeters = 2.0
    /// Plancher de bruit une fois le mouvement confirmé (m).
    public var movingNoiseFloorMeters = 1.4
    /// Facteur appliqué au plancher d'incertitude quand la vitesse est absente.
    public var accuracyFloorFactor = 1.0
    /// Quasi-immobilité par vitesse source (m/s).
    public var stationarySpeedMetersPerSecond = 0.5
    /// Vitesse implicite maximale plausible (km/h).
    public var maxPlausibleSpeedKmh = 200.0
    /// Déplacement net de sortie d'arrêt (m).
    public var movementTriggerMeters = 15.0
    /// Pas sous lequel l'appareil est jugé immobile (m).
    public var stillnessRadiusMeters = 1.0
    /// Échantillons consécutifs confirmant une transition.
    public var detectionHysteresisSamples = 8

    public init() {}
}
