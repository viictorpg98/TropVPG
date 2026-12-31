//
//  TasteMemory.swift
//  Trop
//
//  Lo que sabe la app de lo que te gusta, a partir de como acaban las canciones (PlayLog.ended), sin pedirte nada. Nada se prohibe: lo que sale
//  mal solo baja en las colas. Las reglas:
//  - AHORA NO: la saltas antes de la mitad y no se te vuelve a proponer en esa escucha (termina tras 1 hora sin musica).
//  - CANSADA: la saltas en 2 ocasiones distintas (12 h o mas entre ellas) sin volver a oirla entera: baja (3 si tiene corazon). Oirla entera borra la cuenta.
//  - LA CANCION MANDA: si la has oido entera o tiene corazon, no baja por culpa de su disco ni de su artista.
//  - ARTISTA y DISCO: proporcion de canciones DISTINTAS oidas enteras frente a saltadas sin haberlas oido nunca. Un artista baja tras unas 3 canciones asi y
//    un disco tras 2; se recupera en cuanto oyes una entera. En las colaboraciones cuentan todos los artistas.
//  - Cada VERSION (remix, slowed, directo...) tiene su nota: saltar el remix no castiga la original.
//  "Entera" = llego al final o se oyo el 70 % (aunque la saltes, pongas otra o la mezcla la corte). Si no llego a sonar, no se aprende nada.
//  Las canciones de una sesion de dormir (ver SleepSession) y las marcadas como de dormir NO enseñan nada: quien llama lo comprueba antes.
//  Todo va en el movil.
//

import Foundation

/// Que hacer con una cancion al armar una cola, y por que (va al registro).
struct TasteVerdict: Sendable {
    enum Level: Int, Sendable {
        /// Nada que objetar.
        case fine
        /// De un disco o un artista que sueles saltar: baja unos puestos.
        case lowered
        /// Saltada varias veces sin volver a oirla entera: al final.
        case tired
        /// Saltada en esta escucha: no se propone.
        case notNow
    }

    var level: Level
    var reason: String

    static let fine = TasteVerdict(level: .fine, reason: "")
}

/// Una cancion en descanso, para "Tus gustos". `occasions` menor que 2: saltada en esta escucha.
struct TasteSong: Identifiable, Sendable {
    let id: String
    let title: String
    let artist: String
    let occasions: Int
}

/// Canciones distintas de un artista oidas enteras y saltadas sin haberlas oido nunca. `id` es el nombre normalizado.
struct TasteArtist: Identifiable, Sendable {
    let id: String
    var whole = 0
    var skipped = 0
}

struct TasteSummary: Sendable {
    var resting: [TasteSong] = []
    var lowered: [TasteArtist] = []
    /// Cuentas de cada artista en el periodo pedido.
    var artists: [String: TasteArtist] = [:]
}

final class TasteMemory: @unchecked Sendable {
    static let shared = TasteMemory()

    private struct Record: Codable {
        var artists: [String]
        var album: String?
        /// Saltos antes de la mitad en ocasiones distintas desde la ultima vez que se oyo entera.
        var skips: [Double] = []
        /// El ultimo salto (para el "ahora no").
        var skippedAt: Double?
        var wholeAt: Double?
        var at: Double
        /// Como se llama, para enseñarla en "Tus gustos".
        var title: String?
        var artist: String?
        var videoId: String?
    }

    /// Canciones distintas oidas enteras (`good`) y saltadas sin haberlas oido nunca (`bad`), con lo viejo contando menos.
    private struct Tally {
        var good = 0.0
        var bad = 0.0
        /// Cuando se oyo entera la ultima, y cuando se salto cada una de las rechazadas.
        var lastWholeAt = 0.0
        var rejections: [Double] = []

        /// Entre 0 y 1; sin datos, 0,75. `prior`: cuantas canciones "de regalo" pesan antes de creerse lo observado. No baja de la mitad mientras no haya
        /// `needed` canciones distintas rechazadas DESPUES de la ultima oida entera: asi oir una entera lo recupera en el momento.
        func ratio(prior: Double, needed: Int) -> Double {
            let value = (good + prior * TasteMemory.neutral) / (good + bad + prior)
            let since = rejections.filter { $0 > lastWholeAt }.count
            return since < needed ? max(TasteMemory.lowRatio, value) : value
        }

