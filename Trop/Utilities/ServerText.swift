//
//  ServerText.swift
//  Trop
//

import Foundation

/// Traduce nombres de listas que YouTube genera en inglés con un patrón fijo
/// (por ejemplo "Trending 20 Spain"). Solo actúa si el texto empieza por uno de
/// los patrones conocidos, así que nunca toca títulos de canciones.
enum ServerText {
    private static let regionCodesByEnglishName: [String: String] = {
        let english = Locale(identifier: "en_US")
        var map: [String: String] = [:]
        for region in Locale.Region.isoRegions {
            if let name = english.localizedString(forRegionCode: region.identifier) {
                map[name] = region.identifier
            }
        }
        return map
    }()

    private static let patterns: [(prefix: String, key: String)] = [
        ("Trending 20 ", "Trending 20 %@"),
        ("Daily Top Music Videos - ", "Daily Top Music Videos - %@"),
        ("Top 100 Music Videos ", "Top 100 Music Videos %@")
    ]

    /// "3.3K views", "3,3 K visualizaciones", "12 listening", "2 mil descargas"...
    /// Los textos de recuento llegan en el idioma en que se pidieron (ingles o el del dispositivo).
    static func isViewsText(_ lowercased: String) -> Bool {
        ["view", "listening", "download", "visualiz", "reproducc", "escucha", "oyente", "descarga", "vistas"]
            .contains { lowercased.contains($0) }
    }

    /// "4 hr ago", "1d ago", "hace 1 d". Importa que no se tome por una duracion ("hace 4 h" no son 4 horas).
    static func isRelativeDate(_ lowercased: String) -> Bool {
        lowercased.contains("ago") || lowercased.hasPrefix("hace ") || lowercased.hasPrefix("hace\u{a0}")
    }

    /// Nombres que YouTube Music da en ingles a sus listas propias (no son titulos de canciones).
    /// En minusculas, porque YouTube escribe "Episodes for later" o "Episodes for Later" segun el sitio.
    private static let systemNames: [String: String] = [
        "liked music": "Liked Music",
        "new episodes": "New Episodes",
        "episodes for later": "Episodes for later",
        "saved episodes": "Saved Episodes",
        "my supermix": "My Supermix",
        "discover mix": "Discover Mix",
        "new release mix": "New Release Mix"
    ]

    /// Titulos de las secciones de una pagina de YouTube (se piden en ingles, ver `syncTropLocale`). Lo desconocido se queda como venga.
    static func localizeSectionTitle(_ text: String) -> String {
        let key: String
        switch text.lowercased().replacingOccurrences(of: " and ", with: " & ") {
        case "top songs", "songs": key = "Top songs"
        case "albums": key = "Albums"
        case "singles & eps", "singles": key = "Singles & EPs"
        case "videos": key = "Videos"
        case "from your library": key = "From your library"
        case "featured on": key = "Featured on"
        case "fans might also like", "fans also like": key = "Fans Also Like"
        case "live performances": key = "Live performances"
        default:
            let prefix = "Playlists by "
            guard text.hasPrefix(prefix) else { return text }
            return String(format: NSLocalizedString("Playlists by %@", comment: ""), String(text.dropFirst(prefix.count)))
        }
        return NSLocalizedString(key, comment: "Titulo de seccion de YouTube")
    }

    private static let typeNames: [String: String] = [
        "song": "Song", "video": "Video", "album": "Album", "single": "Single", "ep": "EP", "playlist": "Playlist",
        "artist": "Artist", "profile": "Profile", "podcast": "Podcast", "episode": "Episode"
    ]

    private static let countFormats: [String: String] = [
        "monthly audience": "%@ monthly listeners", "monthly listeners": "%@ monthly listeners",
        "subscribers": "%@ subscribers", "views": "%@ views", "plays": "%@ plays", "songs": "%@ songs", "tracks": "%@ songs"
    ]

    private static let countPattern = try? NSRegularExpression(
        pattern: "^([0-9][0-9.,]*[KMB]?)(?:\\s+(monthly audience|monthly listeners|subscribers|views|plays|songs|tracks))?$",
        options: [.caseInsensitive]
    )

    /// "1.2M" -> "1,2 M" (en espanol; en otros idiomas, tal cual).
    private static func localizeNumber(_ text: String) -> String {
        guard Locale.current.language.languageCode?.identifier == "es" else { return text }
        var number = text
        var suffix = ""
        if let last = number.last, "KMB".contains(last.uppercased()) {
            number.removeLast()
            suffix = last.uppercased() == "B" ? " mil M" : " " + last.uppercased()
        }
        let swapped = String(number.map { $0 == "." ? "," : ($0 == "," ? "." : $0) })
        return swapped + suffix
    }

    private static func localizeSegment(_ text: String) -> String {
        if let key = typeNames[text.lowercased()] {
            return NSLocalizedString(key, comment: "Tipo de resultado de YouTube")
        }
        if let countPattern,
           let match = countPattern.firstMatch(in: text, options: [], range: NSRange(text.startIndex..., in: text)),
           let numberRange = Range(match.range(at: 1), in: text) {
            let number = String(text[numberRange])
            if let unitRange = Range(match.range(at: 2), in: text), let format = countFormats[text[unitRange].lowercased()] {
                return String(format: NSLocalizedString(format, comment: ""), localizeNumber(number))
            }
            // Una cifra sola solo se toca si es abreviada ("94.4K"): un año se queda como esta.
            return number.last.map { "KMB".contains($0.uppercased()) } == true ? localizeNumber(number) : text
        }
        return text.contains(", ") ? localizeArtistList(text) : text
    }

    /// "Album • Lucho RK • 2026" o "6.53M monthly audience", como llegan de YouTube, en el idioma de la app.
    static func localizeSubtitle(_ text: String) -> String {
        text.components(separatedBy: " • ").map(localizeSegment).joined(separator: " • ")
    }

    /// "Rels B, La Pantera, Mabreezee and Milo j" -> "Rels B, La Pantera, Mabreezee y Milo j" (en espanol).
    static func localizeArtistList(_ text: String) -> String {
        guard Locale.current.language.languageCode?.identifier == "es",
              let range = text.range(of: " and ", options: .backwards) else { return text }
        return text.replacingCharacters(in: range, with: " y ")
    }

    static func localize(_ text: String) -> String {
        if let key = systemNames[text.lowercased()] {
            return NSLocalizedString(key, comment: "Nombre de una lista del sistema de YouTube Music")
        }
        if text.hasPrefix("My Mix "), let number = text.split(separator: " ").last, Int(number) != nil {
            return String(format: NSLocalizedString("My Mix %@", comment: ""), String(number))
        }
        for pattern in patterns where text.hasPrefix(pattern.prefix) {
            let country = String(text.dropFirst(pattern.prefix.count))
            guard let code = regionCodesByEnglishName[country],
                  let localName = Locale.current.localizedString(forRegionCode: code) else {
                return text
            }
            return String(format: NSLocalizedString(pattern.key, comment: "YouTube chart name"), localName)
        }
        return text
    }
}
