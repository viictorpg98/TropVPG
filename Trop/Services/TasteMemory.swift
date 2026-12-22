//
//  TasteMemory.swift
//  Trop
//
//  Lo que ya sabe la app de lo que te gusta, a partir de como acaban las canciones (PlayLog.ended), sin pedirte nada:
//  - Una NOTA por cancion y otra por artista. Entera suma; saltada resta (mucho si fue en los primeros 10 s, poco si fue pasado el minuto);
//    un like suma bastante; un "no me gusta" resta bastante. Las notas se van olvidando (la mitad a los ~45 dias).
//  - Las CANCIONES OIDAS ENTERAS (las ultimas 3 fechas por cancion), para no volver a ponerlas enseguida en las radios.
//  Las canciones de una sesion de dormir (ver SleepSession) y las marcadas como de dormir NO enseñan nada: quien llama lo comprueba antes.
//  Todo va en el movil. Las claves son titulo+artista sin parentesis (`RadioBlocklist.dedupeKey`), no el id: la misma cancion con otro id cuenta igual.
//

import Foundation

final class TasteMemory: @unchecked Sendable {
    static let shared = TasteMemory()

    private struct Score: Codable {
        var value: Double
        var at: Double
    }

    private static let songsKey = "taste.songs.v1"
    private static let artistsKey = "taste.artists.v1"
    private static let heardKey = "taste.heard.v1"
    private static let halfLifeDays = 45.0
    private static let songLimit = 900
    private static let artistLimit = 400
    private static let heardLimit = 700

    private static let baseKey = "taste.base.v1"
    private static let baseLimit = 300

    private let lock = NSLock()
    /// Lo que ya escuchas de cada artista (del historial local, se recalcula en cada "Para ti" o radio y no se olvida solo): da la nota de artista desde el primer dia.
    private var base: [String: Double]
    private var songs: [String: Score]
    private var artists: [String: Score]
    private var heard: [String: [Double]]
    /// Artistas de lo que ya escuchas (de la ultima cola armada): dan un pequeño empuje a sus canciones nuevas.
    private var familiarArtists: Set<String> = []
    private var saveScheduled = false

    private init() {
        let defaults = UserDefaults.standard
        songs = Self.decode([String: Score].self, defaults.data(forKey: Self.songsKey)) ?? [:]
        artists = Self.decode([String: Score].self, defaults.data(forKey: Self.artistsKey)) ?? [:]
        heard = (defaults.dictionary(forKey: Self.heardKey) as? [String: [Double]]) ?? [:]
        base = (defaults.dictionary(forKey: Self.baseKey) as? [String: Double]) ?? [:]
    }

    /// El historial local dice cuanto escuchas a cada artista (`artistSums`: reproducciones con mas peso las recientes, por artista normalizado).
    /// Nota de base entre 0 y 1,6: con 3 reproducciones recientes de un artista pesa x1,3 al ordenar una radio, con 40 x2,2, y el tope es x2,6.
    func updateBase(artistSums: [String: Double]) {
        guard !artistSums.isEmpty else { return }
        let top = artistSums
            .map { (artist: $0.key, value: min(1.6, 0.35 * log(1 + $0.value))) }
            .sorted { $0.value > $1.value }
            .prefix(Self.baseLimit)
        var next: [String: Double] = [:]
        for entry in top { next[entry.artist] = entry.value }
        lock.lock()
        base = next
        lock.unlock()
        UserDefaults.standard.set(next, forKey: Self.baseKey)
    }

    private static func decode<T: Decodable>(_ type: T.Type, _ data: Data?) -> T? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    // MARK: - Apuntar