        mutating func add(good isGood: Bool, weight: Double, wholeAt: Double, skippedAt: Double) {
            if isGood {
                good += weight
                lastWholeAt = max(lastWholeAt, wholeAt)
            } else {
                bad += weight
                rejections.append(skippedAt)
            }
        }
    }

    private static let recordsKey = "taste.records.v2"
    private static let albumsKey = "taste.albums.v2"
    private static let sessionKey = "taste.session.v2"
    private static let heardKey = "taste.heard.v1"
    private static let baseKey = "taste.base.v1"

    private static let halfLifeDays = 45.0
    private static let recordLimit = 1500
    private static let heardLimit = 700
    private static let baseLimit = 300
    private static let albumLimit = 2500
    /// Sin musica este rato, empieza otra escucha.
    private static let sessionGap = 3600.0
    /// Dos saltos mas juntos que esto son la misma ocasion.
    private static let occasionGap = 12.0 * 3600
    /// Los saltos mas viejos que esto ya no cuentan para "cansada".
    private static let skipWindow = 60.0 * 86_400
    private static let neutral = 0.75
    private static let lowRatio = 0.5
    private static let artistPrior = 4.0
    private static let albumPrior = 2.0
    /// Canciones distintas rechazadas (desde la ultima oida entera) para que un artista o un disco bajen.
    private static let artistNeeded = 3
    private static let albumNeeded = 2

    private let lock = NSLock()
    private var records: [String: Record]
    private var heard: [String: [Double]]
    /// Lo que ya escuchas de cada artista (del historial local, se recalcula en cada "Para ti" o radio): empuja sus canciones desde el primer dia.
    private var base: [String: Double]
    /// Disco de las canciones que llegan sin el (las radios de YouTube lo traen aparte).
    private var albums: [String: String]
    private var liked: Set<String> = []
    private var sessionStart: Double
    private var lastMusicAt: Double
    /// Artistas de lo que ya escuchas (de la ultima cola armada): dan un pequeño empuje a sus canciones nuevas.
    private var familiarArtists: Set<String> = []
    /// Cuentas por artista y por disco, calculadas a partir de `records` cuando hace falta.
    private var artistTallies: [String: Tally]?
    private var albumTallies: [String: Tally] = [:]
    private var saveScheduled = false
    /// Cuando se guardo por ultima vez la escucha actual (no hace falta mas de una vez por minuto).
    private var sessionSavedAt = 0.0
    /// Lo apartado que ya se ha apuntado en el registro en esta escucha.
    private var reported: Set<String> = []

    private init() {
        let defaults = UserDefaults.standard
        heard = (defaults.dictionary(forKey: Self.heardKey) as? [String: [Double]]) ?? [:]
        base = (defaults.dictionary(forKey: Self.baseKey) as? [String: Double]) ?? [:]
        albums = (defaults.dictionary(forKey: Self.albumsKey) as? [String: String]) ?? [:]
        let session = defaults.array(forKey: Self.sessionKey) as? [Double] ?? []
        sessionStart = session.first ?? 0
        lastMusicAt = session.count > 1 ? session[1] : 0
        if let data = defaults.data(forKey: Self.recordsKey), let stored = try? JSONDecoder().decode([String: Record].self, from: data) {
            records = stored
        } else {
            // Primera vez: se parte de lo que ya se habia oido entero. Las notas negativas de antes no se arrastran (contaban mal los saltos).
            var seeded: [String: Record] = [:]
            for (key, dates) in heard {
                guard let last = dates.last, let cut = key.lastIndex(of: "|") else { continue }
                let artist = String(key[key.index(after: cut)...])
                seeded[key] = Record(artists: artist.isEmpty ? [] : [artist], wholeAt: last, at: last)
            }
            records = seeded
            for old in ["taste.songs.v1", "taste.artists.v1", "playback.skips.v1"] { defaults.removeObject(forKey: old) }
        }
    }

    // MARK: - Claves

