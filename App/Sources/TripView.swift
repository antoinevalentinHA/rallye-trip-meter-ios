// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

import SwiftUI
import TripMeterCore

/// Écran principal. Tout tient sans défilement, dans les deux orientations.
struct TripView: View {
    enum Sheet: Identifiable {
        case calibration, traces
        var id: Self { self }
    }

    @Bindable var model: AppModel
    @State private var sheet: Sheet?
    @Environment(\.openURL) private var openURL

    var body: some View {
        GeometryReader { geometry in
            if geometry.size.width > geometry.size.height {
                landscape
            } else {
                portrait
            }
        }
        .background(Palette.background.ignoresSafeArea())
        // Les chiffres occupent déjà toute la place disponible ; au-delà de cette
        // taille de texte, les commandes sortiraient de l'écran.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .onChange(of: model.isStopped, initial: true) { _, isStopped in
            UIApplication.shared.isIdleTimerDisabled = !isStopped // TD-11
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .calibration: CalibrationView(model: model)
            case .traces: TraceListView(model: model)
            }
        }
        .alert(
            model.prompt?.title ?? "", isPresented: isPrompting, presenting: model.prompt,
            actions: promptActions, message: { Text($0.message) }
        )
    }

    // MARK: - Dispositions

    private var portrait: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                NoticeBanner(notice: Notice(model))
                Spacer(minLength: 0)
                options
            }
            .frame(height: 44)
            GeometryReader { geometry in
                let height = geometry.size.height - 16
                VStack(spacing: 8) {
                    partialCard.frame(height: height * 0.46)
                    totalCard.frame(height: height * 0.29)
                    speedCard(isRow: false).frame(height: height * 0.25)
                }
            }
            HStack(spacing: 8) {
                GpsStatus(model: model)
                Spacer(minLength: 0)
                calibrationBadge
                Spacer(minLength: 0)
                SessionStatus(model: model)
            }
            .padding(.horizontal, 12)
            .frame(height: 46)
            .background(Palette.card, in: .rect(cornerRadius: 14))
            corrections(height: 72)
            sessionButton(height: 72).padding(.top, 6)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    private var landscape: some View {
        VStack(spacing: 6) {
            HStack(spacing: 12) {
                GpsStatus(model: model)
                SessionStatus(model: model)
                NoticeBanner(notice: Notice(model))
                Spacer(minLength: 0)
                calibrationBadge
                options
            }
            .frame(height: 44)
            .dynamicTypeSize(...DynamicTypeSize.large)
            GeometryReader { geometry in
                HStack(spacing: 12) {
                    partialCard.frame(width: (geometry.size.width - 12) * 0.56)
                    VStack(spacing: 8) {
                        GeometryReader { values in
                            let height = values.size.height - 8
                            VStack(spacing: 8) {
                                totalCard.frame(height: height * 0.62)
                                speedCard(isRow: true).frame(height: height * 0.38)
                            }
                        }
                        corrections(height: 60)
                        sessionButton(height: 56)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .padding(.bottom, 6)
    }

    // MARK: - Éléments

    private var options: some View {
        OptionsMenu(isStopped: model.isStopped, model: model, sheet: $sheet).equatable()
    }

    @ViewBuilder
    private var calibrationBadge: some View {
        if let calibration = model.display.calibrationText {
            Text(calibration)
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(Palette.label)
                .fixedSize()
                .accessibilityIdentifier("calibrationBadge")
        }
    }

    private var partialCard: some View {
        let card = ValueCard(
            label: "PARTIEL", value: model.display.partialText, emphasis: .primary, hint: "TOUCHER = REMISE À ZÉRO"
        )
        let button = Button { model.perform(.resetPartial) } label: { card }
            .buttonStyle(PressableStyle())
            .sensoryFeedback(.success, trigger: model.readout.partialDistanceMeters) { (old: Double, new: Double) in
                new == 0 && old > 0
            }
        return button
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Partiel")
            .accessibilityValue(model.display.partialText)
            .accessibilityHint("Remet le partiel à zéro")
            .accessibilityAddTraits(.isButton)
            .accessibilityAddTraits(.updatesFrequently)
            .accessibilityAction { model.perform(.resetPartial) }
            .accessibilityIdentifier("partial")
    }

    private var totalCard: some View {
        ValueCard(label: "TOTAL", value: model.display.totalText, emphasis: .secondary)
            .accessibilityIdentifier("total")
    }

    private func speedCard(isRow: Bool) -> some View {
        ValueCard(label: "VITESSE", value: model.display.speedText, emphasis: .tertiary, isRow: isRow)
            .accessibilityIdentifier("speed")
    }

    private func corrections(height: CGFloat) -> some View {
        VStack(spacing: 4) {
            Text("CORRIGER LE PARTIEL (MÈTRES)")
                .font(.caption2.weight(.bold))
                .foregroundStyle(Palette.label)
                .lineLimit(1)
                .accessibilityHidden(true)
            HStack(spacing: 10) {
                CorrectionButton(label: "−100", spoken: "Partiel moins cent mètres", height: height) {
                    model.perform(.adjustPartialMinus100)
                }
                CorrectionButton(label: "−10", spoken: "Partiel moins dix mètres", height: height) {
                    model.perform(.adjustPartialMinus10)
                }
                CorrectionButton(label: "+10", spoken: "Partiel plus dix mètres", height: height) {
                    model.perform(.adjustPartialPlus10)
                }
                CorrectionButton(label: "+100", spoken: "Partiel plus cent mètres", height: height) {
                    model.perform(.adjustPartialPlus100)
                }
            }
        }
    }

    /// PAUSE est plus discret : la commande pleine est celle qui fait compter.
    private func sessionButton(height: CGFloat) -> some View {
        let isRunning = model.readout.sessionState == .running
        let foreground = isRunning ? Palette.accent : Palette.onAccent
        let background = isRunning ? Palette.card : Palette.accent
        let label = Label(model.display.sessionActionText, systemImage: isRunning ? "pause.fill" : "play.fill")
            .font(.title.weight(.heavy))
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .foregroundStyle(foreground)
            .background(background, in: .rect(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(Palette.accent, lineWidth: 2) }
        return Button { model.perform(.sessionAction) } label: { label }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(model.display.sessionActionText)
        .accessibilityIdentifier("sessionAction")
    }

    // MARK: - Confirmations

    private var isPrompting: Binding<Bool> {
        Binding { model.prompt != nil } set: { if !$0 { model.prompt = nil } }
    }

    @ViewBuilder
    private func promptActions(_ prompt: AppModel.Prompt) -> some View {
        switch prompt {
        case .stop:
            Button("Terminer", role: .destructive) { model.perform(.stop) }
            Button("Annuler", role: .cancel) {}
        case .resetTotal:
            Button("Réinitialiser", role: .destructive) { model.perform(.resetTotal) }
            Button("Annuler", role: .cancel) {}
        case .newRun:
            Button("Nouveau parcours", role: .destructive) { model.perform(.newRun) }
            Button("Annuler", role: .cancel) {}
        case .locationDenied, .preciseLocationRequired:
            Button("Ouvrir Réglages") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            Button("Annuler", role: .cancel) {}
        }
    }
}

/// Ne dépend que de l'arrêt de la session : reconstruit à chaque rafraîchissement des
/// compteurs, le menu ouvert perdrait le doigt de l'utilisateur en roulant.
private struct OptionsMenu: View, Equatable {
    let isStopped: Bool
    let model: AppModel
    @Binding var sheet: TripView.Sheet?

    nonisolated static func == (one: OptionsMenu, other: OptionsMenu) -> Bool { one.isStopped == other.isStopped }

    var body: some View {
        Menu {
            Button("Terminer la session", role: .destructive) { model.prompt = .stop }
                .disabled(isStopped)
            Button("Réinitialiser total") { model.prompt = .resetTotal }
            Button("Nouveau parcours") { model.prompt = .newRun }
            Divider()
            Button("Calibration") { sheet = .calibration }
            Button("Traces") { sheet = .traces }
                .disabled(!isStopped)
        } label: {
            Label("OPTIONS", systemImage: "ellipsis.circle")
                .font(.subheadline.weight(.bold))
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .menuOrder(.fixed)
        .accessibilityIdentifier("options")
    }
}

private extension AppModel.Prompt {
    var title: String {
        switch self {
        case .stop: "Terminer la session ?"
        case .resetTotal: "Réinitialiser le total ?"
        case .newRun: "Démarrer un nouveau parcours ?"
        case .locationDenied: "GPS non autorisé"
        case .preciseLocationRequired: "Position précise requise"
        }
    }

    var message: String {
        switch self {
        case .stop: "La session sera arrêtée. La distance sera figée."
        case .resetTotal: "Le total sera remis à zéro. Le partiel sera conservé."
        case .newRun: "Le total et le partiel seront remis à zéro. La session en cours est conservée."
        case .locationDenied:
            "Sans accès à la position, aucune distance ne peut être mesurée. Autorisez la position « Lorsque l’app est active ». Si le service de localisation est coupé, rétablissez-le dans Confidentialité et sécurité."
        case .preciseLocationRequired:
            "La position approximative est imprécise de plusieurs kilomètres. Activez « Position exacte » pour mesurer une distance."
        }
    }
}
