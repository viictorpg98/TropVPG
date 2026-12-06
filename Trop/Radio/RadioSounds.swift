//
//  RadioSounds.swift
//  Trop
//
//  Los audios fijos de la radio, hechos antes en el PC y metidos en la app (Trop/Radio/Sounds): las cuñas con efectos (WAV, ya a su nivel: no se les sube el
//  volumen) y las musiquitas de las secciones (MP3 de unos 30 s, de un modelo de musica de Google). Si falta alguno, la radio sigue sin el.
//

import Foundation
import UIKit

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

    /// La musiquita de una seccion, como archivo (se reproduce con `AVAudioPlayer`; NO pasa por `RadioAudio`): la variante pedida ("a" o "b") o, sin ella, una al azar.
    static func bed(for kind: RadioSectionKind, variant: String? = nil) -> URL? {
        if let variant, let found = url("radio-seccion-\(kind.bedName)-\(variant)", "mp3") { return found }
        let options = ["a", "b"].compactMap { url("radio-seccion-\(kind.bedName)-\($0)", "mp3") }
        return options.randomElement()
    }

    /// La CARETA fija de una seccion (su cortinilla de entrada: una frase de la seccion dicha por un locutor sobre musica, ya mezclada y a su nivel), en su variante "a" o "b".
    /// Hechas en el PC con voz de Fish y un trozo de la MUSIQUITA DE ESA MISMA SECCION (la variante "a" sobre su fondo "a" y la "b" sobre el "b": la seccion usa el fondo de la
    /// misma letra). `nil` si falta el archivo (la seccion entonces usa un grito escrito en el momento).
    static func careta(for kind: RadioSectionKind, variant: String) -> RadioClip? {
        guard let file = url("radio-careta-\(kind.name)-\(variant)", "wav"), let data = try? Data(contentsOf: file),
              let parsed = RadioAudio.samples(from: data), parsed.rate > 0 else { return nil }
        var clip = RadioClip(wav: data, seconds: Double(parsed.samples.count) / Double(parsed.rate), needsBoost: false, hasMusic: true)
        clip.label = file.deletingPathExtension().lastPathComponent
        return clip
    }

    /// Un golpe musical corto de Lyria (8, de 4,5 s, ya a nivel bajo) para las entradas de las charlas, al azar; la voz va por encima y el golpe baja mientras habla.
    static func golpe() -> URL? {
        (1...8).shuffled().lazy.compactMap { url("radio-golpe-\($0)", "mp3") }.first
    }
}
