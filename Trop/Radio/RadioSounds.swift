//
//  RadioSounds.swift
//  Trop
//
//  Los audios fijos de la radio, hechos antes en el PC y metidos en la app (Trop/Radio/Sounds): las cuñas con efectos (WAV, ya a su nivel: no se les sube el
//  volumen) y las musiquitas de las secciones (MP3 de unos 30 s, de un modelo de musica de Google). Si falta alguno, la radio sigue sin el.
//

import Foundation
import UIKit

/// La proxima seccion para la pantalla: cual es y detras de cuantas canciones sale (0: al acabar la que suena). `exact`: `false` si el ritmo de la radio aun puede moverla.
struct RadioSectionForecast: Equatable {
    let kind: RadioSectionKind
    let songs: Int
    let exact: Bool
}

enum RadioSectionKind: CaseIterable {
    case noticiero, tiempo, anuncios, top5, hoy, whatsapp, deportes, llamada, tecnologia, medianoche

    var name: String {
        switch self {
        case .noticiero: return "noticiero"
        case .tiempo: return "tiempo"
        case .anuncios: return "anuncios"
        case .top5: return "top5"
        case .hoy: return "hoy"
        case .whatsapp: return "whatsapp"
        case .deportes: return "deportes"
        case .llamada: return "llamada"
        case .tecnologia: return "tecnologia"
        case .medianoche: return "medianoche"
        }
    }

    /// Para el informe.
    var title: String { "seccion \(name)" }

    /// Nombre corto para las casillas de "Tu programa" (clave de traduccion).
    var shortKey: String {
        switch self {
        case .noticiero: return "News"
        case .tiempo: return "Weather"
        case .anuncios: return "Ads"
        case .top5: return "Top 5"
        case .hoy: return "That Day"
        case .whatsapp: return "Listeners"
        case .deportes: return "Sports"
        case .llamada: return "Call"
        case .tecnologia: return "Tech"
        case .medianoche: return "Story"
        }
    }

    /// Nombre de la seccion en la pestaña Radio (clave de traduccion).
    var displayKey: String {
        switch self {
        case .noticiero: return "Newscast"
        case .tiempo: return "Weather Report"
        case .anuncios: return "Ad Break"
        case .top5: return "My Top 5 of the Week"
        case .hoy: return "On This Day"
        case .whatsapp: return "Listener Messages"
        case .deportes: return "Sports Corner"
        case .llamada: return "Live Call"
        case .tecnologia: return "Tech Corner"
        case .medianoche: return "Midnight Story"
        }
    }

    /// La llamada y los mensajes presentan la cancion que viene: grabadas, solo valen delante de esa.
    var namesNextSong: Bool { self == .llamada || self == .whatsapp }

    /// Una frase de lo que es, para "Tu programa" (clave de traduccion).
    var descriptionKey: String {
        switch self {
        case .noticiero: return "They talk about today's headlines"
        case .tiempo: return "The weather in your city"
        case .anuncios: return "Spoof ads of well-known brands"
        case .top5: return "What you have played most this week"
        case .hoy: return "What happened on a day like today"
        case .whatsapp: return "Messages and voice notes from made-up listeners"
        case .deportes: return "Today's sports headlines"
        case .llamada: return "A made-up listener calls to ask for a song"
        case .tecnologia: return "Tech and video game news"
        case .medianoche: return "A short scary story, only from 8 pm to 6 am"
        }
    }

    var icon: String {
        switch self {
        case .noticiero: return "newspaper"
        case .tiempo: return "cloud.sun"
        case .anuncios: return "megaphone"
        case .top5: return "list.number"
        case .hoy: return "calendar"
        case .whatsapp: return "message"
        case .deportes: return "sportscourt"
        case .llamada: return "phone.fill"
        case .tecnologia: return "gamecontroller"
        case .medianoche: return "moon.stars"
        }
    }

    /// La musiquita (hay 2 por cada una de las 4 de siempre; las nuevas secciones usan la de otra mientras no tengan la suya).
    var bedName: String {
        switch self {
        case .top5: return "tendencias"
        case .deportes: return "tendencias"
        case .hoy: return "tiempo"
        case .whatsapp: return "anuncios"
        case .llamada: return "anuncios"
        case .tecnologia: return "tendencias"
        case .medianoche: return "medianoche"
        default: return name
        }
    }
}

enum RadioSounds {
    /// El archivo en el paquete de la app: primero en la raiz y luego en las carpetas por si se conservan.
    static func url(_ name: String, _ ext: String) -> URL? {
        if let found = Bundle.main.url(forResource: name, withExtension: ext) { return found }
        for folder in ["Sounds", "Radio/Sounds", "Radio"] {
            if let found = Bundle.main.url(forResource: name, withExtension: ext, subdirectory: folder) { return found }
        }
        return nil
    }

    /// La ilustracion (inventada) de un locutor: "Pitirre" o "Chuleta".
    static func avatar(_ host: String) -> UIImage? {
        let name = host == "Chuleta" ? "radio-avatar-chuleta" : "radio-avatar-pitirre"
        guard let file = url(name, "jpg") else { return nil }
        return UIImage(contentsOfFile: file.path)
    }

    /// La musiquita de una seccion (al azar entre las dos que hay), como archivo (se reproduce con `AVAudioPlayer`; NO pasa por `RadioAudio`).
    static func bed(for kind: RadioSectionKind) -> URL? {
        let options = ["a", "b"].compactMap { url("radio-seccion-\(kind.bedName)-\($0)", "mp3") }
        return options.randomElement()
    }

    /// La CARETA fija de una seccion (su cortinilla de entrada: una frase de la seccion dicha por un locutor), una de sus dos variantes al azar. Es SOLO VOZ, de las voces de Gemini de los locutores, ya nivelada
    /// como las demas voces (la app la sube igual que a ellas): la musica de debajo es la musiquita de la seccion, que ya suena por debajo y baja mientras habla. `nil` si falta el
    /// archivo (la seccion entonces usa un grito escrito en el momento).
    static func careta(for kind: RadioSectionKind) -> RadioClip? {
        let options = ["a", "b"].compactMap { url("radio-careta-\(kind.name)-\($0)", "wav") }
        guard let file = options.randomElement(), let data = try? Data(contentsOf: file),
              let parsed = RadioAudio.samples(from: data), parsed.rate > 0 else { return nil }
        var clip = RadioClip(wav: data, seconds: Double(parsed.samples.count) / Double(parsed.rate))
        clip.label = file.deletingPathExtension().lastPathComponent
        return clip
    }

    /// Un golpe musical corto de Lyria (8, de 4,5 s, ya a nivel bajo) para las entradas de las charlas, al azar; la voz va por encima y el golpe baja mientras habla.
    static func golpe() -> URL? {
        (1...8).shuffled().lazy.compactMap { url("radio-golpe-\($0)", "mp3") }.first
    }
}