    /// Titulo sin parentesis + primer artista (`RadioBlocklist.dedupeKey`) y ademas la version, para que cada remix o directo tenga su nota.
    private static func scoreKey(title: String, artist: String) -> String {
        let base = RadioBlocklist.dedupeKey(title: title, artist: artist)
        let lower = title.lowercased()
        let versions = ["remix", "slowed", "sped up", "reverb", "nightcore", "acoustic", "acústic", "acustic", "en vivo", "(live", "- live", "live at", "directo", "instrumental"]
        let found = versions.filter { lower.contains($0) }
        return found.isEmpty ? base : base + "#" + found.joined(separator: "+")
    }

    private static func albumKey(_ album: String?, artist: String) -> String? {
        guard let album, !album.isEmpty else { return nil }
        return RadioBlocklist.dedupeKey(title: album, artist: artist)
    }

    private static func artistKeys(_ names: [String]) -> [String] {
        names.map { HiddenArtists.normalize($0) }.filter { !$0.isEmpty }
    }

    // MARK: - Apuntar

    /// Esta sonando musica (lo llama PlaybackStateService, cada 5 s): sirve para saber cuando empieza otra escucha. Solo guarda esas dos horas.
    func touchMusic() {
        let now = Date().timeIntervalSince1970
        lock.lock()
        let started = now - lastMusicAt > Self.sessionGap
        if started {
            sessionStart = now
            reported = []
        }
        lastMusicAt = now
        let save = started || now - sessionSavedAt >= 60
        if save { sessionSavedAt = now }
        let session = [sessionStart, lastMusicAt]
        lock.unlock()
        if save { UserDefaults.standard.set(session, forKey: Self.sessionKey) }
    }

    /// Los "me gusta" de ahora (lo llama LikeStore).
    func setLiked(_ videoIds: Set<String>) {
        lock.lock()
        liked = videoIds
        lock.unlock()
    }

    /// El disco de una cancion que llega sin el.
    func noteAlbum(videoId: String, name: String) {
        guard !videoId.isEmpty, !name.isEmpty else { return }
        lock.lock()
        let changed = albums[videoId] != name
        albums[videoId] = name
        if albums.count > Self.albumLimit {
            for key in Array(albums.keys.prefix(albums.count - Self.albumLimit + 500)) where key != videoId { albums.removeValue(forKey: key) }
        }
        lock.unlock()
        if changed { scheduleSave() }
    }

    /// Una cancion acaba de dejar de sonar. `reason`: entera, saltada, automatica o cortada (ver PlayLog). `elapsed`: segundos que de verdad sonaron.
    func recordPlay(videoId: String, title: String, artists names: [String], album: String?, duration: Double, elapsed: Double, reason: String) {
        let first = names.first ?? ""
        RadioReactions.notePlay(title: title, artist: first, duration: duration, elapsed: elapsed, reason: reason)
        // Cambiar de cancion o parar ("cortada") no es un rechazo. Con el 70 % oido cuenta como entera, acabe como acabe.
        let whole = reason == "entera" || (duration > 0 && elapsed >= duration * 0.7)
        // Con menos de 1 s no llego a sonar: no se aprende nada.
        let early = !whole && reason == "saltada" && elapsed >= 1 && (duration > 0 ? elapsed < duration * 0.5 : elapsed < 60)
        guard whole || early else { return }
        let key = Self.scoreKey(title: title, artist: first)
        guard !key.hasPrefix("|") else { return }
        let now = Date().timeIntervalSince1970
        lock.lock()
        var record = records[key] ?? Record(artists: [], at: now)
        record.artists = Self.artistKeys(names)
        record.album = Self.albumKey(album ?? albums[videoId], artist: first) ?? record.album
        record.at = now
        record.title = title
        record.artist = first
        record.videoId = videoId
        if whole {
            record.skips = []
            record.skippedAt = nil
            record.wholeAt = now
        } else {
            record.skips = record.skips.filter { now - $0 < Self.skipWindow }
            if now - (record.skips.last ?? 0) >= Self.occasionGap { record.skips = Array((record.skips + [now]).suffix(6)) }
            record.skippedAt = now
        }
        let occasions = record.skips.count
        let everWhole = record.wholeAt != nil
        store(record, key: key)
        lock.unlock()
        if whole {
            noteHeard(RadioBlocklist.dedupeKey(title: title, artist: first))
        } else {
            PlaybackReport.record("gustos: «\(title)» saltada a los \(Int(elapsed)) s: no vuelve en esta escucha (ocasion \(occasions)\(everWhole ? ", ya la habia oido entera" : ""))")
        }
        scheduleSave()
    }

