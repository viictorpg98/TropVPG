//
//  SleepReview.swift
//  Trop
//
//  La mañana despues de dormir con musica: una luna en la cabecera del Inicio para repasar lo que sono anoche marcado "de dormir" y quitar lo que no toque.
//  Se queda todo el dia (se puede abrir las veces que se quiera); se va a medianoche o al empezar otra sesion de dormir.
//

import Combine
import SwiftUI
import UIKit

enum SleepReview {
    /// El dia en que se abrio la lista: desde entonces la luna va sin numero.
    private static let seenKey = "sleepFilter.reviewedDay.v1"
    /// Lo quitado desde la lista, con su marca original: sigue en ella para poder recuperarlo.
    private static let removedKey = "sleepFilter.reviewRemoved.v1"
    /// Lo que ha sonado durmiendo (cancion y ultima vez): la luna sale tambien las noches en que no se marca nada nuevo.
    private static let heardKey = "sleepFilter.nightHeard.v1"

    /// Anoche: de ayer a las 18:00 a hoy a las 12:00.
    private static var lastNight: Range<Double> {
        let today = Calendar.current.startOfDay(for: Date())
        return today.addingTimeInterval(-6 * 3600).timeIntervalSince1970 ..< today.addingTimeInterval(12 * 3600).timeIntervalSince1970
    }

    /// Se apunta cada cancion que suena en una sesion de dormir (solo se guardan las ultimas 36 horas).
    @MainActor static func noteHeard(_ videoId: String) {
        let now = Date().timeIntervalSince1970
        var heard = heardTimes().filter { now - $0.value < 36 * 3600 }
        heard[videoId] = now
        UserDefaults.standard.set(heard, forKey: heardKey)
    }

    private static func heardTimes() -> [String: Double] {
        (UserDefaults.standard.dictionary(forKey: heardKey) as? [String: Double]) ?? [:]
    }

    /// Se marco anoche (no venia marcada de antes).
    static func isNew(_ mark: SleepMark) -> Bool {
        lastNight.contains(mark.date ?? 0)
    }

    /// Marcada anoche, o marcada de antes y ha sonado mientras dormias.
    private static func isFromLastNight(_ mark: SleepMark, heard: [String: Double]) -> Bool {
        isNew(mark) || (heard[mark.id] ?? 0) >= lastNight.lowerBound
    }

    /// Las canciones de dormir de anoche (tambien lo que ya se haya quitado desde la lista): primero las marcadas anoche y, dentro, lo ultimo primero.
    /// Se ve todo el dia: vacio antes de las 6:00, con la sesion de dormir en marcha o si ya se ha empezado otra desde el mediodia.
    static func songs() -> [SleepMark] {
        let window = lastNight
        guard Calendar.current.component(.hour, from: Date()) >= 6, !SleepSession.shared.isActive,
              SleepSession.lastStart < window.upperBound else { return [] }
        let heard = heardTimes()
        var byId: [String: SleepMark] = [:]
        for mark in removed() + SleepFilter.shared.allMarks where isFromLastNight(mark, heard: heard) {
            byId[mark.id] = mark
        }
        return byId.values.sorted { first, second in
            let firstIsNew = isNew(first)
            if firstIsNew != isNew(second) { return firstIsNew }
            return max(first.date ?? 0, heard[first.id] ?? 0) > max(second.date ?? 0, heard[second.id] ?? 0)
        }
    }

    static var isSeen: Bool {
        UserDefaults.standard.double(forKey: seenKey) >= Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
    }

    static func markSeen() {
        UserDefaults.standard.set(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970, forKey: seenKey)
    }

    static func remove(_ mark: SleepMark) {
        saveRemoved(removed().filter { $0.id != mark.id } + [mark])
        SleepFilter.shared.unmark(mark.id)
    }

    /// Vuelve con la fecha que tenia: si no, deshacerlo por la tarde lo haria salir como marcado la noche siguiente.
    static func restore(_ mark: SleepMark) {
        // Las marcas antiguas no tienen fecha: con 0 no pasan a contar como de anoche.
        SleepFilter.shared.mark(mark.song, date: mark.date ?? 0)
        saveRemoved(removed().filter { $0.id != mark.id })
    }

