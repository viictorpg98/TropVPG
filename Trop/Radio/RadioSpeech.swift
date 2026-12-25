//
//  RadioSpeech.swift
//  Trop
//
//  Lo que la app le da YA DICHO a los locutores: los titulos sin coletillas, la hora como se dice en voz alta y los dias señalados. Solo cambia lo que se manda
//  al modelo; en la pantalla y en las busquedas las canciones siguen con su titulo de siempre.
//

import Foundation

enum RadioSpeech {
    // MARK: - Titulos

    /// Coletillas que un locutor no leeria. Remix y Slowed SI se conservan (son otra version).
    private static let noise = "(?i)^\\s*(with|con|from|prod|live)\\b|\\b(feat|ft|featuring|en vivo|en directo|official|oficial|video|v[ií]deo|audio|lyrics?|letra|visualizer|remaster(ed|izad[oa])?|versi[oó]n|edit|mix|vol|volumen|volume|soundtrack|banda sonora|bonus|deluxe|explicit|clean)\\b|\\b(19|20)\\d{2}\\b"
    /// Lo que va tras un guion o una barra suele ser el nombre de la cancion: solo se quita si es claramente una etiqueta.
    private static let tailNoise = "(?i)^\\s*((19|20)\\d{2}\\s+)?(remaster|live\\b|en vivo|en directo|official|oficial|video\\b|v[ií]deo\\b|audio\\b|lyrics?\\b|letra\\b|visualizer|feat\\b|ft\\b|prod\\b|radio edit|bonus)|\\b(remaster(ed|izad[oa])?( (19|20)\\d{2})?|version|versi[oó]n|edit)\\s*$"
    private static let bracketPattern = try? NSRegularExpression(pattern: "\\s*[\\(\\[「【]([^\\(\\)\\[\\]「」【】]*)[\\)\\]」】]")

    private static func hit(_ pattern: String, _ text: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }

    private static let separatorPattern = try? NSRegularExpression(pattern: "\\s+[-–—|]\\s+")

    /// El ultimo guion o barra entre espacios.
    private static func lastSeparator(_ text: String) -> Range<String.Index>? {
        guard let separatorPattern, let match = separatorPattern.matches(in: text, options: [], range: NSRange(text.startIndex..., in: text)).last else { return nil }
        return Range(match.range, in: text)
    }

    /// La version que hay que conservar de una coletilla ("Remix", "slowed"...), o `nil`.
    private static func version(_ text: String) -> String? {
        if hit("(?i)remix", text) { return "Remix" }
        if hit("(?i)slowed", text) { return "slowed" }
        if hit("(?i)sped ?up", text) { return "sped up" }
        return nil
    }

    static func isSession(_ raw: String) -> Bool {
        hit("(?i)bzrp music sessions", raw.precomposedStringWithCompatibilityMapping)
    }

    /// "la sesión de Eladio Carrion con Bizarrap" en vez de "Eladio Carrion: Bzrp Music Sessions, Vol. 40/66".
    private static func sessionTitle(_ raw: String, artists: [String]) -> String {
        var guest = ""
        if let colon = raw.range(of: ":"), !hit("(?i)bzrp", String(raw[..<colon.lowerBound])) {
            guest = String(raw[..<colon.lowerBound])
        } else {
            guest = artists.flatMap { $0.components(separatedBy: ", ") }.flatMap { $0.components(separatedBy: " & ") }
                .filter { !hit("(?i)bizarrap|bzrp", $0) }.joined(separator: " y ")
        }
        guest = guest.trimmingCharacters(in: .whitespacesAndNewlines)
        return guest.isEmpty ? "la sesión con Bizarrap" : "la sesión de \(guest) con Bizarrap"
    }

    static func title(_ raw: String, artists: [String] = []) -> String {
        var text = raw.precomposedStringWithCompatibilityMapping
        if isSession(text) { return sessionTitle(text, artists: artists) }
        var versions: [String] = []
        // Parentesis y corchetes: fuera los que son coletilla; los que son parte del titulo se quedan.
        if let bracketPattern {
            let matches = bracketPattern.matches(in: text, options: [], range: NSRange(text.startIndex..., in: text))
            for match in matches.reversed() {
                guard let whole = Range(match.range, in: text), let inner = Range(match.range(at: 1), in: text) else { continue }
                let content = String(text[inner])
                if let kept = version(content) {
                    versions.append(kept)
                } else if !hit(noise, content) {
                    continue
                }
                text.removeSubrange(whole)
            }
        }
        // " - Remastered 2011", " | Official Video".
        while let dash = lastSeparator(text) {
            let tail = String(text[dash.upperBound...])
            if let kept = version(tail) {
                versions.append(kept)
            } else if !hit(tailNoise, tail) {
                break
            }
            text.removeSubrange(dash.lowerBound...)
        }
        text = text.replacingOccurrences(of: "[\"«»“”]", with: "", options: .regularExpression)
        // Una risa escrita al final del titulo no se lee.
        text = text.replacingOccurrences(of: "(?i)(?<=\\S)\\s+(j+a+){3,}j*\\s*$", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "\\s{2,}", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return raw }
        for kept in versions where !hit("(?i)" + kept, text) { text += " " + kept }
        return text
    }

