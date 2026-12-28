//
//  PlayCountStore.swift
//  Trop
//
//  Las reproducciones de YouTube de cada cancion, segun se van viendo: vienen en las filas de la busqueda, los discos, los artistas y el inicio, y se guardan
//  para enseñarlas en cualquier lista (cola, historial, descargas...). No se le pide nada a YouTube por esto.
//

import Foundation
import SwiftUI

enum PlayCountStore {
    /// A partir de aqui la cifra se pinta en naranja.
    static let highThreshold: Int64 = 100_000_000

    private static let lock = NSLock()
    private static let queue = DispatchQueue(label: "com.686udjie.Trop.PlayCountStore", qos: .utility)
    private static let fileURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("play-counts.json")
    }()
    private static var counts: [String: Int64] = {
        guard let data = try? Data(contentsOf: fileURL) else { return [:] }
        return (try? JSONDecoder().decode([String: Int64].self, from: data)) ?? [:]
    }()
    private static var saveScheduled = false
    /// Solo se toca desde `queue`.
    private static var reported = false

    static func count(for videoId: String) -> Int64? {
        lock.lock()
        defer { lock.unlock() }
        return counts[videoId]
    }

    /// `onlyIfMissing`: la cifra de `/player` puede no contar lo mismo que la de las filas, asi que solo rellena huecos (para que no baile).
    static func note(_ count: Int64, for videoId: String, onlyIfMissing: Bool = false) {
        guard count > 0, !videoId.isEmpty else { return }
        lock.lock()
        let changed = counts[videoId] != count && !(onlyIfMissing && counts[videoId] != nil)
        if changed { counts[videoId] = count }
        let schedule = changed && !saveScheduled
        if schedule { saveScheduled = true }
        lock.unlock()
        if schedule { queue.asyncAfter(deadline: .now() + 5) { save() } }
    }

    private static func save() {
        lock.lock()
        saveScheduled = false
        let snapshot = counts
        lock.unlock()
        // La escritura, fuera del candado.
        if let data = try? JSONEncoder().encode(snapshot) { try? data.write(to: fileURL, options: .atomic) }
        if !reported {
            reported = true
            PlaybackReport.record("reproducciones: \(snapshot.count) canciones con cifra guardada")
        }
    }

    // MARK: - Leer la cifra de una fila de YouTube Music

    private static let pattern = try? NSRegularExpression(
        pattern: "^\\s*([0-9][0-9.,]*)\\s*(mil|[KMB])?\\s*(?:de\\s+)?(plays?|views?|reproducciones|visualizaciones|vistas)\\s*$",
        options: [.caseInsensitive]
    )

    /// "1.2M plays", "345K views", "1,2 M reproducciones".
    static func parse(_ text: String) -> Int64? {
        guard let pattern,
              let match = pattern.firstMatch(in: text, options: [], range: NSRange(text.startIndex..., in: text)),
              let numberRange = Range(match.range(at: 1), in: text),
              let wordRange = Range(match.range(at: 3), in: text) else { return nil }
        let word = text[wordRange].lowercased()
        // En español la coma es el decimal; en ingles separa los miles.
        let spanish = !(word.hasPrefix("play") || word.hasPrefix("view"))
        var digits = String(text[numberRange])
        if spanish {
            digits = digits.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
        } else {
            digits = digits.replacingOccurrences(of: ",", with: "")
        }
        guard let number = Double(digits) else { return nil }
        var multiplier: Double = 1
        if let suffixRange = Range(match.range(at: 2), in: text) {
            switch text[suffixRange].lowercased() {
            case "k", "mil": multiplier = 1_000
            case "m": multiplier = 1_000_000
            case "b": multiplier = 1_000_000_000
            default: break
            }
        }
        let value = number * multiplier
        guard value >= 1, value < 1e15 else { return nil }
        return Int64(value)
    }

    /// La cifra de una fila: en las de lista va en cualquier columna menos la del titulo; en las tarjetas, en el subtitulo.
    static func count(in renderer: [String: Any]) -> Int64? {
        var texts: [[String: Any]] = []
        if let columns = renderer["flexColumns"] as? [[String: Any]] {
            for column in columns.dropFirst() {
                let inner = (column["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any])
                    ?? (column["musicResponsiveListItemColumnRenderer"] as? [String: Any])
                if let text = inner?["text"] as? [String: Any] { texts.append(text) }
            }
        } else if let subtitle = renderer["subtitle"] as? [String: Any] {
            texts.append(subtitle)
        }
        for text in texts {
            for run in text["runs"] as? [[String: Any]] ?? [] {
                if let value = run["text"] as? String, let count = parse(value) { return count }
            }
        }
        return nil
    }

    // MARK: - Pintarla

    /// Lo que va detras del artista (reproducciones y duracion), para pintarlo aparte con `PlaysLine`.
    static func tail(videoId: String?, known: Int64? = nil, after: String = "", separator: String = " • ") -> AttributedString {
        line("", videoId: videoId, known: known, after: after, separator: separator)
    }

    /// "412 M reproducciones", como en las mas escuchadas de la pagina de un artista.
    static func spelled(videoId: String, known: Int64? = nil) -> AttributedString {
        guard let plays = known ?? count(for: videoId), plays > 0 else { return AttributedString() }
        var text = AttributedString(String(format: NSLocalizedString("%@ plays", comment: ""), CountText.compact(plays)))
        if plays >= highThreshold { text.foregroundColor = Color.orange }
        return text
    }

    /// "Artista • 412 M • 3:21", con la cifra en naranja cuando es muy alta. Sin cifra, queda como antes.
    static func line(_ before: String, videoId: String?, known: Int64? = nil, after: String = "", separator: String = " • ") -> AttributedString {
        var parts: [AttributedString] = []
        if !before.isEmpty { parts.append(AttributedString(before)) }
        if let plays = known ?? videoId.flatMap({ count(for: $0) }), plays > 0 {
            var piece = AttributedString(CountText.compact(plays))
            if plays >= highThreshold { piece.foregroundColor = Color.orange }
            parts.append(piece)
        }
        if !after.isEmpty { parts.append(AttributedString(after)) }
        var result = AttributedString()
        for (index, part) in parts.enumerated() {
            if index > 0 { result.append(AttributedString(separator)) }
            result.append(part)
        }
        return result
    }
}

/// Artista, reproducciones y duracion en una linea. Con un nombre largo se corta el artista: la cifra no se pierde por el final.
struct PlaysLine: View {
    let lead: String
    let tail: AttributedString
    var separator: String = " • "

    private var trailingText: AttributedString {
        guard !lead.isEmpty else { return tail }
        var text = AttributedString(separator)
        text.append(tail)
        return text
    }

    var body: some View {
        HStack(spacing: 0) {
            if !lead.isEmpty {
                Text(verbatim: lead)
                    .lineLimit(1)
            }
            if !tail.characters.isEmpty {
                Text(trailingText)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }
}
