//
//  TasteStyles.swift
//  Trop
//
//  "Tu estilo" de la pantalla Tus gustos: Gemini solo dice de que estilo es cada artista (de una lista cerrada, y se guarda para no volver a
//  preguntarlo); los porcentajes los calcula la app con lo que has oido de verdad. Sin clave o sin conexion se usa lo ya guardado.
//

import Foundation

enum TasteStyles {
    /// Los estilos posibles (claves de texto de la app, en ingles).
    static let all = [
        "Latin Urban", "Rap & Trap", "Pop", "Rock", "Electronic", "Flamenco & Rumba", "Tropical Latin", "R&B & Soul", "Indie",
        "Classical & Instrumental", "Other"
    ]
    static let unknown = "unknown"
    private static let cacheKey = "taste.artistStyles.v1"
    private static let batch = 60

    static var cached: [String: String] {
        (UserDefaults.standard.dictionary(forKey: cacheKey) as? [String: String]) ?? [:]
    }

    /// Pregunta por los artistas que faltan (`artists`: clave y nombre, de mas oido a menos) y devuelve todo lo que se sabe.
    @MainActor
    static func classify(_ artists: [(key: String, name: String)]) async -> [String: String] {
        var known = cached
        let missing = Array(artists.filter { known[$0.key] == nil }.prefix(batch))
        guard !missing.isEmpty, !RadioSettings.apiKey.isEmpty, NetworkMonitor.shared.hasConnection else { return known }
        let system = """
        Clasificas artistas de musica por su estilo principal. Responde SOLO con JSON: {"estilos": ["...", "..."]}, un estilo por artista y en el mismo orden \
        de la lista. Usa exactamente uno de estos textos: \(all.joined(separator: " | ")) | \(unknown). Latin Urban es reggaeton y urbano latino; Rap & Trap \
        es rap, trap y hip hop en cualquier idioma; Tropical Latin es salsa, bachata y merengue. Si no conoces al artista o dudas, pon \(unknown).
        """
        let prompt = missing.enumerated().map { "\($0.offset + 1). \($0.element.name)" }.joined(separator: "\n")
        do {
            let json = try await Gemini.text(system: system, prompt: prompt, temperature: 0.1, timeout: 25)
            guard let data = json.data(using: .utf8),
                  let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let styles = object["estilos"] as? [String], styles.count == missing.count else {
                PlaybackReport.record("gustos: la respuesta de estilos no cuadra con los \(missing.count) artistas")
                return known
            }
            for (artist, style) in zip(missing, styles) {
                known[artist.key] = all.contains(style) ? style : unknown
            }
            UserDefaults.standard.set(known, forKey: cacheKey)
            PlaybackReport.record("gustos: estilos de \(missing.count) artistas")
        } catch {
            PlaybackReport.record("gustos: no se pudieron pedir los estilos (\(error.localizedDescription))")
        }
        return known
    }
}