    func recordLike(_ song: SongItem) {
        RadioReactions.noteLike(title: song.title, artist: song.artists.first?.name ?? "")
        judge(song) { record, now in
            record.skips = []
            record.skippedAt = nil
            record.wholeAt = now
        }
    }

    func recordDislike(_ song: SongItem) {
        // La cancion en si ya no vuelve a salir (LikeStore); esto es para que cuente contra su disco y su artista.
        judge(song) { record, now in
            record.skips = [now]
            record.wholeAt = nil
        }
    }

    private func judge(_ song: SongItem, _ change: (inout Record, Double) -> Void) {
        let first = song.artists.first?.name ?? ""
        let key = Self.scoreKey(title: song.title, artist: first)
        guard !key.hasPrefix("|") else { return }
        let now = Date().timeIntervalSince1970
        lock.lock()
        var record = records[key] ?? Record(artists: [], at: now)
        record.artists = Self.artistKeys(song.artists.map(\.name))
        record.album = Self.albumKey(song.album ?? albums[song.videoId], artist: first) ?? record.album
        record.at = now
        record.title = song.title
        record.artist = first
        record.videoId = song.videoId
        change(&record, now)
        store(record, key: key)
        lock.unlock()
        scheduleSave()
    }

    /// Con el candado puesto.
    private func store(_ record: Record, key: String) {
        records[key] = record
        if records.count > Self.recordLimit {
            let oldest = records.sorted { $0.value.at < $1.value.at }.prefix(records.count - Self.recordLimit)
            for entry in oldest { records.removeValue(forKey: entry.key) }
        }
        artistTallies = nil
    }

    /// Los artistas de lo que ya escuchas (se llama al armar una cola de radio).
    func noteFamiliar(_ songs: [SongItem]) {
        let names = Set(songs.flatMap { Self.artistKeys($0.artists.map(\.name)) })
        lock.lock()
        familiarArtists = names
        lock.unlock()
    }

