//
//  LyricsStore.swift
//  Trop
//
//  La letra de la cancion que se esta mirando. La leen la linea del reproductor y la pantalla grande: cuando llega una mejor (palabra a
//  palabra, de internet o calculada en el telefono) cambia en las dos sin volver a empezar.
//

import Foundation
import Observation
import UIKit

@MainActor
@Observable
final class LyricsStore {
    static let shared = LyricsStore()

    private(set) var videoId: String?
    private(set) var document: LyricsDocument?
    /// Calculando en el telefono los tiempos de cada palabra.
    private(set) var isAligning = false
    private var isLoading = false
    private var task: Task<Void, Never>?

    private init() {}

    /// Las lineas de `id`; vacio si no son las de esa cancion.
    func lines(for id: String?) -> [LyricLine] {
        guard let id, id == videoId else { return [] }
        return document?.lines ?? []
    }

    func show(_ id: String?) {
        if id == videoId, isLoading || isAligning || document != nil { return }
        restart(id)
    }

    func reload(_ id: String) {
        guard id == videoId else { return }
        restart(id)
    }

    private func restart(_ id: String?) {
        task?.cancel()
        videoId = id
        document = nil
        isAligning = false
        isLoading = id != nil
        guard let id else {
            task = nil
            return
        }
        task = Task { [weak self] in
            await LyricsService.shared.load(videoId: id) { document in
                await LyricsStore.shared.apply(document, for: id)
            }
            guard !Task.isCancelled else { return }
            self?.isLoading = false
            await self?.alignIfNeeded(id)
        }
    }

    private func apply(_ new: LyricsDocument, for id: String) {
        guard id == videoId, new != document else { return }
        document = new
    }

    /// Ninguna fuente tiene los tiempos por palabra: se calculan escuchando la cancion (una vez por cancion).
    private func alignIfNeeded(_ id: String) async {
        guard SettingsStore.shared.lyricsAlignOnDevice, id == videoId, let current = document,
              !current.hasWords, !current.alignmentTried, !current.lines.isEmpty else { return }
        // Que la cancion termine de cargar antes de ponerse a leerla entera.
        try? await Task.sleep(for: .seconds(3))
        guard !Task.isCancelled, id == videoId, UIApplication.shared.applicationState == .active else { return }
        isAligning = true
        defer { if id == videoId { isAligning = false } }
        let outcome = await LyricsAligner.align(videoId: id, lines: current.lines) { [weak self] partial in
            guard let self, id == self.videoId, var shown = self.document else { return }
            shown.lines = partial
            shown.alignedOnDevice = true
            self.document = shown
        }
        guard !Task.isCancelled else { return }
        switch outcome {
        case .aligned(let lines):
            if let saved = await LyricsService.shared.saveAlignment(videoId: id, lines: lines) { apply(saved, for: id) }
        case .nothing:
            if let saved = await LyricsService.shared.saveAlignment(videoId: id, lines: nil) { apply(saved, for: id) }
        case .unavailable:
            // Sin audio, sin modelo de voz...: se volvera a intentar otro dia.
            break
        }
    }
}
