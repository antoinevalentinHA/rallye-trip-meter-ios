// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

/// Écriture décimale des nombres, identique à celle de la référence Android.
///
/// `String(format:)` arrondit la valeur binaire exacte ; Java arrondit au plus proche
/// (moitié vers le haut) l'écriture décimale la plus courte. Les deux diffèrent sur
/// des valeurs affichées réelles (12 845 m → 12,85 km exigé par TripDisplay §35).
/// Aucune dépendance à la locale.
public enum DecimalNotation {
    /// Chiffres significatifs et exposant : valeur = 0,d₁d₂d₃… × 10^exponent.
    private struct Digits {
        var isNegative: Bool
        var digits: [UInt8]
        var exponent: Int
    }

    private static func decompose(_ value: Double) -> Digits {
        // `description` fournit l'écriture la plus courte qui redonne la valeur.
        var mantissa: [UInt8] = []
        var pointIndex: Int?
        var exponent = 0
        let text = Array(value.magnitude.description.utf8)
        var index = 0
        while index < text.count {
            let byte = text[index]
            switch byte {
            case UInt8(ascii: "."): pointIndex = mantissa.count
            case UInt8(ascii: "e"):
                exponent = Int(String(decoding: text[(index + 1)...], as: UTF8.self)) ?? 0
                index = text.count
            default: mantissa.append(byte - UInt8(ascii: "0"))
            }
            index += 1
        }
        exponent += pointIndex ?? mantissa.count
        while mantissa.count > 1, mantissa.first == 0 {
            mantissa.removeFirst()
            exponent -= 1
        }
        while mantissa.count > 1, mantissa.last == 0 { mantissa.removeLast() }
        if mantissa == [0] { exponent = 1 }
        return Digits(isNegative: value.sign == .minus, digits: mantissa, exponent: exponent)
    }

    /// Équivalent de `String.format(Locale.US, "%.<decimals>f", value)`.
    public static func fixed(_ value: Double, decimals: Int) -> String {
        guard value.isFinite else { return value.isNaN ? "NaN" : (value < 0 ? "-Infinity" : "Infinity") }
        var parts = decompose(value)
        let kept = parts.exponent + decimals
        if kept < 0 {
            parts.digits = [0]
            parts.exponent = 1
        } else if kept < parts.digits.count {
            let roundsUp = parts.digits[kept] >= 5
            parts.digits.removeSubrange(kept...)
            if roundsUp {
                var index = kept - 1
                while index >= 0, parts.digits[index] == 9 {
                    parts.digits[index] = 0
                    index -= 1
                }
                if index >= 0 {
                    parts.digits[index] += 1
                } else {
                    parts.digits.insert(1, at: 0)
                    parts.exponent += 1
                }
            }
        }
        func digit(_ position: Int) -> Character {
            let known = parts.digits.indices.contains(position) ? parts.digits[position] : 0
            return Character(UnicodeScalar(UInt8(ascii: "0") + known))
        }
        var text = parts.isNegative ? "-" : ""
        if parts.exponent <= 0 {
            text.append("0")
        } else {
            for position in 0..<parts.exponent { text.append(digit(position)) }
        }
        if decimals > 0 {
            text.append(".")
            for place in 0..<decimals {
                let position = parts.exponent + place
                text.append(position < 0 ? "0" : digit(position))
            }
        }
        return text
    }

    /// Équivalent de `Double.toString` (JDK 19 et suivants).
    public static func javaDescription(_ value: Double) -> String {
        guard value.isFinite else { return value.isNaN ? "NaN" : (value < 0 ? "-Infinity" : "Infinity") }
        if value == 0 { return value.sign == .minus ? "-0.0" : "0.0" }
        let parts = decompose(value)
        let sign = parts.isNegative ? "-" : ""
        let digits = parts.digits.map { Character(UnicodeScalar(UInt8(ascii: "0") + $0)) }
        if value.magnitude >= 1e-3, value.magnitude < 1e7 {
            if parts.exponent <= 0 {
                return sign + "0." + String(repeating: "0", count: -parts.exponent) + String(digits)
            }
            let whole = digits.prefix(parts.exponent)
            let padding = String(repeating: "0", count: parts.exponent - whole.count)
            let fraction = digits.dropFirst(parts.exponent)
            return sign + String(whole) + padding + "." + (fraction.isEmpty ? "0" : String(fraction))
        }
        let fraction = digits.dropFirst()
        return sign + String(digits[0]) + "." + (fraction.isEmpty ? "0" : String(fraction))
            + "E\(parts.exponent - 1)"
    }

    /// Équivalent de `kotlin.math.roundToInt` pour une valeur finie : moitié vers +∞.
    public static func rounded(_ value: Double) -> Int {
        let floor = value.rounded(.down)
        return Int(value - floor >= 0.5 ? floor + 1 : floor)
    }
}
