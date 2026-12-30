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
        VStack(spacing: 10) {
            topBar
            partialCard.layoutPriority(1)
            ValueCard(label: "TOTAL", value: model.display.totalText, emphasis: .secondary)
                .accessibilityIdentifier("total")
            ValueCard(label: "VITESSE", value: model.display.speedText, emphasis: .tertiary)
                .accessibilityIdentifier("speed")
            StatusBar(model: model)
            corrections(height: 72)
            sessionButton(height: 72)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    private var landscape: some View {
        VStack(spacing: 6) {
            topBar
            GeometryReader { geometry in
                HStack(spacing: 12) {
                    partialCard.frame(width: (geometry.size.width - 12) * 0.56)
                    VStack(spacing: 8) {
                        HStack(spacing: 8) {
                            ValueCard(label: "TOTAL", value: model.display.totalText, emphasis: .secondary)
                                .accessibilityIdentifier("total")
                            ValueCard(label: "VITESSE", value: model.display.speedText, emphasis: .tertiary)
                                .accessibilityIdentifier("speed")
                        }
                        StatusBar(model: model)
                        corrections(height: 64)
                        sessionButton(height: 60)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .padding(.bottom, 6)
    }

    // MARK: - Éléments

    private var topBar: some View {
        HStack(spacing: 10) {
            NoticeBanner(notice: Notice(model))
            Spacer(minLength: 0)
            if let calibration = model.display.calibrationText {
                Text(calibration)
                    .font(.subheadline.weight(.bold).monospacedDigit())
                    .foregroundStyle(Palette.label)
                    .fixedSize()
                    .accessibilityIdentifier("calibrationBadge")
            }
            optionsMenu
        }
        .frame(height: 40)
    }

    private var optionsMenu: some View {
        Menu {
            Button("Terminer la session", role: .destructive) { model.prompt = .stop }
                .disabled(model.isStopped)
            Button("Réinitialiser total") { model.prompt = .resetTotal }
            Button("Nouveau parcours") { model.prompt = .newRun }
            Divider()
            Button("Calibration") { sheet = .calibration }
            Button("Traces") { sheet = .traces }
                .disabled(!model.isStopped)
        } label: {
            Label("OPTIONS", systemImage: "ellipsis.circle")
                .font(.subheadline.weight(.bold))
                .frame(minWidth: 44, minHeight: 40)
        }
        .menuOrder(.fixed)
        .accessibilityIdentifier("options")
    }

    private var partialCard: some View {
        Button { model.perform(.resetPartial) } label: {
            ValueCard(
                label: "PARTIEL", value: model.display.partialText, emphasis: .primary,
                hint: "TOUCHER = REMISE À ZÉRO"
            )
        }
        .buttonStyle(PressableStyle())
        .sensoryFeedback(.success, trigger: model.readout.partialDistanceMeters) { $1 == 0 && $0 > 0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Partiel")
        .accessibilityValue(model.display.partialText)
        .accessibilityHint("Remet le partiel à zéro")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("partial")
    }

    private func corrections(height: CGFloat) -> some View {
        VStack(spacing: 4) {
            Text("CORRIGER LE PARTIEL (MÈTRES)")
                .font(.caption2.weight(.bold))
                .foregroundStyle(Palette.label)
                .lineLimit(1)
                .accessibilityHidden(true)
            HStack(spacing: 8) {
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

    private func sessionButton(height: CGFloat) -> some View {
        Button { model.perform(.sessionAction) } label: {
            Text(model.display.sessionActionText)
                .font(.title.weight(.heavy))
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .foregroundStyle(Palette.onAccent)
                .background(Palette.accent, in: .rect(cornerRadius: 18))
        }
        .buttonStyle(PressableStyle())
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
            "Sans accès à la position, aucune distance ne peut être mesurée. Autorisez la position « Lorsque l’app est active »."
        case .preciseLocationRequired:
            "La position approximative est imprécise de plusieurs kilomètres. Activez « Position exacte » pour mesurer une distance."
        }
    }
}
