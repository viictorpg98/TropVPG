//
//  BrowseListView.swift
//  Trop
//
//  El "Mas" de una seccion (todos los sencillos o videos de un artista...): la pagina de YouTube, en cuadricula.
//

import SwiftUI

struct BrowseListView: View {
    let browseId: String
    let params: String?
    let title: String

    @State private var items: [YTItem] = []
    @State private var isLoading = true
    @State private var failed = false
    @State private var pendingRoute: DetailRoute?

    var body: some View {
        ScrollView {
            if isLoading {
                ProgressView()
                    .padding(.top, 60)
                    .frame(maxWidth: .infinity)
            } else if failed || items.isEmpty {
                Text("No content found")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.top, 60)
                    .frame(maxWidth: .infinity)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 12, alignment: .top)], spacing: 16) {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                        YouTubeGridItemView(item: item, onTap: { open(item) }, onNavigate: { pendingRoute = $0 })
                    }
                }
                .padding(16)
            }
        }
        .miniPlayerTracksScroll()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .detailRouteSheet(item: $pendingRoute)
        .task { await load() }
        .reloadWhenBackOnline(hasError: failed) { await load() }
    }

    private func load() async {
        guard items.isEmpty else { return }
        isLoading = true
        failed = false
        do {
            let json = try await YouTubeRead.browse(browseId: browseId, params: params)
            var found: [YTItem] = []
            Self.collect(json, into: &found)
            items = found
        } catch {
            failed = true
        }
        isLoading = false
    }

    /// Las tarjetas y filas de la pagina, esten donde esten (cada pagina las anida a su manera; el orden de las listas se conserva).
    private static func collect(_ node: Any, into items: inout [YTItem]) {
        if let list = node as? [Any] {
            for child in list { collect(child, into: &items) }
        } else if let dictionary = node as? [String: Any] {
            if dictionary["musicTwoRowItemRenderer"] != nil || dictionary["musicResponsiveListItemRenderer"] != nil {
                items += HomePageParser.parseItems(from: [dictionary])
                return
            }
            for child in dictionary.values { collect(child, into: &items) }
        }
    }

    private func open(_ item: YTItem) {
        YTItemRouter.route(
            item,
            playSong: { PlaybackQueue.playSingleWithRadio($0, log: Log.artistDetail) },
            appendRoute: { pendingRoute = $0 }
        )
    }
}