    /// Una cancion acaba de dejar de sonar. `reason`: entera, saltada, automatica o cortada (ver PlayLog). "Cortada" (cambiar de radio, parar) no es un juicio.
    func recordPlay(title: String, artist: String, duration: Double, elapsed: Double, reason: String) {
        RadioReactions.notePlay(title: title, artist: artist, duration: duration, elapsed: elapsed, reason: reason)
        let key = RadioBlocklist.dedupeKey(title: title, artist: artist)
        let artistKey = Self.artistKey(artist)
        // Una mezcla de AutoMix corta la cancion antes del final: con el 70 % oido ya se cuenta como entera.
        let whole = reason == "entera" || (reason == "automatica" && duration > 0 && elapsed >= duration * 0.7)
        if whole {
            add(song: key, artist: artistKey, songDelta: 1.0, artistDelta: 0.4)
            noteHeard(key)
        } else if reason == "saltada" {
            if elapsed < 10 {
                add(song: key, artist: artistKey, songDelta: -2.0, artistDelta: -0.7)
            } else if elapsed < 60 {
                add(song: key, artist: artistKey, songDelta: -1.0, artistDelta: -0.35)
            } else {
                add(song: key, artist: artistKey, songDelta: -0.3, artistDelta: -0.1)
            }
        }
    }

    func recordLike(_ song: SongItem) {
        RadioReactions.noteLike(title: song.title, artist: song.artists.first?.name ?? "")
        add(song: RadioBlocklist.dedupeKey(for: song), artist: Self.artistKey(song.artists.first?.name ?? ""), songDelta: 2.0, artistDelta: 0.8)
    }

    func recordDislike(_ song: SongItem) {
        add(song: RadioBlocklist.dedupeKey(for: song), artist: Self.artistKey(song.artists.first?.name ?? ""), songDelta: -4.0, artistDelta: -1.5)
    }

    /// Los artistas de lo que ya escuchas (se llama al armar una cola de radio).
    func noteFamiliar(_ songs: [SongItem]) {
        let names = Set(songs.compactMap { $0.artists.first?.name }.map { Self.artistKey($0) }.filter { !$0.isEmpty })
        lock.lock()
        familiarArtists = names
        lock.unlock()
    }

    private func add(song songKey: String, artist artistKey: String, songDelta: Double, artistDelta: Double) {
        let now = Date().timeIntervalSince1970
        lock.lock()
        if !songKey.hasPrefix("|") {
            songs[songKey] = Score(value: Self.decayed(songs[songKey], now: now) + songDelta, at: now)
        }
        if !artistKey.isEmpty {
            artists[artistKey] = Score(value: Self.decayed(artists[artistKey], now: now) + artistDelta, at: now)
        }
        Self.trim(&songs, limit: Self.songLimit)
        Self.trim(&artists, limit: Self.artistLimit)
        lock.unlock()
        scheduleSave()
    }

    private func noteHeard(_ key: String) {
        guard !key.hasPrefix("|") else { return }
        let now = Date().timeIntervalSince1970
        lock.lock()
        var dates = heard[key] ?? []
        dates.append(now)
        heard[key] = Array(dates.suffix(3))
        if heard.count > Self.heardLimit {
            let oldest = heard.sorted { ($0.value.last ?? 0) < ($1.value.last ?? 0) }.prefix(heard.count - Self.heardLimit)
            for entry in oldest { heard.removeValue(forKey: entry.key) }
        }
        lock.unlock()
        scheduleSave()
    }

    private static func trim(_ dictionary: inout [String: Score], limit: Int) {
        guard dictionary.count > limit else { return }
        let oldest = dictionary.sorted { $0.value.at < $1.value.at }.prefix(dictionary.count - limit)
        for entry in oldest { dictionary.removeValue(forKey: entry.key) }
    }

    // MARK: - Consultar

    /// ¿Se oyo entera hace menos de `days` dias?
    func heardRecently(key: String, days: Double) -> Bool {
        let limit = Date().timeIntervalSince1970 - days * 86_400
        lock.lock()
        defer { lock.unlock() }
        return (heard[key] ?? []).contains { $0 >= limit }
    }

    /// "artista - titulo" (normalizados) de lo oido entero hace menos de `days` dias, lo mas reciente primero.
    func recentlyHeard(days: Double) -> [String] {
        let limit = Date().timeIntervalSince1970 - days * 86_400
        lock.lock()
        defer { lock.unlock() }
        let entries = heard.compactMap { entry -> (name: String, at: Double)? in
            guard let at = entry.value.last, at >= limit, let cut = entry.key.lastIndex(of: "|") else { return nil }
            let title = String(entry.key[..<cut])
            let artist = String(entry.key[entry.key.index(after: cut)...])
            return (name: artist.isEmpty ? title : artist + " - " + title, at: at)
        }
        return entries.sorted { $0.at > $1.at }.map { $0.name }
    }