    static func title(of song: SongItem) -> String {
        title(song.title, artists: song.artists.map(\.name))
    }

    private static let featuringPattern = try? NSRegularExpression(pattern: "\\b(?:feat|ft|featuring)\\b\\.?\\s+([^\\(\\)\\[\\]|]+)", options: [.caseInsensitive])

    /// Los invitados que solo vienen en el titulo ("(feat. Alizzz)") y que, al limpiarlo, ya no se nombrarian.
    private static func guests(_ raw: String, artists: String) -> [String] {
        guard let featuringPattern else { return [] }
        // Palabras sueltas entre espacios, para comparar nombres enteros ("Arca" no es "Arcángel").
        func fold(_ text: String) -> String {
            let plain = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "es_ES"))
            return " " + plain.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ") + " "
        }
        let text = raw.precomposedStringWithCompatibilityMapping
        let known = fold(artists + " " + title(raw))
        var found: [String] = []
        for match in featuringPattern.matches(in: text, options: [], range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range(at: 1), in: text) else { continue }
            var names = String(text[range])
            if let dash = names.range(of: "\\s+[-–—/]", options: .regularExpression) { names = String(names[..<dash.lowerBound]) }
            for part in names.components(separatedBy: ", ").flatMap({ $0.components(separatedBy: " & ") }) {
                let name = part.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty, !known.contains(fold(name)), !found.contains(where: { fold($0) == fold(name) }) { found.append(name) }
            }
        }
        return found
    }

    /// " de Artista con Invitado"; vacio en las sesiones de Bizarrap (el titulo ya dice quien es).
    static func byArtist(_ song: SongItem) -> String {
        if isSession(song.title) { return "" }
        let main = song.artistNamesDisplay
        var text = main.isEmpty ? "" : " de \(main)"
        let featured = guests(song.title, artists: main)
        if !featured.isEmpty { text += " con " + featured.joined(separator: " y ") }
        return text
    }

    // MARK: - La hora y el dia

    private static let hourNames = ["doce", "una", "dos", "tres", "cuatro", "cinco", "seis", "siete", "ocho", "nueve", "diez", "once"]

    /// La hora como se dice: "las siete y media de la tarde", "casi las ocho de la tarde".
    static func hour(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        var hour = parts.hour ?? 0
        var tail = ""
        var almost = false
        switch parts.minute ?? 0 {
        case 0...4: break
        case 5...11: tail = " y pico"
        case 12...19: tail = " y cuarto"
        case 20...24: tail = " y veinte"
        case 25...37: tail = " y media"
        case 38...42:
            tail = " menos veinte"
            hour += 1
        case 43...51:
            tail = " menos cuarto"
            hour += 1
        default:
            almost = true
            hour += 1
        }
        hour %= 24
        let period: String
        switch hour {
        case 1...5: period = "de la madrugada"
        case 6...11: period = "de la mañana"
        case 12, 13: period = "del mediodía"
        case 14...20: period = "de la tarde"
        default: period = "de la noche"
        }
        let article = hour % 12 == 1 ? "la" : "las"
        return "\(almost ? "casi " : "")\(article) \(hourNames[hour % 12])\(tail) \(period)"
    }

    static func timeLine(_ date: Date) -> String {
        let weekday = DateFormatter()
        weekday.locale = Locale(identifier: "es_ES")
        weekday.dateFormat = "EEEE"
        return "Es \(weekday.string(from: date)) y la hora es: \(hour(date)) (si la dicen, asi tal cual)."
    }

    /// Los dias señalados que se le cuentan a los locutores (`nil` el resto del año).
    static func specialDay(_ date: Date) -> String? {
        let parts = Calendar.current.dateComponents([.month, .day], from: date)
        switch (parts.month ?? 0, parts.day ?? 0) {
        case (1, 1): return "Hoy es Año Nuevo"
        case (1, 5): return "Esta noche vienen los Reyes Magos"
        case (1, 6): return "Hoy es el día de Reyes"
        case (2, 14): return "Hoy es San Valentín"
        case (4, 23): return "Hoy es Sant Jordi, el día de los libros y las rosas en Cataluña"
        case (6, 23): return "Esta noche es la verbena de Sant Joan, con petardos y coca"
        case (6, 24): return "Hoy es Sant Joan"
        case (9, 11): return "Hoy es la Diada de Cataluña"
        case (10, 31): return "Hoy es Halloween"
        case (12, 24): return "Hoy es Nochebuena"
        case (12, 25): return "Hoy es Navidad"
        case (12, 26): return "Hoy es Sant Esteve, festivo en Cataluña"
        case (12, 28): return "Hoy es el día de los Santos Inocentes"
        case (12, 31): return "Hoy es Nochevieja, la última noche del año"
        default: return nil
        }
    }
}
