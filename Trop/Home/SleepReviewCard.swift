//
//  SleepReviewCard.swift
//  Trop
//
//  La mañana despues de dormir con musica: una tarjeta en Inicio para repasar lo que se marco "de dormir" anoche y quitar lo que no toque.
//  Se quita al revisarlo o con la X, y no vuelve hasta que haya otra noche con canciones marcadas.
//

import Combine
import SwiftUI

enum SleepReview {
    private static let reviewedKey = "sleepFilter.reviewedDay.v1"

    /// Lo marcado anoche (de ayer a las 18:00 a hoy a las 12:00), lo ultimo primero. Vacio si ya se reviso hoy, si la sesion sigue en marcha
    /// o si aun no son las 6:00.
    static func pending() -> [SleepMark] {
        let now = Date()
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        guard calendar.component(.hour, from: now) >= 6, !SleepSession.shared.isActive,
              UserDefaults.standard.double(forKey: reviewedKey) < today.timeIntervalSince1970 else { return [] }
        let from = today.addingTimeInterval(-6 * 3600).timeIntervalSince1970
        let to = today.addingTimeInterval(12 * 3600).timeIntervalSince1970
        let lastNight = SleepFilter.shared.allMarks.filter { mark in
            let date = mark.date ?? 0
            return date >= from && date < to
        }
        return Array(lastNight.reversed())
    }

    static func markReviewed() {
        UserDefaults.standard.set(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970, forKey: reviewedKey)
    }
}

struct SleepReviewCard: View {
    /// Con un chip elegido la tarjeta no sale.
    let hidden: Bool

    @Environment(\.scenePhase) private var scenePhase
    @State private var pending: [SleepMark] = []
    /// Copia fija para la hoja: lo que se quite sigue en la lista, para poder deshacerlo.
    @State private var reviewing: [SleepMark] = []
    @State private var showReview = false

    var body: some View {
        // El contenedor esta siempre: de el cuelgan la hoja y el volver a mirar.
        VStack(spacing: 0) {
            if !hidden, !pending.isEmpty {
                card
            }
        }
        .onAppear { refresh() }
        // La app puede seguir viva toda la noche: hay que volver a mirar al traerla delante.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refresh() }
        }
        .onReceive(SleepSession.shared.objectWillChange) { _ in refresh() }
        .sheet(isPresented: $showReview, onDismiss: finish) {
            SleepReviewSheet(songs: reviewing)
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                IconTile(symbol: "moon.stars.fill", color: SonarPalette.purple, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Marked for sleeping last night")
                        .font(.headline)
                        .lineLimit(2)
                    Text(CountText.songs(pending.count))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button {
                    SleepReview.markReviewed()
                    withAnimation { pending = [] }
                } label: {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)
            }
            HStack(spacing: -10) {
                ForEach(Array(pending.prefix(6))) { mark in
                    AsyncImageView(url: ArtworkURLs.fallback(for: mark.id))
                        .frame(width: 40, height: 40)
                        .clipShape(Circle())
                        .overlay(Circle().strokeBorder(SonarPalette.purple.opacity(0.7), lineWidth: 2))
                }
                Spacer(minLength: 16)
                Button {
                    reviewing = pending
                    showReview = true
                } label: {
                    Text("Review")
                        .fontWeight(.semibold)
                        .padding(.horizontal, 8)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .tint(SonarPalette.purple)
            }
        }
        .padding(14)
        .background(SonarPalette.purple.opacity(0.18), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func refresh() {
        pending = SleepReview.pending()
    }

    private func finish() {
        let removed = reviewing.filter { !SleepFilter.shared.isMarked($0.id) }.count
        PlaybackReport.record("dormir: revision de anoche: \(reviewing.count) marcadas, \(removed) quitadas")
        SleepReview.markReviewed()
        withAnimation { pending = [] }
    }
}

private struct SleepReviewSheet: View {
    let songs: [SleepMark]

    @Environment(\.dismiss) private var dismiss
    @State private var removed: Set<String> = []
    /// Las que quiza se marcaron sin querer, con el motivo.
    @State private var doubtful: [String: String] = [:]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(songs) { mark in
                        row(mark)
                    }
                } footer: {
                    Text("What you remove is not marked again on its own.")
                }
            }
            .navigationTitle("Last Night")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .task {
            let found = await SleepSuspicion.find()
            doubtful = Dictionary(found.map { ($0.id, $0.reason) }, uniquingKeysWith: { first, _ in first })
        }
    }

    private func row(_ mark: SleepMark) -> some View {
        let isRemoved = removed.contains(mark.id)
        return HStack(spacing: 12) {
            AsyncImageView(url: ArtworkURLs.fallback(for: mark.id))
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .opacity(isRemoved ? 0.35 : 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(mark.title)
                    .lineLimit(2)
                    .strikethrough(isRemoved)
                if !mark.artist.isEmpty {
                    Text(mark.artist)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if !isRemoved, let reason = doubtful[mark.id] {
                    Text(reason)
                        .font(.caption)
                        .foregroundStyle(SonarPalette.amber)
                        .lineLimit(2)
                }
            }
            .opacity(isRemoved ? 0.5 : 1)
            Spacer(minLength: 0)
            Button {
                if isRemoved {
                    SleepFilter.shared.mark(mark.song)
                    removed.remove(mark.id)
                } else {
                    SleepFilter.shared.unmark(mark.id)
                    removed.insert(mark.id)
                }
            } label: {
                Text(LocalizedStringKey(isRemoved ? "Undo" : "It's Not for Sleeping"))
                    .font(.footnote.weight(.semibold))
                    .multilineTextAlignment(.center)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .tint(isRemoved ? SonarPalette.purple : SonarPalette.coral)
        }
    }
}
