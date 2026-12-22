//
//  ReorderPlaylistSheet.swift
//  Trop
//
//  Ordenar las canciones de una lista propia arrastrandolas. Cada cambio se manda a YouTube en el momento (o se guarda en el movil en las
//  listas creadas solo en la app).
//

import GRDB
import SwiftUI

struct ReorderPlaylistSheet: View {
    private struct Row: Identifiable {
        let id: Int
        let song: SongItem
        /// El identificador de esta entrada dentro de la lista de YouTube (vacio en las listas del movil).
        let setVideoId: String
    }

    let playlistId: String
    let isLocal: Bool

    @State private var rows: [Row]
    /// Los cambios se guardan de uno en uno y en orden.
    @State private var pending: Task<Void, Never>?
    @State private var failed = false
    @State private var closing = false
    @Environment(\.dismiss) private var dismiss

    init(playlistId: String, isLocal: Bool, songs: [SongItem], setVideoIds: [String]) {
        self.playlistId = playlistId
        self.isLocal = isLocal
        _rows = State(initialValue: songs.enumerated().map { index, song in
            Row(id: index, song: song, setVideoId: index < setVideoIds.count ? setVideoIds[index] : "")
        })
    }

    var body: some View {
        NavigationStack {
            List {
                if failed {
                    Text("YouTube didn't save that change. The list will be reloaded as it is there.")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
                ForEach(rows) { row in
                    HStack(spacing: 12) {
                        AsyncImage(url: row.song.thumbnailUrl.flatMap { URL(string: $0) }) { image in
                            image.resizable().scaledToFill()
                        } placeholder: {
                            Color(.secondarySystemFill)
                        }
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.song.title)
                                .lineLimit(1)
                            Text(row.song.artists.map(\.name).joined(separator: ", "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                .onMove { move($0, to: $1) }
            }
            .listStyle(.plain)
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Reorder Songs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        closing = true
                        Task {
                            await pending?.value
                            dismiss()
                        }
                    }
                    .disabled(closing)
                }
            }
        }
        .interactiveDismissDisabled()
    }

    /// Se llama a YouTube directamente para mirar la respuesta: un rechazo llega como respuesta correcta con otro estado.
    private static func send(list: String, setVideoId: String, next: String?, previous: String?) async throws {
        let action: PlaylistEditAction
        if let next {
            action = .moveVideoBefore(setVideoId: setVideoId, successorSetVideoId: next)
        } else if let previous {
            // Al final de lo que se ve: detras de la anterior (no "al final de la lista").
            action = .moveVideoAfter(setVideoId: setVideoId, predecessorSetVideoId: previous)
        } else {
            return
        }
        let response = try await InnerTubeClient.tropShared.editPlaylist(
            playlistId: list.hasPrefix("VL") ? String(list.dropFirst(2)) : list,
            actions: PlaylistEditAction.dictionaries([action])
        )
        let status = response["status"] as? String ?? "sin estado"
        guard status == "STATUS_SUCCEEDED" else { throw MutationError.playlistEditRefused(status: status) }
    }

    private func move(_ source: IndexSet, to destination: Int) {
        guard let from = source.first, rows.indices.contains(from) else { return }
        let movedId = rows[from].id
        rows.move(fromOffsets: source, toOffset: destination)
        guard let to = rows.firstIndex(where: { $0.id == movedId }), to != from else { return }

        let setVideoId = rows[to].setVideoId
        let next = to + 1 < rows.count ? rows[to + 1].setVideoId : nil
        let previous = to > 0 ? rows[to - 1].setVideoId : nil
        let order = rows.map(\.song.videoId)
        let list = playlistId
        let local = isLocal
        let earlier = pending
        pending = Task {
            await earlier?.value
            do {
                if local {
                    try await DatabaseService.shared.write { db in
                        for (position, songId) in order.enumerated() {
                            try db.execute(
                                sql: "UPDATE playlist_song_map SET position = ? WHERE playlist_id = ? AND song_id = ?",
                                arguments: [position, list, songId]
                            )
                        }
                    }
                } else {
                    try await Self.send(list: list, setVideoId: setVideoId, next: next, previous: previous)
                }
                PlaybackReport.record("lista \(list): cancion movida del puesto \(from + 1) al \(to + 1)")
            } catch {
                PlaybackReport.record("lista \(list): no se pudo guardar el orden (\(error.localizedDescription))")
                failed = true
            }
        }
    }
}
