// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Antoine VALENTIN

import SwiftUI
import TripMeterCore

/// Traces des sessions terminées. Accessible uniquement session arrêtée : aucune trace
/// n'est consultable en roulant (contrat fonctionnel, « Interdiction ferme »).
struct TraceListView: View {
    let model: AppModel
    @State private var traces: [SessionTraceArchive.TraceFile]?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let traces, !traces.isEmpty {
                    List {
                        Section {
                            ForEach(traces, content: row)
                        } footer: {
                            Text("Fichiers › Sur mon iPhone › Rallye Trip Meter permet de copier ou de supprimer les traces.")
                        }
                    }
                } else if traces == nil || model.pendingPublications > 0 {
                    ProgressView()
                } else {
                    ContentUnavailableView(
                        "Aucune trace", systemImage: "point.topleft.down.to.point.bottomright.curvepath",
                        description: Text("Aucune trace enregistrée pour le moment. Terminez une session pour générer une trace.")
                    )
                }
            }
            .safeAreaInset(edge: .bottom) {
                if model.unpublishedLogs > 0 {
                    Label("\(model.unpublishedLogs) session(s) en attente : enregistrement impossible, nouvel essai au prochain lancement.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Palette.failure)
                        .padding()
                }
            }
            .navigationTitle("Traces")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: SessionTraceArchive.TraceFile.self) { trace in
                TraceDetailView(archive: model.archive, trace: trace)
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fermer") { dismiss() } }
            }
        }
        .tint(Palette.accent)
        .task(id: model.pendingPublications) {
            let archive = model.archive
            traces = await Task.detached { archive.traces() }.value
        }
    }

    private func row(_ trace: SessionTraceArchive.TraceFile) -> some View {
        NavigationLink(value: trace) {
            VStack(alignment: .leading) {
                Text(trace.displayName).font(.headline)
                Text(TraceFormat.date(trace.startedAt))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct TraceDetailView: View {
    let archive: SessionTraceArchive
    let trace: SessionTraceArchive.TraceFile
    @State private var track: GpxTrack?

    var body: some View {
        Group {
            if let track {
                content(track)
            } else {
                ProgressView()
            }
        }
        .navigationTitle(trace.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                ShareLink(items: archive.files(of: trace))
                    .accessibilityLabel("Exporter")
                    .accessibilityIdentifier("exportTrace")
            }
        }
        .task {
            let (archive, trace) = (archive, trace)
            track = await Task.detached { archive.track(of: trace) }.value
        }
    }

    private func content(_ track: GpxTrack) -> some View {
        VStack(spacing: 12) {
            if track.points.count >= 2 {
                TrackShape(track: track)
                    .padding(8)
                    .background(Palette.card, in: .rect(cornerRadius: 18))
                    .accessibilityElement()
                    .accessibilityLabel("Forme du parcours, sans carte")
                    .accessibilityIdentifier("trackShape")
            } else {
                ContentUnavailableView(
                    "Trace inexploitable", systemImage: "exclamationmark.triangle",
                    description: Text("Pas assez de points pour tracer un parcours.")
                )
            }
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 6) {
                row("Points", "\(track.points.count)")
                row("Début", track.startTimeMillis.map(TraceFormat.date) ?? "—")
                row("Fin", track.endTimeMillis.map(TraceFormat.date) ?? "—")
                row("Durée", track.durationMillis.map(TraceFormat.duration) ?? "—")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding()
        .dynamicTypeSize(...DynamicTypeSize.accessibility1) // au-delà, plus de place pour le tracé
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(value).monospacedDigit()
        }
    }
}

/// Polyligne seule, sans fond cartographique, début et fin marqués de formes distinctes.
private struct TrackShape: View {
    let track: GpxTrack

    var body: some View {
        Canvas { context, size in
            let points = TrackProjection(track.points).points(in: size)
            guard let first = points.first, let last = points.last else { return }
            var path = Path()
            path.addLines(points)
            context.stroke(path, with: .color(Palette.accent), style: StrokeStyle(lineWidth: 3, lineJoin: .round))
            let radius: CGFloat = 6
            context.fill(
                Path(ellipseIn: CGRect(x: first.x - radius, y: first.y - radius, width: 2 * radius, height: 2 * radius)),
                with: .color(Palette.good)
            )
            context.fill(
                Path(CGRect(x: last.x - radius, y: last.y - radius, width: 2 * radius, height: 2 * radius)),
                with: .color(Palette.failure)
            )
        }
    }
}

/// Projection locale conservant les proportions : un degré de longitude est ramené à sa
/// longueur réelle à la latitude du parcours.
struct TrackProjection {
    private let positions: [CGPoint]
    static let marginRatio = 0.08

    init(_ track: [GpxTrackPoint]) {
        let latitudes = track.map(\.latitude)
        let middle = ((latitudes.min() ?? 0) + (latitudes.max() ?? 0)) / 2
        let longitudeScale = cos(middle * .pi / 180)
        positions = track.map { CGPoint(x: $0.longitude * longitudeScale, y: -$0.latitude) }
    }

    func points(in size: CGSize) -> [CGPoint] {
        let xs = positions.map(\.x)
        let ys = positions.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return [] }
        let usable = CGSize(
            width: size.width * (1 - 2 * Self.marginRatio), height: size.height * (1 - 2 * Self.marginRatio)
        )
        let span = max((maxX - minX) / usable.width, (maxY - minY) / usable.height)
        let scale = span > 0 ? 1 / span : 0 // parcours immobile : un point au centre
        return positions.map {
            CGPoint(
                x: size.width / 2 + ($0.x - (minX + maxX) / 2) * scale,
                y: size.height / 2 + ($0.y - (minY + maxY) / 2) * scale
            )
        }
    }
}

enum TraceFormat {
    static func date(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        formatter.dateFormat = "dd/MM/yyyy HH:mm"
        return formatter.string(from: date)
    }

    static func date(_ epochMillis: Int64) -> String {
        date(Date(timeIntervalSince1970: Double(epochMillis) / 1000))
    }

    static func duration(_ millis: Int64) -> String {
        let seconds = max(0, millis / 1000)
        let (hours, minutes, rest) = (seconds / 3600, seconds / 60 % 60, seconds % 60)
        let tail = String(format: "%02ds", Int(rest))
        return hours > 0 ? "\(hours)h\(String(format: "%02d", Int(minutes)))m\(tail)" : "\(minutes)m\(tail)"
    }
}
