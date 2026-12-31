// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

import SwiftUI
import TripMeterCore

/// Réglage du coefficient. Il corrige l'affichage des distances, jamais la mesure.
struct CalibrationView: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Coefficient") {
                        Text(model.calibration.text)
                            .font(.title.weight(.bold).monospacedDigit())
                            .foregroundStyle(Palette.value)
                            .accessibilityIdentifier("coefficient")
                    }
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: textSize.isAccessibilitySize ? 2 : 4),
                        spacing: 8
                    ) {
                        step(-10, "−0.010")
                        step(-1, "−0.001")
                        step(1, "+0.001")
                        step(10, "+0.010")
                    }
                } footer: {
                    Text("Coefficient = distance de référence ÷ distance mesurée. Il corrige l’affichage du partiel et du total ; la mesure enregistrée reste inchangée.")
                }
                Section {
                    Button("Réinitialiser", role: .destructive) { model.resetCalibration() }
                        .disabled(!model.calibration.isActive)
                }
            }
            .navigationTitle("Calibration")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fermer") { dismiss() } }
            }
        }
        .tint(Palette.accent)
    }

    private func step(_ perMille: Int, _ label: String) -> some View {
        Button { model.adjustCalibration(byPerMille: perMille) } label: {
            Text(label)
                .font(.headline.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity, minHeight: 52)
                .foregroundStyle(Palette.onCorrection)
                .background(Palette.correction, in: .rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }
}
