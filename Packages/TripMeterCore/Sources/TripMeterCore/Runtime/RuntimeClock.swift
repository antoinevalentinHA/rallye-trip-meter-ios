// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

import Foundation

/// Horloge murale (horodatage des fichiers, fraîcheur d'une position) et horloge
/// monotone (perte GPS, vitesse périmée, espacement des sauvegardes) : LE-15.
public protocol RuntimeClock {
    var wallMillis: Int64 { get }
    var monotonicMillis: Int64 { get }
}

public struct SystemClock: RuntimeClock, Sendable {
    private let origin = ContinuousClock.now

    public init() {}

    public var wallMillis: Int64 { Int64((Date().timeIntervalSince1970 * 1000).rounded(.down)) }

    /// `ContinuousClock` avance aussi pendant la veille : une suspension de
    /// l'application est donc bien vue comme un silence.
    public var monotonicMillis: Int64 {
        let elapsed = (ContinuousClock.now - origin).components
        return elapsed.seconds * 1000 + elapsed.attoseconds / 1_000_000_000_000_000
    }
}