    /// El historial local dice cuanto escuchas a cada artista (`artistSums`: reproducciones con mas peso las recientes, por artista normalizado).
    /// Nota de base entre 0 y 1,6: con 3 reproducciones recientes de un artista pesa x1,3 al ordenar una radio, con 40 x2,2, y como mucho x2,6.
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
    }

    // MARK: - Consultar

    /// Que hacer con esta cancion al armar una cola. Lo que se aparta queda en el registro (una vez por cancion y escucha), pase por la cola que pase.
    func verdict(for song: SongItem) -> TasteVerdict {
        lock.lock()
        let result = lockedVerdict(for: song)
        let fresh = result.level != .fine && reported.insert("\(result.level.rawValue)|\(song.videoId)").inserted
        lock.unlock()
        if fresh {
            let what = result.level == .notNow ? "no se propone" : "baja"
            PlaybackReport.record("gustos: \(what) «\(song.title)» de \(song.artists.first?.name ?? "?") (\(result.reason))")
        }
        return result
    }

    private func lockedVerdict(for song: SongItem) -> TasteVerdict {
        let now = Date().timeIntervalSince1970
        let first = song.artists.first?.name ?? ""
        let record = records[Self.scoreKey(title: song.title, artist: first)]
        if let skipped = record?.skippedAt, skipped >= sessionStart, now - lastMusicAt < Self.sessionGap {
            return TasteVerdict(level: .notNow, reason: "saltada en esta escucha")
        }
        let hearted = liked.contains(song.videoId) || song.likeStatus == "LIKE"
        let occasions = record?.skips.filter { now - $0 < Self.skipWindow }.count ?? 0
        if occasions >= (hearted ? 3 : 2) {
            return TasteVerdict(level: .tired, reason: "saltada en \(occasions) ocasiones sin oirla entera")
        }
        if hearted || record?.wholeAt != nil || heard[RadioBlocklist.dedupeKey(for: song)] != nil { return .fine }
        rebuildTallies()
        let albumName = song.album ?? albums[song.videoId]
        if let key = Self.albumKey(albumName, artist: first), let tally = albumTallies[key], tally.ratio(prior: Self.albumPrior, needed: Self.albumNeeded) < Self.lowRatio {
            return TasteVerdict(level: .lowered, reason: "del disco \(albumName ?? "?"), que sueles saltar")
        }
        if artistRatio(of: song) < Self.lowRatio {
            return TasteVerdict(level: .lowered, reason: "de \(first), a quien sueles saltar")
        }
        return .fine
    }

    /// Con el candado puesto.
    private func rebuildTallies() {
        guard artistTallies == nil else { return }
        let now = Date().timeIntervalSince1970
        var artists: [String: Tally] = [:]
        var discs: [String: Tally] = [:]
        for record in records.values {
            let weight = pow(0.5, max(0, now - record.at) / 86_400 / Self.halfLifeDays)
            let good = record.wholeAt != nil
            guard good || !record.skips.isEmpty else { continue }
            let wholeAt = record.wholeAt ?? 0
            let skippedAt = record.skips.last ?? record.at
            for artist in record.artists {
                artists[artist, default: Tally()].add(good: good, weight: weight, wholeAt: wholeAt, skippedAt: skippedAt)
            }
            if let album = record.album {
                discs[album, default: Tally()].add(good: good, weight: weight, wholeAt: wholeAt, skippedAt: skippedAt)
            }
        }
        artistTallies = artists
        albumTallies = discs
    }

    /// Media de los artistas de la cancion (todos, no solo el primero). Con el candado puesto.
    private func artistRatio(of song: SongItem) -> Double {
        rebuildTallies()
        let names = Self.artistKeys(song.artists.map(\.name))
        guard !names.isEmpty else { return Self.neutral }
        let ratios = names.map { (artistTallies?[$0] ?? Tally()).ratio(prior: Self.artistPrior, needed: Self.artistNeeded) }
        return ratios.reduce(0, +) / Double(ratios.count)
    }

    /// Cuanto apetece por como te ha ido con ella, con su disco y con sus artistas (1 = no se sabe nada). Sin contar cuanto escuchas al artista.
    func taste(for song: SongItem) -> Double {
        lock.lock()
        defer { lock.unlock() }
        return lockedTaste(for: song)
    }

    private func lockedTaste(for song: SongItem) -> Double {
        let verdict = lockedVerdict(for: song)
        let first = song.artists.first?.name ?? ""
        let record = records[Self.scoreKey(title: song.title, artist: first)]
        let own = liked.contains(song.videoId) || record?.wholeAt != nil
        var factor = pow(artistRatio(of: song) / Self.neutral, 2)
        if let key = Self.albumKey(song.album ?? albums[song.videoId], artist: first), let tally = albumTallies[key] {
            factor *= tally.ratio(prior: Self.albumPrior, needed: Self.albumNeeded) / Self.neutral
        }
        // La cancion manda: lo que te gusta no baja por su disco ni su artista.
        if own { factor = max(1, factor) * 1.5 }
        // Cada ocasion en que la saltaste resta: con corazon aguanta dos antes de "cansada", y con dos no puede pesar mas que con una.
        let now = Date().timeIntervalSince1970
        let occasions = record?.skips.filter { now - $0 < Self.skipWindow }.count ?? 0
        if verdict.level != .tired { factor *= pow(0.6, Double(occasions)) }
        if verdict.level == .tired { factor *= 0.15 }
        if verdict.level == .notNow { factor *= 0.02 }
        return max(0.02, factor)
    }

    /// Lo que escuchas de sus artistas segun el historial (0 a 1,6).
    func familiarity(of song: SongItem) -> Double {
        let names = Self.artistKeys(song.artists.map(\.name))
        lock.lock()
        defer { lock.unlock() }
        return names.compactMap { base[$0] }.max() ?? 0
    }

    /// Cuanto pesa una cancion al ordenar una radio: el gusto por lo que ya escuchas de sus artistas.
    func weight(for song: SongItem) -> Double {
        let names = Self.artistKeys(song.artists.map(\.name))
        lock.lock()
        defer { lock.unlock() }
        let familiar = names.compactMap { base[$0] }.max()
        var weight = lockedTaste(for: song) * exp(0.6 * (familiar ?? 0))
        if familiar == nil, names.contains(where: { familiarArtists.contains($0) }) { weight *= 1.25 }
        return max(0.02, weight)
    }

    /// Al azar ponderado (Efraimidis-Spirakis): las de mas peso salen antes de media, pero no siempre las mismas.
    func weightedShuffle(_ items: [SongItem]) -> [SongItem] {
        items
            .map { song -> (song: SongItem, key: Double) in
                let u = Double.random(in: 0.000_000_1 ..< 1)
                return (song, log(u) / weight(for: song))
            }
            .sorted { $0.key > $1.key }
            .map { $0.song }
    }

    /// ¿Se oyo entera hace menos de `days` dias? (`key`: `RadioBlocklist.dedupeKey`.)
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

    /// Lo que enseña "Tus gustos": lo que esta en descanso, los artistas que salen menos y, desde `since`, las cuentas de cada artista.
    func summary(since: Date) -> TasteSummary {
        let now = Date().timeIntervalSince1970
        let limit = since.timeIntervalSince1970
        lock.lock()
        defer { lock.unlock() }
        rebuildTallies()
        var result = TasteSummary()
        var all: [String: TasteArtist] = [:]
        var resting: [(song: TasteSong, at: Double)] = []
        for (key, record) in records {
            let occasions = record.skips.filter { now - $0 < Self.skipWindow }.count
            let hearted = record.videoId.map { liked.contains($0) } ?? false
            var justSkipped = false
            if let skipped = record.skippedAt { justSkipped = skipped >= sessionStart && now - lastMusicAt < Self.sessionGap }
            if justSkipped || occasions >= (hearted ? 3 : 2) {
                let parts = key.components(separatedBy: "|")
                let title = record.title ?? (parts.first ?? key).capitalized
                let artist = record.artist ?? (record.artists.first ?? "").capitalized
                resting.append((song: TasteSong(id: key, title: title, artist: artist, occasions: occasions), at: record.at))
            }
            let good = record.wholeAt != nil
            guard good || !record.skips.isEmpty else { continue }
            for name in record.artists {
                var total = all[name] ?? TasteArtist(id: name)
                if good { total.whole += 1 } else { total.skipped += 1 }
                all[name] = total
                if record.at >= limit {
                    var recent = result.artists[name] ?? TasteArtist(id: name)
                    if good { recent.whole += 1 } else { recent.skipped += 1 }
                    result.artists[name] = recent
                }
            }
        }
        result.resting = resting.sorted { $0.at > $1.at }.prefix(30).map { $0.song }
        let tallies = artistTallies ?? [:]
        result.lowered = all.values
            .filter { (tallies[$0.id] ?? Tally()).ratio(prior: Self.artistPrior, needed: Self.artistNeeded) < Self.lowRatio }
            .sorted { ($0.skipped, $1.id) > ($1.skipped, $0.id) }
        return result
    }

    /// Saca una cancion del descanso: olvida sus saltos.
    func restore(songKey: String) {
        lock.lock()
        records[songKey]?.skips = []
        records[songKey]?.skippedAt = nil
        artistTallies = nil
        lock.unlock()
        scheduleSave()
    }

    /// Olvida lo aprendido de un artista (sus saltos y sus enteras). Lo que ya escuchas de el, del historial, vuelve a contar solo.
    func forget(artistKey: String) {
        lock.lock()
        records = records.filter { !$0.value.artists.contains(artistKey) }
        artistTallies = nil
        lock.unlock()
        scheduleSave()
    }

    // MARK: - Guardar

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
            let recordsSnapshot = records
            let heardSnapshot = heard
            let albumsSnapshot = albums
            lock.unlock()
            let defaults = UserDefaults.standard
            if let data = try? JSONEncoder().encode(recordsSnapshot) { defaults.set(data, forKey: Self.recordsKey) }
            defaults.set(heardSnapshot, forKey: Self.heardKey)
            defaults.set(albumsSnapshot, forKey: Self.albumsKey)
        }
    }
}
