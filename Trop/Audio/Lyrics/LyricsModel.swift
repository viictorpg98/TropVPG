//
//  LyricsModel.swift
//  Trop
//
//  Una letra: lineas y, cuando se conocen, el momento en que se canta cada palabra.
//

import Foundation

/// Una palabra cantada, en segundos de la cancion.
struct LyricWord: Equatable, Sendable, Codable {
    var text: String
    var start: TimeInterval
    var end: TimeInterval
}

struct LyricLine: Identifiable, Equatable, Sendable, Codable {
    let id = UUID()
    var text: String
    var startTime: TimeInterval?
    /// Vacio si la fuente solo da el momento de la linea.
    var words: [LyricWord] = []
    /// Cuando termina de cantarse, si se sabe.
    var endTime: TimeInterval?
    /// Coros que acompañan a la linea (se ven debajo, mas pequeños).
    var backing: [LyricWord] = []
    /// La canta la segunda voz de un duo: va al otro lado.
    var oppositeSide: Bool = false

    static let placeholder = LyricLine(text: "♪", startTime: nil)

    private enum CodingKeys: String, CodingKey {
        case text, startTime, words, endTime, backing, oppositeSide
    }

    /// Lineas en blanco o solo con notas: marcan un tramo instrumental.
    var isInstrumentalMarker: Bool {
        text.trimmingCharacters(in: CharacterSet(charactersIn: "♪*· ")).isEmpty
    }

    /// Solo el texto: para cuando los tiempos que trae no son de esta grabacion.
    var untimed: LyricLine {
        var line = self
        line.startTime = nil
        line.endTime = nil
        line.words = []
        line.backing = []
        return line
    }

    /// El ultimo momento del que hay noticia (para saber si la letra encaja con la duracion).
    var lastMoment: TimeInterval? {
        words.last?.end ?? endTime ?? startTime
    }
}

/// La letra de una cancion con lo que se sabe de ella.
struct LyricsDocument: Equatable, Sendable, Codable {
    var lines: [LyricLine]
    var provider: String?
    /// Ya se pregunto a todas las fuentes por los tiempos palabra a palabra.
    var searchedWords: Bool = false
    /// Ya se intento calcular los tiempos en el telefono.
    var alignmentTried: Bool = false
    var alignedOnDevice: Bool = false
    /// Si sale de una letra puesta a mano, el texto del que salio (si cambia, ya no vale).
    var manualText: String?
    /// Con que version del casado se calculo (`nil`: la primera, que no sabia con versiones lentas o aceleradas). Opcional: las ya
    /// guardadas no lo tienen y tienen que seguir leyendose.
    var alignmentVersion: Int?
    /// Con que version de la busqueda se encontro (`nil`: la primera, que en versiones lentas se quedaba con lo primero que saliera).
    var searchVersion: Int?

    static let alignmentNow = 2
    /// 3: KuGou y Netease comprueban titulo y artista. 4: Genius tambien.
    static let searchNow = 4
    /// Lo anterior a esta version ademas se limpia de creditos en chino y, si es una version lenta que no fue bien, se vuelve a buscar.
    static let checkedNow = 3

    /// Guardada de KuGou, Netease o Genius antes de que comprobaran que era esa cancion: puede ser la de otra.
    var isUnverified: Bool {
        guard manualText == nil else { return false }
        let version = searchVersion ?? 1
        switch provider {
        case "KuGou", "Netease": return version < 3
        case "Genius": return version < 4
        default: return false
        }
    }

    /// Una letra guardada de una version lenta o acelerada que no llego a ir bien se vuelve a buscar, una vez, con la busqueda nueva.
    /// Las puestas a mano no se tocan.
    func needsNewSearch(title: String) -> Bool {
        guard manualText == nil, (searchVersion ?? 1) < Self.checkedNow, LyricsMatching.changesSpeed(title) else { return false }
        let sung = lines.filter { !$0.isInstrumentalMarker }
        let timed = sung.filter { !$0.words.isEmpty }.count
        return timed == 0 || (alignedOnDevice && timed * 5 < sung.count * 3)
    }

    /// Falta calcular los tiempos en el telefono, o se calcularon mal con la version anterior.
    var needsAlignment: Bool {
        if !alignmentTried { return !hasWords }
        guard (alignmentVersion ?? 1) < Self.alignmentNow else { return false }
        if !hasWords { return true }
        let sung = lines.filter { !$0.isInstrumentalMarker }
        return alignedOnDevice && sung.filter { !$0.words.isEmpty }.count * 5 < sung.count * 3
    }

    var hasWords: Bool { lines.contains { !$0.words.isEmpty } }
    var isSynced: Bool { lines.contains { $0.startTime != nil } }
    /// 3 palabra a palabra, 2 linea a linea, 1 sin tiempos, 0 vacia.
    var quality: Int {
        if lines.isEmpty { return 0 }
        if hasWords { return 3 }
        return isSynced ? 2 : 1
    }
}
