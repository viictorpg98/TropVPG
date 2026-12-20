//
//  LyricsMarkup.swift
//  Trop
//
//  Lector pequeno del TTML que devuelven BetterLyrics, Unison y lrc.red (adaptado del Trop original): solo se queda con lo que la vista de letras
//  necesita, una linea por cada <p> con su hora de inicio. Si el texto no es TTML se lee como LRC o como texto plano.
//

import Foundation

enum LyricsMarkup {
    static func parse(_ raw: String) -> [LyricLine] {
        let pattern = #"(?is)<p\b([^>]*)>(.*?)</p>"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(raw.startIndex..., in: raw)
        return regex.matches(in: raw, range: range).compactMap { match -> LyricLine? in
            guard let attributesRange = Range(match.range(at: 1), in: raw),
                  let textRange = Range(match.range(at: 2), in: raw) else { return nil }
            let attributes = String(raw[attributesRange])
            let text = stripTags(String(raw[textRange])).decodingHTMLEntities().trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return LyricLine(text: text, startTime: attribute("begin", in: attributes).flatMap(parseTime))
        }
    }

    static func parseAny(_ raw: String) -> [LyricLine] {
        let looksLikeTTML = raw.range(of: "<tt", options: .caseInsensitive) != nil
            || raw.range(of: "<p", options: .caseInsensitive) != nil
        if looksLikeTTML {
            let ttml = parse(raw)
            if !ttml.isEmpty { return ttml }
        }
        return LyricsParsing.parseStoredText(raw)
    }

    private static func attribute(_ name: String, in attributes: String) -> String? {
        let pattern = "(?i)\\b" + name + "\\s*=\\s*[\"']([^\"']+)[\"']"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: attributes, range: NSRange(attributes.startIndex..., in: attributes)),
              let valueRange = Range(match.range(at: 1), in: attributes) else { return nil }
        return String(attributes[valueRange])
    }

    private static func parseTime(_ value: String) -> TimeInterval? {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasSuffix("ms") { return Double(value.dropLast(2)).map { $0 / 1000 } }
        if value.hasSuffix("s") { return Double(value.dropLast()) }
        let pieces = value.split(separator: ":")
        switch pieces.count {
        case 3:
            guard let hours = Double(pieces[0]), let minutes = Double(pieces[1]), let seconds = Double(pieces[2]) else { return nil }
            return hours * 3600 + minutes * 60 + seconds
        case 2:
            guard let minutes = Double(pieces[0]), let seconds = Double(pieces[1]) else { return nil }
            return minutes * 60 + seconds
        default:
            return Double(value)
        }
    }

    private static func stripTags(_ value: String) -> String {
        value.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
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

    /// Sin duracion conocida (0) se acepta; si hay, se admite hasta 6 segundos de diferencia.
    static func durationMatches(_ wanted: Int, _ found: Double) -> Bool {
        guard wanted > 0, found > 0 else { return true }
        return abs(Double(wanted) - found) <= 6
    }
}
