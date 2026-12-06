//
//  RadioOrigin.swift
//  Trop
//
//  De donde es el artista de una cancion (si es de Canarias, la tierra de Pitirre, o de Puerto Rico, la de Chuleta), para que el personaje de esa tierra pueda reaccionar con naturalidad.
//  No es una lista fija ni algo que invente Gemini: se consulta MusicBrainz (base de datos musical publica, sin cuenta ni clave; solo se le manda el nombre del artista) y el resultado
//  se guarda en el movil. Si MusicBrainz no responde, o el nombre es ambiguo, no hay dato y la pieza sale como siempre; un error nunca se guarda como "no hay dato".
//

import Foundation

enum RadioOrigin {
    private enum Verdict: String {
        case canarias, puertoRico, other
    }

    private static let key = "radio.origin.v1"
    /// Tras un fallo de red o un "servidor ocupado" no se vuelve a preguntar durante un par de minutos (la radio no espera por esto).
    nonisolated(unsafe) private static var pauseUntil = Date.distantPast

    /// Palabras (sin acentos ni mayusculas) que, en la zona o la nota de un artista, indican Canarias.
    private static let canaryWords = ["canari", "canary", "las palmas", "tenerife", "gran canaria", "lanzarote", "fuerteventura", "la gomera", "el hierro"]

    /// El bloque para el prompt de una pieza ("" si no hay dato de ninguno de los dos artistas).
    static func block(previous: SongItem?, next: SongItem) async -> String {
        var lines: [String] = []
        if let previous, let line = await line(for: previous, role: "acaba de sonar") { lines.append(line) }
        if let line = await line(for: next, role: "suena a continuacion") { lines.append(line) }
        guard !lines.isEmpty else { return "" }
        return "DATO REAL DE ORIGEN (lo sabes tu, como lo sabria cualquier locutor de musica; es lo unico que sabes de donde es el artista, no inventes nada mas de el ni de su vida; los locutores NO son ese artista):\n"
            + lines.joined(separator: "\n") + "\n"
    }

    /// Los artistas cuyo origen ya se le ha dado a la radio en esta sesion: un locutor de verdad no repite de donde es un artista cada vez que suena.
    nonisolated(unsafe) private static var offered = Set<String>()

    private static func line(for song: SongItem, role: String) async -> String? {
        guard let name = song.artists.first?.name.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        guard !offered.contains(normalized(name)) else { return nil }
        let found = await verdict(for: name)
        if found != .other { offered.insert(normalized(name)) }
        switch found {
        case .canarias: return "- «\(name)» (artista de la cancion que \(role)) tiene vinculo con Canarias, la tierra de Pitirre."
        case .puertoRico: return "- «\(name)» (artista de la cancion que \(role)) es de Puerto Rico, la tierra de Chuleta."
        case .other: return nil
        }
    }

    private static func normalized(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "es")).lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func verdict(for name: String) async -> Verdict {
        let id = normalized(name)
        var saved = (UserDefaults.standard.dictionary(forKey: key) as? [String: String]) ?? [:]
        if let raw = saved[id], let known = Verdict(rawValue: raw) { return known }
        guard Date() >= pauseUntil else { return .other }
        guard let found = await lookup(name) else {
            pauseUntil = Date().addingTimeInterval(120)
            PlaybackReport.record("radio: origen de «\(name)»: MusicBrainz no responde (se reintenta mas tarde)")
            return .other
        }
        saved[id] = found.rawValue
        UserDefaults.standard.set(saved, forKey: key)
        PlaybackReport.record("radio: origen de «\(name)»: \(found.rawValue)")
        return found
    }

    /// Pregunta a MusicBrainz. `nil` = no se ha podido saber (red, servidor ocupado); `.other` = se sabe que no es de Canarias ni de Puerto Rico, o no hay un unico artista con ese nombre.
    private static func lookup(_ name: String) async -> Verdict? {
        // Los signos de la sintaxis de busqueda de MusicBrainz (Lucene) se quitan del nombre para que no rompan la consulta.
        let clean = name.map { "+-&|!(){}[]^\"~*?:\\/".contains($0) ? " " : String($0) }.joined()
        var components = URLComponents(string: "https://musicbrainz.org/ws/2/artist/")
        components?.queryItems = [
            URLQueryItem(name: "query", value: clean),
            URLQueryItem(name: "fmt", value: "json"),
            URLQueryItem(name: "limit", value: "5")
        ]
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url)
        request.setValue("SonarRadio/1.0 (app personal)", forHTTPHeaderField: "User-Agent")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 2.5
        configuration.timeoutIntervalForResource = 3
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        for attempt in 0..<2 {
            guard let (data, _) = try? await session.data(for: request),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            // "El servidor esta ocupado": un unico reintento corto.
            if object["error"] != nil {
                if attempt == 0 {
                    try? await Task.sleep(nanoseconds: 800_000_000)
                    continue
                }
                return nil
            }
            return classify(object["artists"] as? [[String: Any]] ?? [], name: name)
        }
        return nil
    }

    /// Solo vale un artista cuyo nombre coincide exactamente y que es el unico asi (con dos del mismo nombre no se sabe cual es).
    private static func classify(_ artists: [[String: Any]], name: String) -> Verdict {
        let target = normalized(name)
        let exact = artists.filter { artist in
            let score = (artist["score"] as? Int) ?? 0
            return score >= 95 && normalized((artist["name"] as? String) ?? "") == target
        }
        guard exact.count == 1, let artist = exact.first else { return .other }
        let country = (artist["country"] as? String) ?? ""
        let area = ((artist["area"] as? [String: Any])?["name"] as? String) ?? ""
        let begin = ((artist["begin-area"] as? [String: Any])?["name"] as? String) ?? ""
        let note = (artist["disambiguation"] as? String) ?? ""
        let text = normalized([area, begin, note].joined(separator: " | "))
        if canaryWords.contains(where: { text.contains($0) }) { return .canarias }
        if country == "PR" || text.contains("puerto rico") { return .puertoRico }
        return .other
    }
}
