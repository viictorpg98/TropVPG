//
//  LyricsMarkup.swift
//  Trop
//
//  Lo que devuelven las fuentes puede ser TTML, LRC (con o sin marcas por palabra) o texto plano: aqui se decide y se lee.
//

import Foundation

enum LyricsMarkup {
    static func parseAny(_ raw: String) -> [LyricLine] {
        let looksLikeTTML = raw.range(of: "<tt", options: .caseInsensitive) != nil
            || raw.range(of: "<p", options: .caseInsensitive) != nil
        if looksLikeTTML {
            let ttml = TtmlLyrics.parse(raw)
            if !ttml.isEmpty { return ttml }
        }
        return LyricsParsing.parseStoredText(raw)
    }
}

/// Comparaciones suaves entre lo que se busca y lo que devuelve un proveedor que busca por texto (para no mostrar la letra de otra cancion).
enum LyricsMatching {
    private static func normalize(_ text: String) -> String {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        let withoutBrackets = folded.replacingOccurrences(of: #"[\(\[].*?[\)\]]"#, with: " ", options: .regularExpression)
        let letters = withoutBrackets.replacingOccurrences(of: #"[^\p{L}\p{N}\s]"#, with: " ", options: .regularExpression)
        return letters.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }

    static func titleMatches(_ wanted: String, _ found: String) -> Bool {
        let a = normalize(wanted), b = normalize(found)
        guard !a.isEmpty, !b.isEmpty else { return false }
        return a == b || a.contains(b) || b.contains(a)
    }

    static func artistMatches(_ wanted: String, _ found: String) -> Bool {
        let a = normalize(wanted), b = normalize(found)
        guard !a.isEmpty, !b.isEmpty else { return false }
        if a == b || a.contains(b) || b.contains(a) { return true }
        let wantedWords = Set(a.split(separator: " ").map(String.init))
        let foundWords = Set(b.split(separator: " ").map(String.init))
        return !wantedWords.isDisjoint(with: foundWords.filter { $0.count > 2 })
    }

    private static let versionWords: Set<String> = [
        "live", "remix", "remixed", "mix", "acoustic", "unplugged", "instrumental", "karaoke", "cappella", "acapella", "demo",
        "edit", "cover", "sped", "slowed", "reverb", "nightcore", "lofi", "extended", "mashup"
    ]

    /// Lo mismo dicho en español.
    private static let spanishVersionWords: [String: String] = [
        "vivo": "live", "directo": "live", "acustico": "acoustic", "acustica": "acoustic", "remezcla": "remix"
    ]

    /// Las palabras que dicen que es otra version (entre parentesis, corchetes o detras de un guion).
    static func versionTags(_ title: String) -> Set<String> {
        var extras: [String] = []
        if let regex = try? NSRegularExpression(pattern: #"[\(\[][^\)\]]*[\)\]]"#) {
            for match in regex.matches(in: title, range: NSRange(title.startIndex..., in: title)) {
                if let range = Range(match.range, in: title) { extras.append(String(title[range])) }
            }
        }
        if let dash = title.range(of: " - ") { extras.append(String(title[dash.upperBound...])) }
        let words = extras.joined(separator: " ")
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
            .split { !$0.isLetter }.map(String.init)
        return Set(words.map { spanishVersionWords[$0] ?? $0 }).intersection(versionWords)
    }

    /// El candidato de una busqueda por texto es la misma grabacion: mismo titulo, artista, version y (casi) la misma duracion.
    static func sameRecording(_ query: LyricsQuery, title: String, artist: String, duration: Double, tolerance: Double) -> Bool {
        guard titleMatches(query.title, title), artistMatches(query.artist, artist) else { return false }
        let wanted = versionTags(query.rawTitle.isEmpty ? query.title : query.rawTitle)
        guard wanted == versionTags(title) else { return false }
        guard query.durationSeconds > 0, duration > 0 else { return true }
        return abs(Double(query.durationSeconds) - duration) <= tolerance
    }

    private static let speedPattern = #"(?<![a-z])(s ?l ?o ?w ?e ?d|s ?p ?e ?d[ -]?u ?p|n ?i ?g ?h ?t ?c ?o ?r ?e)(?![a-z])"#

    /// "slowed", "sped up" o "nightcore" en el titulo (tambien "s l o w e d" o con letras de adorno): los tiempos de la original no valen.
    static func changesSpeed(_ title: String) -> Bool {
        let plain = title.precomposedStringWithCompatibilityMapping.lowercased()
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return plain.range(of: speedPattern, options: .regularExpression) != nil
    }

    /// Las fuentes chinas ponen delante la cabecera "cancion (traduccion) - artista" y los creditos ("作词：", "曲：", "编曲："), y a veces
    /// avisos de derechos: nada de eso es letra.
    static func withoutChineseCredits(_ lines: [LyricLine]) -> [LyricLine] {
        var sung = lines.filter { $0.text.range(of: chineseCreditPattern, options: .regularExpression) == nil }
        if let first = sung.first?.text, first.contains(" - "), first.range(of: #"\p{Han}"#, options: .regularExpression) != nil {
            sung.removeFirst()
        }
        return sung
    }

    private static let chineseCreditPattern = #"^[^:：]{0,12}\p{Han}[^:：]{0,12}[:：]|著作权|版权|未经.{0,10}许可|翻译作品|歌词翻译"#

    /// "Musica instrumental, disfrutala": KuGou y Netease lo devuelven como si fuera la letra, a veces de otra cancion.
    static func isInstrumentalNotice(_ lines: [LyricLine]) -> Bool {
        lines.contains { $0.text.contains("纯音乐") && $0.text.contains("欣赏") }
    }

    /// Los trozos "artista - cancion" (o al reves) de una subida asi, sin adornos ni "slowed": quien la sube no es el artista.
    static func titleParts(_ title: String) -> [String] {
        var text = title.precomposedStringWithCompatibilityMapping
        for pattern in [#"[\(\[\{【「『][^\)\]\}】」』]*[\)\]\}】」』]"#, #"(\||//|\{).*$"#] {
            text = text.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        for separator in [" – ", " — ", " ~ "] { text = text.replacingOccurrences(of: separator, with: " - ") }
        let edges = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "-–—~,.+&_·:"))
        return text.components(separatedBy: " - ").compactMap { part -> String? in
            var clean = part.filter { $0.isLetter || $0.isNumber || $0.isPunctuation || $0.isWhitespace }
            if let marker = clean.range(of: speedPattern + "|(?<![a-z])reverb", options: [.regularExpression, .caseInsensitive]) {
                clean = String(clean[..<marker.lowerBound])
            }
            clean = clean.trimmingCharacters(in: edges)
            return clean.isEmpty ? nil : clean
        }
    }

    /// La letra cabe en la cancion: no se pasa del final ni se queda a mucho menos de la mitad.
    static func plausible(_ lines: [LyricLine], duration: TimeInterval) -> Bool {
        guard duration >= 60, lines.count >= 3, let end = lines.compactMap(\.lastMoment).max(), end > 0 else { return true }
        if end > duration + 20 { return false }
        return !(end < duration * 0.5 && duration - end > 90)
    }

    /// Dos letras dicen lo mismo (para no cambiar la buena por la cronometrada de otra cancion).
    static func agree(_ reference: [LyricLine], _ other: [LyricLine]) -> Bool {
        func tokens(_ lines: [LyricLine]) -> Set<String> {
            let text = lines.map(\.text).joined(separator: " ")
                .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
            return Set(text.split { !$0.isLetter && !$0.isNumber }.map(String.init))
        }
        let a = tokens(reference), b = tokens(other)
        let smaller = min(a.count, b.count)
        // Con muy poco texto no se puede juzgar.
        guard smaller >= 12 else { return true }
        let shared = a.intersection(b).count
        return Double(shared) / Double(a.union(b).count) >= 0.45 && Double(shared) / Double(smaller) >= 0.7
    }

    /// Sin duracion conocida (0) se acepta; si hay, se admite hasta 6 segundos de diferencia.
    static func durationMatches(_ wanted: Int, _ found: Double) -> Bool {
        guard wanted > 0, found > 0 else { return true }
        return abs(Double(wanted) - found) <= 6
    }
}
