// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

public enum MachineState: String, Sendable {
    case stationary = "STATIONARY"
    case moving = "MOVING"
}

/// État du filtre, transporté tel quel d'un échantillon au suivant (I-TRANSPORT).
///
/// Jamais persisté : un redémarrage repart sans ancre, donc sans crédit possible.
public struct FilterState: Equatable, Sendable {
    /// Référence depuis laquelle un segment est mesuré.
    public var anchor: LocationSample?
    public var machineState: MachineState
    /// Centre figé de la zone d'arrêt.
    public var stationaryCenter: LocationSample?
    /// Échantillons consécutifs au-delà du seuil de départ.
    public var movingStreak: Int
    /// Pas consécutifs sous le rayon d'immobilité.
    public var stationaryStreak: Int

    public init(
        anchor: LocationSample? = nil,
        machineState: MachineState = .stationary,
        stationaryCenter: LocationSample? = nil,
        movingStreak: Int = 0,
        stationaryStreak: Int = 0
    ) {
        self.anchor = anchor
        self.machineState = machineState
        self.stationaryCenter = stationaryCenter
        self.movingStreak = movingStreak
        self.stationaryStreak = stationaryStreak
    }
}

public struct FilterResult: Equatable, Sendable {
    public var state: TripState
    public var verdict: SampleVerdict
    public var nextState: FilterState
}
