//
//  DurationResolver.swift
//  Trop
//
//  Created by 686udjie on 2/07/2026.
//

import Foundation
import Observation

/// Duracion de una fila que no la trae: solo la que ya se sabe (guardada, o de haber sonado). No se le pide a YouTube: cada una era una
/// peticion /player y solo servia para pintarla.
@Observable
final class DurationResolver {
    private var updates = 0

    func effectiveDuration(known: Int, videoId: String?) -> Int {
        // Se lee para que la fila se vuelva a pintar cuando llega una.
        _ = updates
        if known > 0 { return known }
        return videoId.flatMap { DurationCache.get($0) } ?? 0
    }

    func handleUpdate(_ notification: Notification, videoId: String?) {
        guard let vid = notification.userInfo?["videoId"] as? String, vid == videoId else { return }
        updates += 1
    }
}