    /// El artista tiene una nota muy mala (varios saltos o un "no me gusta" recientes).
    func isDisfavored(artist: String) -> Bool {
        let now = Date().timeIntervalSince1970
        lock.lock()
        defer { lock.unlock() }
        return Self.decayed(artists[Self.artistKey(artist)], now: now) <= -2.0
    }

    /// Lo que sabe la app de cada artista, para la pantalla "Lo que sabe la radio de ti": `total` es la nota con la que ordena (lo que ya escuchas mas lo
    /// aprendido) y `learned` solo lo aprendido de enteras, saltos y me gusta (negativo = lo evita). El nombre es la clave normalizada.
    func artistOverview() -> [(key: String, total: Double, learned: Double)] {
        let now = Date().timeIntervalSince1970
        lock.lock()
        defer { lock.unlock() }
        let keys = Set(artists.keys).union(base.keys)
        return keys.map { key in
            let learned = Self.decayed(artists[key], now: now)
            return (key: key, total: learned + (base[key] ?? 0), learned: learned)
        }
    }

    /// Olvida lo aprendido de un artista (sus saltos y sus enteras). Lo que ya escuchas de el, del historial, vuelve a contar solo.
    func forget(artistKey: String) {
        lock.lock()
        artists.removeValue(forKey: artistKey)
        lock.unlock()
        scheduleSave()
    }

    /// Cuanto pesa una cancion al ordenar: 1 si no se sabe nada (la novedad sale sola); sube con lo que te gusta y baja con lo que saltas.
    func weight(for song: SongItem) -> Double {
        let now = Date().timeIntervalSince1970
        let key = RadioBlocklist.dedupeKey(for: song)
        let artistKey = Self.artistKey(song.artists.first?.name ?? "")
        lock.lock()
        let songScore = Self.decayed(songs[key], now: now)
        let baseScore = base[artistKey]
        let artistScore = Self.decayed(artists[artistKey], now: now) + (baseScore ?? 0)
        let known = baseScore == nil && !artistKey.isEmpty && familiarArtists.contains(artistKey)
        lock.unlock()
        var weight = exp(0.4 * songScore + 0.6 * artistScore)
        if known { weight *= 1.25 }
        return min(5, max(0.05, weight))
    }

    /// Al azar ponderado (Efraimidis-Spirakis): las de mas nota salen antes de media, pero no siempre las mismas.
    func weightedShuffle(_ items: [SongItem]) -> [SongItem] {
        items
            .map { song -> (song: SongItem, key: Double) in
                let u = Double.random(in: 0.000_000_1 ..< 1)
                return (song, log(u) / weight(for: song))
            }
            .sorted { $0.key > $1.key }
            .map { $0.song }
    }

    // MARK: - Guardar

    private static func decayed(_ score: Score?, now: Double) -> Double {
        guard let score else { return 0 }
        let days = max(0, now - score.at) / 86_400
        return score.value * pow(0.5, days / halfLifeDays)
    }

    private static func artistKey(_ name: String) -> String {
        HiddenArtists.normalize(name)
    }

    /// Como mucho cada 5 s (se apunta muchas veces seguidas).
    private func scheduleSave() {
        lock.lock()
        let schedule = !saveScheduled
        saveScheduled = true
        lock.unlock()
        guard schedule else { return }
        DispatchQueue.global().asyncAfter(deadline: .now() + 5) { [self] in
            lock.lock()
            saveScheduled = false
            let songsSnapshot = songs
            let artistsSnapshot = artists
            let heardSnapshot = heard
            lock.unlock()
            let defaults = UserDefaults.standard
            if let data = try? JSONEncoder().encode(songsSnapshot) { defaults.set(data, forKey: Self.songsKey) }
            if let data = try? JSONEncoder().encode(artistsSnapshot) { defaults.set(data, forKey: Self.artistsKey) }
            defaults.set(heardSnapshot, forKey: Self.heardKey)
        }
    }
}
