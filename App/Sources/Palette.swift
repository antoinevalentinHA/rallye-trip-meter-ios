// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

import SwiftUI
import UIKit

/// Couleurs de la version Android (Material 3, violet), avec des chiffres plus
/// contrastés : le contrat d'affichage proscrit le gris clair sur gris moyen (§19).
enum Palette {
    static let background = dynamic(light: 0xFEF7FF, dark: 0x141218)
    static let card = dynamic(light: 0xE7E0EC, dark: 0x2B2930)
    static let value = dynamic(light: 0x1D1B20, dark: 0xFFFFFF)
    static let label = dynamic(light: 0x49454F, dark: 0xCAC4D0)
    static let accent = dynamic(light: 0x6650A4, dark: 0xD0BCFF)
    static let onAccent = dynamic(light: 0xFFFFFF, dark: 0x381E72)
    static let correction = dynamic(light: 0xCBBBE8, dark: 0x5A5270)
    static let onCorrection = dynamic(light: 0x1D192B, dark: 0xFFFFFF)
    static let good = dynamic(light: 0x1B6B2F, dark: 0x7FDB92)
    static let caution = dynamic(light: 0x8A5000, dark: 0xFFB95C)
    static let onCaution = dynamic(light: 0xFFFFFF, dark: 0x452B00)
    static let failure = dynamic(light: 0xB3261E, dark: 0xFFB4AB)
    static let onFailure = dynamic(light: 0xFFFFFF, dark: 0x601410)

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(rgb: dark) : UIColor(rgb: light) })
    }
}

private extension UIColor {
    convenience init(rgb: UInt32) {
        func channel(_ shift: UInt32) -> CGFloat { CGFloat((rgb >> shift) & 0xFF) / 255 }
        self.init(red: channel(16), green: channel(8), blue: channel(0), alpha: 1)
    }
}