    private static func removed() -> [SleepMark] {
        guard let data = UserDefaults.standard.data(forKey: removedKey) else { return [] }
        return (try? JSONDecoder().decode([SleepMark].self, from: data)) ?? []
    }

    /// Solo se guarda lo de anoche.
    private static func saveRemoved(_ marks: [SleepMark]) {
        let heard = heardTimes()
        let recent = marks.filter { isFromLastNight($0, heard: heard) }
        if let data = try? JSONEncoder().encode(recent) { UserDefaults.standard.set(data, forKey: removedKey) }
    }
}

/// La luna de la cabecera del Inicio: sale cuando anoche dormiste con musica, con el numero de canciones marcadas anoche hasta que se abre la lista.
struct SleepReviewButton: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var songs: [SleepMark] = []
    @State private var seen = false
    /// Lo que se abrio, para apuntar al cerrar cuanto se quito.
    @State private var reviewing: [SleepMark] = []
    /// La hoja recibe la lista con su presentacion (con un interruptor aparte, la primera vez podia abrirse vacia).
    @State private var night: SleepReviewNight?

    var body: some View {
        // El contenedor esta siempre: de el cuelgan la hoja y el volver a mirar.
        HStack(spacing: 0) {
            if !songs.isEmpty {
                moon
            }
        }
        .onAppear { refresh() }
        // La app puede seguir viva toda la noche: hay que volver a mirar al traerla delante.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refresh() }
        }
        .onReceive(SleepSession.shared.objectWillChange) { _ in refresh() }
        .sheet(item: $night, onDismiss: finish) { night in
            SleepReviewSheet(songs: night.songs)
        }
    }

    private var moon: some View {
        let marked = songs.filter { SleepReview.isNew($0) && SleepFilter.shared.isMarked($0.id) }.count
        return Button {
            reviewing = songs
            night = SleepReviewNight(songs: songs)
            SleepReview.markSeen()
            seen = true
        } label: {
            Image(systemName: "moon.stars.fill")
                .font(.title3)
                .foregroundStyle(SonarPalette.purple)
                .overlay(alignment: .topTrailing) {
                    if !seen, marked > 0 {
                        Text(verbatim: "\(marked)")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4)
                            .frame(minWidth: 16, minHeight: 16)
                            .background(SonarPalette.purple, in: Capsule())
                            .overlay(Capsule().strokeBorder(Color(uiColor: .systemBackground), lineWidth: 1.5))
                            .fixedSize()
                            .offset(x: 10, y: -8)
                    }
                }
                .frame(minWidth: 40, minHeight: 32)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Last Night")
        .accessibilityValue(CountText.songs(songs.count))
    }

    private func refresh() {
        songs = SleepReview.songs()
        seen = SleepReview.isSeen
    }

    private func finish() {
        // Sin lista no hay nada que apuntar.
        guard !reviewing.isEmpty else { return }
        let removed = reviewing.filter { !SleepFilter.shared.isMarked($0.id) }.count
        let new = reviewing.filter { SleepReview.isNew($0) }.count
        PlaybackReport.record("dormir: revision de anoche: \(reviewing.count) en la lista (\(new) marcadas anoche), \(removed) quitadas")
        reviewing = []
        refresh()
    }
}

private struct SleepReviewNight: Identifiable {
    let id = UUID()
    let songs: [SleepMark]
}

private struct SleepReviewSheet: View {
    let songs: [SleepMark]

    @Environment(\.dismiss) private var dismiss
    @State private var removed: Set<String>
    /// Las que quiza se marcaron sin querer, con el motivo.
    @State private var doubtful: [String: String] = [:]

    init(songs: [SleepMark]) {
        self.songs = songs
        _removed = State(initialValue: Set(songs.map(\.id).filter { !SleepFilter.shared.isMarked($0) }))
    }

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
                    SleepReview.restore(mark)
                    removed.remove(mark.id)
                } else {
                    SleepReview.remove(mark)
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
