// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

import SwiftUI
import TripMeterCore

/// Valeur mesurée. La taille des chiffres découle de la place disponible, à largeur
/// constante, pour que l'œil les retrouve toujours au même endroit.
struct ValueCard: View {
    enum Emphasis {
        case primary, secondary, tertiary

        /// Nombre de caractères réservés : évite qu'un chiffre de plus change la taille,
        /// et garantit au partiel les plus gros chiffres de l'écran (TD-04).
        var reservedCharacters: Int {
            switch self {
            case .primary: 5
            case .secondary: 7
            case .tertiary: 5
            }
        }

        var heightRatio: CGFloat { self == .primary ? 0.66 : 0.58 }
    }

    let label: String
    let value: String
    let emphasis: Emphasis
    var hint: String?
    /// Libellé et valeur côte à côte, quand la hauteur manque.
    var isRow = false

    private static let unitScale: CGFloat = 0.42
    private static let digitWidth: CGFloat = 0.62

    var body: some View {
        let layout = isRow ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 0))
        layout {
            Text(label)
                .font((emphasis == .primary ? Font.headline : .subheadline).weight(.bold))
                .foregroundStyle(Palette.label)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: isRow ? nil : .infinity, alignment: .leading)
            GeometryReader { geometry in
                valueText(size: fontSize(in: geometry.size))
                    .foregroundStyle(Palette.value)
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
                    .frame(width: geometry.size.width, height: geometry.size.height)
            }
            if let hint {
                Text(hint)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Palette.label)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .padding(.horizontal, emphasis == .primary ? 16 : 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.card, in: .rect(cornerRadius: 18))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label.capitalized)
        .accessibilityValue(value == "—" ? "inconnue" : value)
        .accessibilityAddTraits(.updatesFrequently)
    }

    private var parts: (number: String, unit: String?) {
        let pieces = value.split(separator: " ", maxSplits: 1).map(String.init)
        return (pieces.first ?? value, pieces.count > 1 ? pieces[1] : nil)
    }

    private func fontSize(in size: CGSize) -> CGFloat {
        let characters = CGFloat(max(parts.number.count, emphasis.reservedCharacters))
        let unitCharacters = CGFloat(parts.unit?.count ?? 0) + 0.5
        let widthInEms = Self.digitWidth * characters + Self.digitWidth * unitCharacters * Self.unitScale
        return max(12, min(size.height * emphasis.heightRatio * 1.3, size.width / widthInEms))
    }

    private func valueText(size: CGFloat) -> Text {
        let number = Text(parts.number)
            .font(.system(size: size, weight: .bold).monospacedDigit())
        guard let unit = parts.unit else { return number }
        return number + Text(" \(unit)").font(.system(size: size * Self.unitScale, weight: .bold))
    }
}

struct CorrectionButton: View {
    let label: String
    let spoken: String
    let height: CGFloat
    let action: () -> Void
    @State private var taps = 0

    var body: some View {
        Button {
            taps += 1
            action()
        } label: {
            Text(label)
                .font(.title2.weight(.heavy).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .foregroundStyle(Palette.onCorrection)
                .background(Palette.correction, in: .rect(cornerRadius: 16))
        }
        .buttonStyle(PressableStyle())
        .sensoryFeedback(.impact, trigger: taps)
        .accessibilityLabel(spoken)
        .accessibilityInputLabels([label, spoken])
        .accessibilityIdentifier("correction\(label)")
    }
}

/// Retour visuel immédiat, sans animation (TD-20).
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(.rect(cornerRadius: 18))
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// État du signal : texte et symbole, jamais la couleur seule.
struct GpsStatus: View {
    let model: AppModel

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 0) {
                Text(model.display.signalText).font(.subheadline.weight(.bold))
                if let accuracy = model.display.accuracyText {
                    Text(accuracy).font(.caption.monospacedDigit())
                }
            }
        } icon: {
            Image(systemName: style.symbol)
        }
        .lineLimit(1)
        .fixedSize()
        .foregroundStyle(style.color)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("gpsStatus")
    }

    private var style: (symbol: String, color: Color) {
        switch model.readout.signal {
        case .unknown: ("location.slash", Palette.label)
        case .searching: ("magnifyingglass", Palette.caution)
        case .ok: ("location.fill", Palette.good)
        case .degraded: ("location", Palette.caution)
        case .invalid: ("exclamationmark.triangle.fill", Palette.failure)
        case .lost: ("location.slash.fill", Palette.failure)
        }
    }
}

struct SessionStatus: View {
    let model: AppModel

    var body: some View {
        Text(model.display.sessionText)
            .font(.subheadline.weight(.bold))
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(model.readout.sessionState == .paused ? Palette.caution : Palette.value)
            .accessibilityIdentifier("sessionStatus")
    }
}

/// Ce que l'utilisateur doit savoir en priorité : d'abord ce qui empêche de mesurer,
/// puis ce qui menace les compteurs, enfin ce qui s'est passé.
enum Notice: String {
    case accessDenied = "GPS NON AUTORISÉ"
    case preciseLocationRequired = "POSITION EXACTE REQUISE"
    case measurementSuspended = "DISTANCE NON MESURÉE"
    case persistenceFailure = "ERREUR SAUVEGARDE"
    case unreadableState = "SAUVEGARDE ILLISIBLE"
    case interruptedSession = "SESSION INTERROMPUE"
    case missingDistance = "DISTANCE INCOMPLÈTE"
    case uncertainDistance = "DISTANCE INCERTAINE"
    case paused = "SESSION EN PAUSE"
    case unreadableCalibration = "CALIBRATION ILLISIBLE"
    case logInterrupted = "JOURNAL INTERROMPU"

    @MainActor
    init?(_ model: AppModel) {
        let readout = model.readout
        let candidates: [(Notice, Bool)] = [
            (.accessDenied, model.access == .denied),
            (.preciseLocationRequired, model.access == .reduced),
            (.measurementSuspended, model.display.isMeasurementSuspended),
            (.persistenceFailure, model.hasPersistenceFailure),
            (.unreadableState, readout.incident == .unreadableState),
            (.interruptedSession, readout.incident == .interruptedSession),
            (.missingDistance, readout.incident == .missingDistance),
            (.uncertainDistance, readout.isDistanceUncertain),
            (.paused, readout.sessionState == .paused),
            (.unreadableCalibration, model.isCalibrationUnreadable),
            (.logInterrupted, readout.isLogInterrupted),
        ]
        guard let first = candidates.first(where: \.1) else { return nil }
        self = first.0
    }

    /// La pause est un choix de l'utilisateur, pas un défaut.
    var isFault: Bool { self != .paused }
}

/// Emplacement fixe : une alerte ne déplace ni ne masque les compteurs (TD-09).
struct NoticeBanner: View {
    let notice: Notice?

    var body: some View {
        ZStack {
            if let notice {
                let foreground = notice.isFault ? Palette.onFailure : Palette.onCaution
                let background = notice.isFault ? Palette.failure : Palette.caution
                Label(notice.rawValue, systemImage: notice.isFault ? "exclamationmark.triangle.fill" : "pause.circle.fill")
                    .font(.subheadline.weight(.heavy))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .foregroundStyle(foreground)
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .background(background, in: .capsule)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(notice.rawValue)
                    .accessibilityIdentifier("notice")
            }
        }
        .onChange(of: notice) { _, notice in
            guard let notice else { return }
            AccessibilityNotification.Announcement(notice.rawValue.capitalized).post()
        }
    }
}
