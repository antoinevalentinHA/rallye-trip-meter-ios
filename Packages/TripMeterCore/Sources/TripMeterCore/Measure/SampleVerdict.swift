// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

/// Issue unique d'un tick de mesure. Énumération fermée (contrat JSONL §5, C4) :
/// ajouter une valeur est un changement de schéma.
public enum SampleVerdict: String, CaseIterable, Sendable {
    case acceptedSegment = "ACCEPTED_SEGMENT"
    case rejectedStationary = "REJECTED_STATIONARY"
    case rejectedNoise = "REJECTED_NOISE"
    case rejectedImplausibleJump = "REJECTED_IMPLAUSIBLE_JUMP"
    case ignoredNotRunning = "IGNORED_NOT_RUNNING"
    case ignoredNoAnchor = "IGNORED_NO_ANCHOR"
    /// Niveau runtime : relecture d'un échantillon déjà traité.
    case ignoredDuplicate = "IGNORED_DUPLICATE"
    /// Niveau runtime : aucun échantillon exploitable au tick.
    case ignoredNoSample = "IGNORED_NO_SAMPLE"
}
