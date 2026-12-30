// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

/// Coefficient utilisateur de calibration : correction d'affichage uniquement (I-SEP).
///
/// Porté en millièmes entiers pour que les pas ±0,001 et ±0,010 soient exacts.
public struct CalibrationCoefficient: Equatable, Sendable {
    public static let neutral = CalibrationCoefficient(perMille: 1000)
    public static let allowedPerMille = 900...1100

    public let perMille: Int

    public init(perMille: Int) {
        self.perMille = min(max(perMille, Self.allowedPerMille.lowerBound), Self.allowedPerMille.upperBound)
    }

    public var value: Double { Double(perMille) / 1000.0 }

    public var isActive: Bool { perMille != 1000 }

    /// Trois décimales, séparateur point : `1.015`.
    public var text: String {
        let fraction = String(perMille % 1000)
        return "\(perMille / 1000)." + String(repeating: "0", count: 3 - fraction.count) + fraction
    }

    public func adjusted(byPerMille step: Int) -> CalibrationCoefficient {
        CalibrationCoefficient(perMille: perMille + step)
    }
}
