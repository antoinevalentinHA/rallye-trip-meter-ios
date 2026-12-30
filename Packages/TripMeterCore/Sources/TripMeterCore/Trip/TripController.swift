// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

/// Commandes utilisateur (contrat TripController, périmètre livré côté Android).
public enum TripCommand: Hashable, Sendable {
    case adjustPartialMinus100
    case adjustPartialMinus10
    case adjustPartialPlus10
    case adjustPartialPlus100
    case resetPartial
    /// START, PAUSE ou REPRISE selon l'état courant.
    case sessionAction
    case stop
    /// Total seul à zéro, partiel conservé (SET_TOTAL_DISTANCE(0) du contrat).
    case resetTotal
    /// Total et partiel à zéro, session conservée (RESET_TOTAL du contrat).
    case newRun
}

/// Transitions pures de l'état métier. Portage d'`ImmutableTripController.kt`.
///
/// Aucune horloge, aucun GPS, aucune persistance : la rupture de référence de
/// distance consécutive à une transition relève de `TripRuntime`.
public enum TripController {
    public static func apply(_ command: TripCommand, to state: TripState) -> TripState {
        var next = state
        switch command {
        case .adjustPartialMinus100: next.partialDistanceMeters = corrected(state, by: -100.0)
        case .adjustPartialMinus10: next.partialDistanceMeters = corrected(state, by: -10.0)
        case .adjustPartialPlus10: next.partialDistanceMeters = corrected(state, by: 10.0)
        case .adjustPartialPlus100: next.partialDistanceMeters = corrected(state, by: 100.0)
        case .resetPartial: next.partialDistanceMeters = 0.0
        case .sessionAction:
            next.sessionState = state.sessionState == .running ? .paused : .running
        case .stop: next.sessionState = .stopped
        case .resetTotal: next.totalDistanceMeters = 0.0
        case .newRun:
            next.totalDistanceMeters = 0.0
            next.partialDistanceMeters = 0.0
        }
        return next
    }

    private static func corrected(_ state: TripState, by delta: Double) -> Double {
        max(0.0, state.partialDistanceMeters + delta)
    }
}
