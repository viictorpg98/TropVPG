//
//  RadioPlanner.swift
//  Trop
//
//  De lo que dices a lo que suena: la RECETA (Gemini convierte "reguetón del antiguo" en busquedas, artistas y epoca; probado en el PC, speechify-prueba\
//  radio-peticion2.py), la frase con la que confirman los locutores (en una llamada APARTE, para que sus reintentos no retrasen la musica) y la COLA de
//  canciones (busquedas en YouTube Music una tras otra y como mucho dos radios: los fallos de YouTube vienen del ritmo de peticiones). Todo pasa por el
//  filtro de "Para ti" (musica de dormir, artistas ocultos, "no me gusta") y por el de "Esto no, en la radio".
//

import Foundation

struct RadioRecipe {
    var summary: String
    var searches: [String]
    var artists: [String]
    var songs: [String]
    var avoid: [String]
    var confidence: Double
    var usesTaste: Bool
    /// La epoca pedida como rango ("2000-2009"), o "" si la peticion no habla de epoca.
    var era = ""
    /// Lo que dijo la persona (para que el filtro de la cola sepa que se pidio).
    var request = ""
    /// Receta nueva (2026-12-17): Gemini interpreta la peticion y ELIGE las canciones (`songs`, "Artista - Titulo"); YouTube Music solo las busca. `interpretation` es lo que entendio.
    var picked = false
    var interpretation = ""
    /// Pide novedades: las canciones salen de los lanzamientos recientes de `artists` (paginas de artista de YouTube Music, con su año), no de la memoria del modelo.
    var wantsNew = false
}

/// Lo que va pasando mientras se busca una cola.
enum RadioSearchEvent {
    /// Empieza con la siguiente propuesta de Gemini.
    case searching
    /// Encontrada una que entra (nueva para ti: las oidas hace poco solo entran al final, si hacen falta).
    case found(SongItem)
}

/// Lo que devuelve armar una cola: las canciones que ya estan buscadas y lo que falta por buscar de la tanda (se busca despues, con la musica ya sonando).
struct RadioQueue {
    var songs: [SongItem]
    var requests: Int
    /// Canciones "Artista - Titulo" que Gemini eligio y todavia no se han buscado en YouTube Music.
    var pendingSongs: [String] = []
    /// Artistas de los que todavia hay que buscar los lanzamientos recientes (peticiones de novedades).
    var pendingArtists: [String] = []
    /// De donde sale cada cancion (por id): para el registro y para saber que parte de la cola se salta mas.
    var sources: [String: String] = [:]
}

/// Lo que haces con cada cancion de la radio desde que empezo (entera, saltada, me gusta): se le cuenta a Gemini al pedir la siguiente tanda, para que siga por lo que te gusta.
enum RadioReactions {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var entries: [String] = []

    static func reset() {
        lock.lock()
        entries = []
        lock.unlock()
    }

    private static func append(_ line: String) {
        lock.lock()
        entries.append(line)
        if entries.count > 60 { entries.removeFirst(entries.count - 60) }
        lock.unlock()
    }

    /// Una cancion acaba de dejar de sonar (mismos motivos que `TasteMemory.recordPlay`): solo cuentan las oidas enteras y las saltadas.
    static func notePlay(title: String, artist: String, duration: Double, elapsed: Double, reason: String) {
        let label = artist.isEmpty ? title : "\(artist) - \(title)"
        let whole = reason == "entera" || (duration > 0 && elapsed >= duration * 0.7)
        if whole {
            append("ENTERA: \(label)")
        } else if reason == "saltada" {
            append(elapsed < 60 ? "SALTADA A LOS \(Int(elapsed)) s: \(label)" : "SALTADA tras oirla \(Int(elapsed)) s: \(label)")
        }
    }

    static func noteLike(title: String, artist: String) {
        append("ME GUSTA (le dio al corazon): " + (artist.isEmpty ? title : "\(artist) - \(title)"))
    }

    static func summary() -> String {
        lock.lock()
        defer { lock.unlock() }
        return entries.map { "- " + $0 }.joined(separator: "\n")
    }
}

struct RadioTaste {
    let text: String
    let familiar: [SongItem]
    /// Los artistas que mas escucha (de mas a menos), para las sugerencias y para "Sónar FM para ti".
    var artists: [String] = []
}

/// Las canciones a las que has dicho "Esto no, en la radio" (solo afecta a la radio).
enum RadioBlocklist {
    private static let storageKey = "radio.blocklist.v1"

    static func key(for song: SongItem) -> String {
        HiddenArtists.normalize(song.title) + "|" + HiddenArtists.normalize(song.artists.first?.name ?? "")
    }

    /// Para no repetir la misma cancion con otra version: como `key`, pero sin lo que va entre parentesis o corchetes en el titulo
    /// ("(feat. ...)", "(Remastered)"): "HIJO DE VOLCAN" y "HIJO DE VOLCAN (feat. Los Gofiones)" son la misma.
    static func dedupeKey(for song: SongItem) -> String {
        dedupeKey(title: song.title, artist: song.artists.first?.name ?? "")
    }

    /// Lo mismo con el titulo y el primer artista sueltos (para el registro de lo escuchado).
    static func dedupeKey(title fullTitle: String, artist: String) -> String {
        var title = fullTitle
        while let open = title.firstIndex(where: { $0 == "(" || $0 == "[" }),
              let close = title[open...].firstIndex(where: { $0 == ")" || $0 == "]" }) {
            title.removeSubrange(open...close)
        }
        let base = title.trimmingCharacters(in: .whitespaces)
        return HiddenArtists.normalize(base.isEmpty ? fullTitle : base) + "|" + HiddenArtists.normalize(artist)
    }

    private static var saved: [String] {
        UserDefaults.standard.stringArray(forKey: storageKey) ?? []
    }

    static func contains(_ song: SongItem) -> Bool {
        let entries = saved
        return entries.contains(song.videoId) || entries.contains(key(for: song))
    }

    static func add(_ song: SongItem) {
        var entries = saved
        entries.append(song.videoId)
        entries.append(key(for: song))
        UserDefaults.standard.set(Array(entries.suffix(400)), forKey: storageKey)
    }
}

/// Las ultimas canciones que la radio ha puesto o encolado (por titulo y artista): al armar una cola nueva pasan al final de cada lista, asi que solo
/// suenan si no quedan otras. No es una exclusion dura: una radio nunca se queda corta de canciones.
enum RadioMemory {
    private static let storageKey = "radio.recentSongs.v1"
    private static let limit = 150

    static var recentKeys: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: storageKey) ?? [])
    }

    static func note(_ songs: [SongItem]) {
        var entries = UserDefaults.standard.stringArray(forKey: storageKey) ?? []
        var names = UserDefaults.standard.stringArray(forKey: namesKey) ?? []
        for song in songs {
            let key = RadioBlocklist.dedupeKey(for: song)
            entries.removeAll { $0 == key }
            entries.append(key)
            names.append("\(song.artists.first?.name ?? "") - \(song.title)")
        }
        UserDefaults.standard.set(Array(entries.suffix(limit)), forKey: storageKey)
        UserDefaults.standard.set(Array(names.suffix(80)), forKey: namesKey)
    }

    private static let namesKey = "radio.recentNames.v1"

    /// "Artista - Titulo" de lo ultimo que la radio puso o encolo (para que Gemini no lo repita).
    static var recentNames: [String] {
        UserDefaults.standard.stringArray(forKey: namesKey) ?? []
    }

    /// Al azar, con lo que no ha salido hace poco primero.
    static func prioritized(_ songs: [SongItem]) -> [SongItem] {
        let parts = split(songs)
        return parts.fresh + parts.stale
    }

    /// Una lista de radio de YouTube (la de "Iniciar radio", la de tocar una cancion en Inicio, la de "Para ti"), sin tocar el orden de lo demas (lo mas parecido
    /// sigue primero): lo de un disco o artista que sueles saltar baja unos puestos; lo oido ENTERO en los ultimos 14 dias y lo que ya te cansa van al FINAL;
    /// lo saltado en esta escucha no se propone (salvo que la lista se quedara en nada). `keeping`: las primeras canciones (hasta la elegida) no se mueven.
    static func demoteStale(_ songs: [SongItem], keeping: Int) -> (songs: [SongItem], demoted: Int) {
        guard songs.count > keeping, keeping >= 0 else { return (songs, 0) }
        let memory = TasteMemory.shared
        var placed: [(song: SongItem, place: Double)] = []
        var stale: [SongItem] = []
        var skippedNow: [SongItem] = []
        var lowered = 0
        for (position, song) in songs.dropFirst(keeping).enumerated() {
            let verdict = memory.verdict(for: song)
            if verdict.level == .lowered { lowered += 1 }
            if verdict.level == .notNow {
                skippedNow.append(song)
            } else if verdict.level == .tired {
                stale.append(song)
            } else if memory.heardRecently(key: RadioBlocklist.dedupeKey(for: song), days: 14) {
                stale.append(song)
            } else {
                placed.append((song, Double(position) + (verdict.level == .lowered ? loweredPlaces : 0)))
            }
        }
        var rest = placed.sorted { $0.place < $1.place }.map { $0.song } + stale
        if rest.count < 10 { rest += skippedNow }
        return (Array(songs.prefix(keeping)) + rest, stale.count + skippedNow.count + lowered)
    }

    /// Cuantos puestos baja en una cola lo de un disco o artista que sueles saltar (y medio, para que no empate con otra).
    private static let loweredPlaces = 8.5

    /// La misma bajada para una lista que ya viene filtrada.
    static func pushDownLowered(_ songs: [SongItem]) -> [SongItem] {
        songs.enumerated()
            .map { (song: $0.element, place: Double($0.offset) + (TasteMemory.shared.verdict(for: $0.element).level == .lowered ? loweredPlaces : 0)) }
            .sorted { $0.place < $1.place }
            .map { $0.song }
    }

    /// Separadas en las "nuevas" y las "ya vistas", cada grupo en orden aleatorio ponderado por lo que te gusta (ver TasteMemory: lo que no se sabe pesa 1).
    /// Las "ya vistas" van al final y solo suenan si no quedan otras: primero las que la radio puso hace poco sin que las oyeras, detras las que
    /// oiste ENTERAS en los ultimos 14 dias o ya te cansan, y lo ultimo lo saltado en esta escucha. Lo de un disco o artista que sueles saltar pesa menos.
    static func split(_ songs: [SongItem]) -> (fresh: [SongItem], stale: [SongItem]) {
        let recent = recentKeys
        let memory = TasteMemory.shared
        var fresh: [SongItem] = []
        var queued: [SongItem] = []
        var heard: [SongItem] = []
        var skippedNow: [SongItem] = []
        for song in memory.weightedShuffle(songs) {
            let key = RadioBlocklist.dedupeKey(for: song)
            let verdict = memory.verdict(for: song)
            if verdict.level == .notNow {
                skippedNow.append(song)
            } else if verdict.level == .tired || memory.heardRecently(key: key, days: 14) {
                heard.append(song)
            } else if recent.contains(key) {
                queued.append(song)
            } else {
                fresh.append(song)
            }
        }
        return (fresh, queued + heard + skippedNow)
    }
}

@MainActor
enum RadioPlanner {
    private static let recipeSystem = """
    Eres el programador musical de una radio dentro de una app de musica (como el DJ de una plataforma de streaming). Una persona acaba de pedir, hablando o escribiendo, lo que quiere escuchar (el texto puede tener errores de transcripcion, sobre todo en nombres propios). Tu trabajo es INTERPRETAR la peticion y ELEGIR TU las canciones que de verdad encajan con ella.
    Interpreta lo que pide: el estilo, la energia, el tempo, el animo, la situacion (entrenar, conducir, estudiar, un partido...), la epoca y los generos. Lo pedido manda siempre. Elige canciones que funcionen para ESO, no solo que se parezcan a lo que la persona suele oir. Si la peticion es "musica parecida a" una cancion, la primera es esa cancion y el resto suenan PARECIDO en energia, ritmo, animo, produccion y epoca (no solo del mismo artista), de modo que encadenen bien con ella.
    Devuelve SOLO un objeto JSON con estas claves:
    - "resumen": 2 a 5 palabras en español que describen lo pedido.
    - "interpretacion": 1 o 2 frases: que musica pide en realidad (estilo, energia, tempo, animo, epoca).
    - "epoca": rango de años ("2000-2009") o "" si no habla de epoca.
    - "pide_novedades": true solo si pide novedades, lo ultimo o lo recien salido.
    - "canciones": hasta 25 canciones (menos si no estas seguro de mas) con formato "Artista - Titulo", en el orden en que sonarian en una radio: mezcla de muy conocidas y menos conocidas que encajen igual de bien, artistas distintos (nunca dos seguidas del mismo artista), sin repetir ninguna de YA SONARON. Solo canciones que estes SEGURO de que existen, con el titulo exacto. Si pide novedades, pon aqui solo las que sepas con seguridad que son recientes (pueden ser pocas).
    - "artistas": 10 artistas representativos de lo pedido. Si pide novedades: los que mas escucha que encajen y otros afines, que hayan sacado musica hace poco.
    - "confianza": numero de 0 a 1: cuanto estas seguro de haber entendido bien lo pedido.
    GUSTOS: son una pista para inclinar la eleccion hacia artistas y estilos afines DENTRO de lo pedido; si lo pedido es especifico o pide algo distinto a sus gustos, manda lo pedido. No des por hecho ningun idioma ni pais que la persona no haya dicho.
    CONTINUACION: si el mensaje trae LO QUE HA PASADO EN ESTA RADIO, es una tanda nueva de la MISMA radio: mantén la interpretacion y fijate en las reacciones. Una cancion SALTADA pronto es que no gusto: evita ese tipo de sonido y artistas muy parecidos. Una ESCUCHADA ENTERA o con ME GUSTA es que gusto: sigue por ahi (otros artistas del mismo sonido, no solo los mismos). No repitas ninguna de las que ya sonaron.
    """

    private static let confirmationRules = """
    REGLAS DE LA CONFIRMACION: los locutores confirman, con gracia, lo que se va a poner. Suena a gente real hablando en español informal (los dos de Puerto Rico) (alguna duda o muletilla leve, sin florituras ni frases de anuncio). Habla del estilo o de la epoca; NO cites artistas ni apodos de artistas ni datos de canciones. Cada turno, 4 a 16 palabras. No uses las muletillas prohibidas. No empieces como las confirmaciones ya dichas.
    Responde SOLO con un JSON, sin texto antes ni despues: una lista de objetos {"speaker": "Pitirre" o "Chuleta", "text": "..."}.
    """

    private static let confirmationFormats: [String: String] = [
        "reaccion": "reacciona con una exclamacion corta y natural al estilo o la epoca pedidos, con un chiste muy breve.",
        "pique": "pica con cariño al otro locutor o a la persona por lo que ha pedido.",
        "aviso": "avisa con exageracion de que va a sonar algo (a los vecinos, a la calle, al local), con humor.",
        "pregunta": "haz una pregunta corta de complicidad sobre lo pedido y contesta tu mismo o que conteste el otro.",
        "nostalgia": "recuerda con cariño la epoca o el estilo, SIN inventar datos concretos de canciones ni de personas.",
        "orden": "manda subir el volumen o ponerse comodo, con gracia, y confirma lo que se pone.",
        "seca": "confirmacion seca y breve, como en una radio de verdad, sin chiste: solo lo que se va a poner."
    ]

    private static var formatDeck: [String] = []

    /// Muletillas de las primeras pruebas: al principio de una frase o en cualquier sitio.
    private static let bannedAtStart = try? NSRegularExpression(
        pattern: "^\\W*(dale|suéltate|sueltate|ahora mismo|prepárate|preparate)\\b", options: [.caseInsensitive]
    )
    private static let bannedAnywhere = try? NSRegularExpression(
        pattern: "mi amor|\\bnena\\b|mi hermano|te voy a poner|puro fuego", options: [.caseInsensitive]
    )

    // MARK: - Gustos

    /// Lo que mas escucha (para la receta) y sus canciones conocidas sin musica de dormir (para mezclarlas con la cola).
    static func taste() async -> RadioTaste {
        let listening = (try? await DatabaseService.shared.fetchListeningStats()) ?? (stats: [], eventsRead: 0)
        let profile = ParaTiMix.localProfile(stats: listening.stats, eventsRead: listening.eventsRead, now: Date())
        var weights: [String: Double] = [:]
        var names: [String: String] = [:]
        for candidate in profile.familiar {
            guard let artist = candidate.song.artists.first?.name, !artist.isEmpty else { continue }
            let key = HiddenArtists.normalize(artist)
            weights[key, default: 0] += candidate.weight
            names[key] = artist
        }
        let top = weights.sorted { $0.value > $1.value }.prefix(8).compactMap { names[$0.key] }
        let text = top.isEmpty ? "" : "GUSTOS DE LA PERSONA: artistas que mas escucha: " + top.joined(separator: ", ") + "."
        return RadioTaste(text: text, familiar: profile.familiar.map { $0.song }, artists: top)
    }

    // MARK: - Sonar FM para ti

    /// La radio de "Sónar FM para ti": que suena y POR QUE (el origen real de cada cancion, que los locutores pueden contar).
    struct ForYou {
        var songs: [SongItem]
        /// Por clave de titulo y artista (`RadioBlocklist.key`): la frase con el motivo y si sale de tu historial (solo se usa con "La radio recuerda").
        var origins: [String: (text: String, history: Bool)]
        var recipe: RadioRecipe
        var requests: Int
        var liked: Int
        var forgotten: Int
        var fresh: Int
    }

    /// La primera cancion de un disco. Las tarjetas no traen su lista de reproduccion: se abre la pagina del disco, como al entrar en el.
    private static func firstSong(of album: AlbumItem) async -> SongItem? {
        guard let json = try? await YouTubeRead.browse(browseId: album.browseId) else { return nil }
        let info = AlbumDetailViewModel.parseAlbumDetail(from: json, browseId: album.browseId)
        guard var song = info.songs.first else { return nil }
        if song.artists.isEmpty { song.artists = info.artists.isEmpty ? album.artists : info.artists }
        return song
    }

    /// Novedades de artistas que escuchas: de 3 de los que mas (al azar, para que vayan rotando), la primera cancion de su ultimo lanzamiento del año, si no la
    /// has oido ya. Antes salian de la portada de Inicio sin mirar tus gustos y casi todas se saltaban. 8 s como mucho; sin conexion o si falla, nada.
    private static func newReleaseSongs(taste: RadioTaste) async -> (songs: [SongItem], requests: Int) {
        let names = Array(taste.artists.prefix(8).shuffled().prefix(3))
        guard !names.isEmpty else { return ([], 0) }
        await SonarMix.prepareSession()
        guard NetworkMonitor.shared.hasConnection else { return ([], 0) }
        // Las canciones que ya conoces traen el enlace a la pagina de su artista: asi no hace falta buscarlo.
        var pages: [String: String] = [:]
        for song in taste.familiar {
            guard let artist = song.artists.first, let id = artist.id, id.hasPrefix("UC") else { continue }
            pages[HiddenArtists.normalize(artist.name)] = id
        }
        let known = pages
        let found = await SonarMix.withTimeout(seconds: 8) { () async -> (songs: [SongItem], requests: Int)? in
            var seen = Set<String>()
            var keys = Set<String>()
            return await releaseSongs(of: names, pages: known, perArtist: 1, seen: &seen, keys: &keys) { song in
                usable(song) && TasteMemory.shared.verdict(for: song).level == .fine
                    && !TasteMemory.shared.heardRecently(key: RadioBlocklist.dedupeKey(for: song), days: 14)
            }
        }
        return found ?? (songs: [], requests: 0)
    }

    /// La cola de "Sónar FM para ti": tus conocidas (la mitad), favoritas con "me gusta" que llevas mas de 2 meses sin poner (un tercio) y novedades de artistas que
    /// escuchas (alguna). Cada cancion lleva su motivo REAL. `nil` si salen menos de 5 canciones.
    static func forYou(taste: RadioTaste) async -> ForYou? {
        var seen = Set<String>()
        func unseen(_ songs: [SongItem]) -> [SongItem] {
            songs.filter { usable($0) && seen.insert($0.videoId).inserted }
        }
        let known = Array(unseen(RadioMemory.prioritized(taste.familiar)).prefix(30))
        // De todos los "me gusta" que llevas sin poner, primero los de artistas que escuchas AHORA (con algo de azar); antes salian los que menos habias oido.
        let forgottenEntities = (try? await DatabaseService.shared.fetchForgottenFavorites(days: 60, limit: 6000)) ?? []
        let ranked = forgottenEntities
            .map { SongItem(entity: $0) }
            .map { (song: $0, score: TasteMemory.shared.familiarity(of: $0) + Double.random(in: 0 ..< 0.4)) }
            .sorted { $0.score > $1.score }
            .prefix(30)
            .map { $0.song }
        let forgotten = Array(unseen(RadioMemory.prioritized(ranked)).prefix(10))
        let released = await newReleaseSongs(taste: taste)
        let fresh = Array(unseen(released.songs).prefix(4))
        PlaybackReport.record("radio: para ti: de \(taste.familiar.count) conocidas, \(taste.familiar.filter { usable($0) }.count) pasan los filtros (elegidas \(known.count)); favoritas olvidadas candidatas \(forgottenEntities.count) (elegidas \(forgotten.count)); novedades de tus artistas \(released.songs.count) (elegidas \(fresh.count); peticiones \(released.requests))")

        var origins: [String: (text: String, history: Bool)] = [:]
        func note(_ songs: [SongItem], _ reason: String, history: Bool) {
            for song in songs { origins[RadioBlocklist.key(for: song)] = (text: "«\(RadioSpeech.title(of: song))»: " + reason, history: history) }
        }
        // Dicho como se diria en la radio (lo leian tal cual); "otras veces", "favorita" y "novedad" sirven ademas para el registro (`SonarLog.originTag`).
        note(known, "ya la has escuchado otras veces, por eso suena.", history: true)
        note(forgotten, "es una favorita tuya (le diste me gusta) y llevas mas de dos meses sin ponerla.", history: true)
        note(fresh, "es una novedad, de lo último que ha sacado.", history: false)

        // Tres de tus conocidas, dos olvidadas y una novedad por vuelta (sin repetir artista en tres seguidas).
        let songs = compose(search: known, radio: forgotten, familiar: fresh)
        guard songs.count >= 5 else { return nil }
        let knownIds = Set(known.map(\.videoId))
        let forgottenIds = Set(forgotten.map(\.videoId))
        let freshIds = Set(fresh.map(\.videoId))
        // La receta sirve para ampliar la cola luego (busquedas y artistas de lo que mas escuchas); sin `request` el filtro de Gemini no toca tus favoritas.
        let recipe = RadioRecipe(
            summary: NSLocalizedString("Made for You", comment: ""),
            searches: Array(taste.artists.prefix(3)),
            artists: taste.artists,
            songs: [],
            avoid: [],
            confidence: 1,
            usesTaste: true
        )
        return ForYou(
            songs: songs, origins: origins, recipe: recipe, requests: released.requests,
            liked: songs.filter { knownIds.contains($0.videoId) }.count,
            forgotten: songs.filter { forgottenIds.contains($0.videoId) }.count,
            fresh: songs.filter { freshIds.contains($0.videoId) }.count
        )
    }

    /// Tres ideas para empezar (sin gastar nada): una de tu artista mas escuchado, otra de otro y una del momento del dia. Sin historial, ideas generales.
    static func suggestions(artists: [String], hour: Int = Calendar.current.component(.hour, from: Date())) -> [String] {
        var result: [String] = []
        if let first = artists.first {
            result.append(String(format: NSLocalizedString("Music like %@", comment: ""), first))
        }
        if artists.count > 2 {
            result.append(String(format: NSLocalizedString("The best of %@", comment: ""), artists[2]))
        }
        switch hour {
        case 5..<12: result.append(NSLocalizedString("Something to start the day", comment: ""))
        case 12..<19: result.append(NSLocalizedString("Something for the afternoon", comment: ""))
        case 19..<24: result.append(NSLocalizedString("Something for the night", comment: ""))
        default: result.append(NSLocalizedString("Something calm for the early hours", comment: ""))
        }
        for generic in ["Chill music to relax", "Upbeat music to get moving", "Throwback hits from the 2000s"] where result.count < 3 {
            result.append(NSLocalizedString(generic, comment: ""))
        }
        return Array(result.prefix(3))
    }

    // MARK: - Receta

    /// La fecha de hoy en texto (Gemini no la sabe, y hace falta para las novedades).
    private static var todayText: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "es_ES")
        formatter.dateFormat = "d 'de' MMMM 'de' yyyy"
        return formatter.string(from: Date())
    }

    /// Lo oido entero en los ultimos 14 dias: la radio lo descarta (ver `resolve`), asi que Gemini tiene que saberlo para proponer otras.
    private static func heardLine() -> String {
        let names = TasteMemory.shared.recentlyHeard(days: 14)
        guard !names.isEmpty else { return "" }
        PlaybackReport.record("radio: a Gemini se le pasan \(names.count) canciones oidas hace poco")
        return "YA LAS HA OIDO HACE POCO (la radio las descarta, elige OTRAS): " + names.joined(separator: " / ") + "\n"
    }

    /// Gemini (el modelo bueno, que sabe mas de musica) interpreta la peticion y elige las canciones. `level`: esfuerzo de pensamiento ("medium" la primera vez, "low" para una radio desde una cancion).
    static func recipe(for spoken: String, taste: String, level: String = "medium") async throws -> RadioRecipe {
        var prompt = "FECHA DE HOY: \(todayText)\n"
        if !taste.isEmpty { prompt += taste + "\n" }
        let names = RadioMemory.recentNames
        if !names.isEmpty { prompt += "YA SONARON (no repetir): " + names.suffix(40).joined(separator: " / ") + "\n" }
        prompt += heardLine()
        prompt += "\nLO QUE PIDIO LA PERSONA: " + spoken
        let json = try await Gemini.text(system: recipeSystem, prompt: prompt, temperature: 0.7, timeout: level == "low" ? 20 : 35, model: RadioSettings.humorModel, thinking: level)
        guard let data = json.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw Gemini.Failure(code: 0, message: "la receta no era JSON (acaba en: \(json.suffix(160)))")
        }
        func strings(_ key: String) -> [String] {
            (object[key] as? [Any] ?? []).compactMap { $0 as? String }.filter { !$0.isEmpty }
        }
        var recipe = RadioRecipe(
            summary: object["resumen"] as? String ?? spoken,
            searches: [],
            artists: strings("artistas"),
            songs: strings("canciones"),
            avoid: [],
            confidence: (object["confianza"] as? NSNumber)?.doubleValue ?? 0.8,
            usesTaste: true,
            era: (object["epoca"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            request: spoken
        )
        recipe.picked = true
        recipe.interpretation = object["interpretacion"] as? String ?? ""
        recipe.wantsNew = object["pide_novedades"] as? Bool ?? false
        guard !recipe.songs.isEmpty || !recipe.artists.isEmpty else {
            throw Gemini.Failure(code: 0, message: "la receta no traia canciones")
        }
        return recipe
    }

    /// La siguiente tanda de una radio con receta nueva: la misma interpretacion, lo que ya ha sonado y como has reaccionado. `nil` si Gemini no responde.
    static func nextBatch(recipe: RadioRecipe, taste: String, queueNames: [String]) async -> (songs: [String], artists: [String])? {
        var prompt = "FECHA DE HOY: \(todayText)\n"
        if !taste.isEmpty { prompt += taste + "\n" }
        // La cola va al final y entera: antes iba delante y el recorte a 90 se la llevaba, y Gemini volvia a proponer lo que ya estaba puesto.
        var seenNames = Set<String>()
        let queued = queueNames.filter { seenNames.insert($0).inserted }
        let older = RadioMemory.recentNames.filter { seenNames.insert($0).inserted }
        let already = older.suffix(max(0, 90 - queued.count)) + queued.suffix(90)
        prompt += "YA SONARON O ESTAN EN LA COLA (no repetir): " + already.joined(separator: " / ") + "\n"
        prompt += heardLine()
        prompt += "\nLO QUE PIDIO LA PERSONA: \(recipe.request)\nLO QUE ENTENDISTE: \(recipe.interpretation)"
        let reactions = RadioReactions.summary()
        if !reactions.isEmpty { prompt += "\n\nLO QUE HA PASADO EN ESTA RADIO:\n" + reactions }
        guard let json = try? await Gemini.text(system: recipeSystem, prompt: prompt, temperature: 0.7, timeout: 25, model: RadioSettings.humorModel, thinking: "low"),
              let data = json.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            PlaybackReport.record("radio: la siguiente tanda de Gemini no llego")
            return nil
        }
        func strings(_ key: String) -> [String] {
            (object[key] as? [Any] ?? []).compactMap { $0 as? String }.filter { !$0.isEmpty }
        }
        let songs = strings("canciones")
        let artists = strings("artistas")
        PlaybackReport.record("radio: siguiente tanda de Gemini: \(songs.count) canciones y \(artists.count) artistas (reacciones contadas: \(reactions.isEmpty ? 0 : reactions.components(separatedBy: "\n").count))")
        return (songs, artists)
    }

    // MARK: - Confirmacion

    private static func drawFormat() -> String {
        if formatDeck.isEmpty { formatDeck = Array(confirmationFormats.keys).shuffled() }
        return formatDeck.removeLast()
    }

    private static func matches(_ regex: NSRegularExpression?, _ text: String) -> Bool {
        guard let regex else { return false }
        return regex.firstMatch(in: text, options: [], range: NSRange(text.startIndex..., in: text)) != nil
    }

    private static func firstWord(_ text: String) -> String {
        text.lowercased().components(separatedBy: CharacterSet.letters.inverted).first { !$0.isEmpty } ?? ""
    }

    /// El audio con el que los locutores confirman lo que van a poner (1 o 2 locutores, formato distinto cada vez). `nil` si no se puede.
    static func confirmationClip(spoken: String, recipe: RadioRecipe, note: String? = nil) async -> RadioClip? {
        let format = drawFormat()
        let twoVoices = Bool.random()
        let first = Bool.random() ? "Pitirre" : "Chuleta"
        let second = first == "Pitirre" ? "Chuleta" : "Pitirre"
        let who = twoVoices ? "LOS DOS locutores, dos turnos: primero \(first) y despues \(second)." : "UN solo locutor: \(first)."
        let history = RadioHistory.all()
        let usedOpenings = Set(history.suffix(6).compactMap { $0.first.map { firstWord($0.text) } })
        var notice = ""
        // Si el ultimo intento solo falla por la apertura o una muletilla (no por el numero de turnos ni por la forma), se usa antes que quedarse sin confirmacion.
        var acceptable: [RadioTurn]?
        // Si Google bloquea el texto, se reintenta una vez con la ficha suave y SIN lo que dijo la persona (que puede llevar el titulo de una cancion).
        var mild = false
        var lastProblems: [String] = []
        for _ in 0..<3 {
            var prompt: String
            if mild {
                let safe = spoken.contains("«") ? "musica parecida a la cancion que ha elegido" : recipe.summary
                prompt = "LO QUE SE VA A PONER: \(safe)\n"
            } else {
                prompt = "LO QUE DIJO LA PERSONA: \(spoken)\nLO QUE SE VA A PONER: \(recipe.summary)\n"
            }
            if recipe.confidence < 0.6 {
                prompt += "La peticion no estaba clara: confirma que vas con lo que mas le suele gustar a la persona, sin preguntar nada.\n"
            }
            if let note { prompt += note + "\n" }
            prompt += "CONFIRMACION: \(who)\nFORMATO: \(confirmationFormats[format] ?? "")"
            if Int.random(in: 0..<3) == 0, let day = RadioSpeech.specialDay(Date()) { prompt += "\n\(day) (pueden comentarlo si viene a cuento)." }
            prompt += RadioNotebook.promptBlock() + notice
            let json: String
            do {
                json = try await Gemini.text(
                    system: (mild ? RadioContent.fichaWith(humor: .mild) : RadioContent.ficha) + "\n\n" + confirmationRules,
                    prompt: prompt, temperature: 1.0, timeout: 8
                )
            } catch {
                let blocked = (error as? Gemini.Failure)?.isBlocked ?? false
                PlaybackReport.record("radio: confirmacion: el texto fallo (\(error.localizedDescription))\(blocked && !mild ? "; se reintenta en suave y sin lo pedido" : "")")
                if blocked, !mild {
                    mild = true
                    continue
                }
                return nil
            }
            let turns = RadioContent.parseTurns(json)
            var problems: [String] = []
            if turns.count != (twoVoices ? 2 : 1) { problems.append("numero de turnos") }
            for (index, turn) in turns.enumerated() {
                if matches(bannedAtStart, turn.text) || matches(bannedAnywhere, turn.text) { problems.append("muletilla prohibida") }
                if turn.text.split(separator: " ").count > 20 { problems.append("turno largo") }
                if index == 0, usedOpenings.contains(firstWord(turn.text)) { problems.append("empieza como una anterior") }
            }
            if twoVoices, turns.count == 2, turns[0].speaker == turns[1].speaker { problems.append("mismo locutor") }
            if problems.isEmpty {
                RadioHistory.add(turns)
                return await RadioVoice.clip(turns)
            }
            lastProblems = problems
            let soft: Set<String> = ["muletilla prohibida", "empieza como una anterior"]
            if turns.count == (twoVoices ? 2 : 1), Set(problems).isSubset(of: soft) { acceptable = turns }
            notice = "\n\nEL INTENTO ANTERIOR FALLO POR: " + problems.joined(separator: "; ") + ". Corrigelo."
        }
        if let acceptable {
            RadioHistory.add(acceptable)
            return await RadioVoice.clip(acceptable)
        }
        PlaybackReport.record("radio: confirmacion: ningun intento valio (\(lastProblems.joined(separator: ", ")))")
        return nil
    }

    // MARK: - Cola

    private static func artistKey(_ song: SongItem) -> String {
        song.artists.first?.name.lowercased() ?? ""
    }

    private static func usable(_ song: SongItem, allowSleep: Bool = false) -> Bool {
        !ParaTiMix.isBlocked(song, allowSleep: allowSleep)
            && !RadioBlocklist.contains(song)
            && TasteMemory.shared.verdict(for: song).level != .notNow
            && song.musicVideoType != "MUSIC_VIDEO_TYPE_UGC"
            && song.musicVideoType != "MUSIC_VIDEO_TYPE_PODCAST_EPISODE"
    }

    /// Canciones de una busqueda (las de la seccion "Canciones" primero).
    private static func searchSongs(_ query: String, limit: Int) async -> [SongItem] {
        guard let raw = try? await SearchService.shared.search(query: query) else { return [] }
        let sections = SearchParser.parseSearchResults(from: raw)
        let preferred = sections.first { $0.title.lowercased().contains("song") || $0.title.lowercased().contains("canci") }
        var songs: [SongItem] = []
        for section in ([preferred].compactMap { $0 } + sections) {
            for item in section.items {
                if case .song(let song) = item, !songs.contains(where: { $0.videoId == song.videoId }) { songs.append(song) }
            }
            if songs.count >= limit { break }
        }
        return Array(songs.prefix(limit))
    }

    /// El filtro "Canciones" de la busqueda, el mismo de la pestaña de Buscar.
    private static let songsFilter = "EgWKAQIIAWoMEA4QChADEAQQCRAF"

    private struct CatalogResult {
        var songs: [SongItem] = []
        /// El id de la cancion de la tarjeta de mejor resultado.
        var cardId: String?
        /// Como venia la respuesta: para el informe cuando la pedida no esta.
        var shape = ""
        var failed = false
    }

    /// Busca una cancion concreta: en "Canciones" (con `params`) o en todo (sin el), con la tarjeta de mejor resultado incluida. Directo, sin pasar por `SearchService`:
    /// `SearchService` cancela la busqueda anterior, y si abrias Buscar mientras se preparaba la radio se perdian canciones.
    private static func searchCatalog(_ query: String, params: String?) async -> CatalogResult {
        let raw: [String: Any]
        do {
            raw = try await MusicSearch.shared.raw(query: query, params: params)
        } catch {
            return CatalogResult(shape: "error: \(error.localizedDescription)", failed: true)
        }
        func songs(_ items: [YTItem]) -> [SongItem] {
            items.compactMap { item -> SongItem? in
                if case .song(let song) = item { return song }
                return nil
            }
        }
        var result = CatalogResult(shape: SearchParser.describe(raw))
        if case .song(let top)? = SearchParser.topResult(from: raw) { result.cardId = top.videoId }
        let all: [SongItem]
        if params != nil {
            let parsed = SearchParser.parseFilterPage(from: raw)
            let rows = songs(parsed.items)
            // Si la de la tarjeta tambien viene en las filas, gana la fila (trae mas datos).
            all = songs(parsed.card).map { card in rows.first { $0.videoId == card.videoId } ?? card } + rows
        } else {
            let everything = songs(SearchParser.parsePage(from: raw).flatMap { $0.items })
            // Los videos, detras de las canciones.
            all = everything.filter { !$0.isMusicVideo } + everything.filter { $0.isMusicVideo }
        }
        var seen = Set<String>()
        result.songs = Array(all.filter { seen.insert($0.videoId).inserted }.prefix(20))
        return result
    }

    /// La cola de la radio (hasta 30 canciones) y cuantas peticiones a YouTube hizo. `exclude`: lo que ya sono o esta en la cola.
    /// `anchors`: busca primero las canciones concretas de la receta (solo al empezar; en las ampliaciones de la cola ya estan). Antes solo con epoca: sin ella la cola
    /// salia de busquedas por palabras y de radios sembradas con sus primeros resultados (a menudo relleno).
    /// `excludeKeys`: lo mismo por titulo y artista (la misma cancion con otro id, como la version de audio y la del video, no entra).
    static func buildQueue(recipe: RadioRecipe, familiar: [SongItem], exclude: Set<String>, excludeKeys: Set<String> = [], anchors useAnchors: Bool = true, seed startSeed: SongItem? = nil, onEvent: ((RadioSearchEvent) -> Void)? = nil) async -> RadioQueue {
        // Receta nueva: Gemini ya ha elegido las canciones (o los artistas, si pide novedades); YouTube solo las busca. Las 12 primeras ya, el resto despues.
        if recipe.picked {
            TasteMemory.shared.noteFamiliar(familiar)
            return await gather(recipe: recipe, entries: recipe.songs, artists: recipe.artists, exclude: exclude, excludeKeys: excludeKeys, firstCount: 12, startSeed: startSeed, onEvent: onEvent)
        }
        // La musica de dormir solo entra si lo pedido va de dormir/relajar o si la radio parte de una cancion de dormir.
        let sleepWanted = SleepFilter.keywordLevel(title: recipe.request + " " + recipe.summary, artist: "") != .none
            || (startSeed.map { SleepFilter.shared.isSleep(videoId: $0.videoId) } ?? false)
        func allowed(_ song: SongItem) -> Bool {
            usable(song, allowSleep: sleepWanted) && !excludeKeys.contains(RadioBlocklist.dedupeKey(for: song))
        }
        // Los artistas de lo que ya escuchas dan un pequeño empuje a sus canciones al ordenar (ver TasteMemory).
        TasteMemory.shared.noteFamiliar(familiar)
        var requests = 0
        var anchorSongs: [SongItem] = []
        var found: [SongItem] = []
        let hasEra = !recipe.era.isEmpty
        // Las canciones concretas que el modelo conoce de lo pedido (de ESA epoca, si la hay) van primero (hasta 5, una tras otra); son lo que mejor ancla la cola.
        let ranAnchors = useAnchors && !recipe.songs.isEmpty
        if ranAnchors {
            for entry in recipe.songs.prefix(5) {
                requests += 1
                anchorSongs += await searchSongs(entry, limit: 1)
            }
            PlaybackReport.record("radio: canciones de la receta\(hasEra ? " para la epoca \(recipe.era)" : ""): \(anchorSongs.count) encontradas de \(min(5, recipe.songs.count))")
        }
        // Busquedas: como mucho 3 (2 si ya se buscaron las canciones de la receta, que gastan mas), UNA TRAS OTRA (SearchService cancela la anterior si se lanzan a la vez, y asi no se rafaguea a YouTube).
        for query in recipe.searches.prefix(ranAnchors ? 2 : 3) {
            requests += 1
            found += await searchSongs(query, limit: 8)
        }
        // Canciones concretas de la receta: solo si salen pocas (el modelo puede equivocarse de titulo; solo suena lo que se encuentra).
        if !hasEra, !ranAnchors, found.count < 12 {
            for entry in recipe.songs.prefix(3) {
                requests += 1
                found += await searchSongs(entry, limit: 1)
            }
        }
        var seen = exclude
        let anchorPool = anchorSongs.filter { allowed($0) && seen.insert($0.videoId).inserted }
        var searchPool = found.filter { allowed($0) && seen.insert($0.videoId).inserted }

        // Radios: dos semillas de artistas distintos (primero de las canciones de la receta, que son las mas seguras).
        var seeds: [(id: String, title: String)] = []
        var seedArtists = Set<String>()
        // Si la radio empieza desde una cancion concreta, su propia radio de YouTube es la primera semilla (lo que mas se parece a ella).
        if let startSeed {
            seeds.append((id: startSeed.videoId, title: startSeed.title))
            seedArtists.insert(artistKey(startSeed))
        }
        for song in anchorPool + searchPool where seeds.count < 2 {
            if seedArtists.insert(artistKey(song)).inserted { seeds.append((id: song.videoId, title: song.title)) }
        }
        var radioPool: [SongItem] = []
        if !seeds.isEmpty {
            requests += seeds.count
            let radios = await ParaTiMix.loadRadios(seeds)
            radioPool = radios.songs.filter { allowed($0) && seen.insert($0.videoId).inserted }
        }

        // Filtro final: Gemini descarta lo que claramente no encaja con lo pedido (otra epoca, otro genero).
        let approvedIds = Set(await approved(searchPool + radioPool, recipe: recipe).map { $0.videoId })
        searchPool = searchPool.filter { approvedIds.contains($0.videoId) }
        radioPool = radioPool.filter { approvedIds.contains($0.videoId) }

        // Conocidas tuyas cuyo artista encaja con la receta.
        let wanted = Set(recipe.artists.map { HiddenArtists.normalize($0) })
        let familiarPool = familiar.filter { song in
            allowed(song) && song.artists.contains { wanted.contains(HiddenArtists.normalize($0.name)) } && seen.insert(song.videoId).inserted
        }
        let songs = compose(search: searchPool, radio: radioPool, familiar: familiarPool, first: anchorPool)
        var sources: [String: String] = [:]
        for song in searchPool { sources[song.videoId] = "busqueda" }
        for song in radioPool { sources[song.videoId] = "radioYT" }
        for song in familiarPool { sources[song.videoId] = "conocida" }
        for song in anchorPool { sources[song.videoId] = "receta" }
        return RadioQueue(songs: songs, requests: requests, sources: sources)
    }

    /// Las canciones que encajan con lo pedido: una sola peticion de texto a Gemini con la lista numerada; descarta las que CLARAMENTE no encajan. Si falla, o si
    /// descartaria casi todo, se queda con la lista entera.
    private static func approved(_ songs: [SongItem], recipe: RadioRecipe) async -> [SongItem] {
        guard songs.count >= 8, !recipe.request.isEmpty else { return songs }
        let judged = Array(songs.prefix(70))
        let lines = judged.enumerated().map { "\($0.offset + 1). \($0.element.artistNamesDisplay) - \($0.element.title)" }.joined(separator: "\n")
        var prompt = "PETICION: \(recipe.request) (resumen: \(recipe.summary))"
        if !recipe.era.isEmpty { prompt += "\nEPOCA PEDIDA: \(recipe.era) (canciones publicadas dentro de esos años)" }
        prompt += "\n\nCANCIONES:\n" + lines
        let system = "Eres un experto en musica. Te doy la peticion de una persona y una lista numerada de canciones. Devuelve SOLO un JSON {\"fuera\": [numeros]} con los numeros de las canciones que CLARAMENTE no encajan con lo pedido (sobre todo si son de otra epoca o de otro genero). Si la peticion pide CALIDAD (\"del bueno\", \"lo mejor\", \"clasicos\", \"top\"), tambien van fuera las genericas: beats, instrumentales, mezclas o temas de artistas sin reconocimiento. NO descartes una cancion por su idioma ni por su animo (motivador, triste, tranquilo...): el animo es para que lo quiere, no el estilo. Si dudas, NO la incluyas. No expliques nada."
        guard let json = try? await Gemini.text(system: system, prompt: prompt, temperature: 0.1, timeout: 8),
              let data = json.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let out = object["fuera"] as? [Any] else {
            PlaybackReport.record("radio: filtro de la cola: sin respuesta, se deja entera")
            return songs
        }
        let rejected = Set(out.compactMap { ($0 as? NSNumber)?.intValue })
        var kept: [SongItem] = []
        var dropped: [String] = []
        for (index, song) in judged.enumerated() {
            if rejected.contains(index + 1) {
                dropped.append("\(song.artistNamesDisplay) - \(song.title)")
            } else {
                kept.append(song)
            }
        }
        kept += songs.dropFirst(70)
        guard kept.count >= 10 else {
            PlaybackReport.record("radio: filtro de la cola: descartaria casi todo (\(dropped.count) de \(songs.count)), se deja entera")
            return songs
        }
        PlaybackReport.record("radio: filtro de la cola: \(dropped.count) descartadas de \(songs.count): " + dropped.prefix(12).joined(separator: " / "))
        return kept
    }

    // MARK: - Cola con receta nueva (Gemini elige, YouTube busca)

    private static func splitEntry(_ entry: String) -> (artist: String, title: String) {
        for separator in [" - ", " – ", " — "] {
            if let range = entry.range(of: separator) {
                return (String(entry[..<range.lowerBound]), String(entry[range.upperBound...]))
            }
        }
        return ("", entry)
    }

    /// El primer artista de "Duki, Bizarrap" o "Tainy & Bad Bunny".
    private static func firstArtist(_ names: String) -> String {
        let normalized = names.replacingOccurrences(of: " & ", with: ",")
        return normalized.components(separatedBy: ",").first?.trimmingCharacters(in: .whitespaces) ?? names
    }

    /// Un nombre o titulo reducido a letras y numeros seguidos, sin acentos ni mayusculas ("J. Balvin" y "J Balvin" son el mismo).
    private static func compact(_ text: String) -> String {
        let folded = HiddenArtists.normalize(text)
        let kept = String(folded.filter { $0.isLetter || $0.isNumber })
        return kept.isEmpty ? folded : kept
    }

    /// Artistas que han cambiado de nombre (compactados): YouTube Music acredita unas canciones con el viejo y otras con el nuevo.
    private static let artistAliases = ["jhayco": "jhaycortez", "cruzzi": "cruzcafune"]

    /// El nombre entero y cada artista suelto de "Duki, Bizarrap", "Tainy & Bad Bunny" o "Quevedo feat. Myke Towers", compactados y sin el "The" del principio.
    private static func artistForms(_ names: String) -> Set<String> {
        var pieces = names
        for separator in [" & ", " x ", " y ", " and ", " con ", " + ", " feat. ", " feat ", " ft. ", " ft "] {
            pieces = pieces.replacingOccurrences(of: separator, with: ",", options: .caseInsensitive)
        }
        let all = [names] + pieces.components(separatedBy: ",")
        return Set(all.map { name -> String in
            let normalized = HiddenArtists.normalize(name)
            let key = compact(normalized.hasPrefix("the ") ? String(normalized.dropFirst(4)) : normalized)
            return artistAliases[key] ?? key
        }.filter { !$0.isEmpty })
    }

    /// ¿El resultado es de ese artista? Con el nombre ENTERO: antes bastaba un trozo y "Mora" daba por bueno a "Mora C".
    private static func matches(artist asked: String, song: SongItem) -> Bool {
        let wanted = artistForms(asked)
        if wanted.isEmpty { return true }
        return song.artists.contains { !wanted.isDisjoint(with: artistForms($0.name)) }
    }

    /// El titulo sin lo que va entre parentesis o corchetes ni el "feat." del final.
    private static func bareTitle(_ title: String) -> String {
        var base = title
        while let open = base.firstIndex(where: { "([（【".contains($0) }),
              let close = base[open...].firstIndex(where: { ")]）】".contains($0) }) {
            base.removeSubrange(open...close)
        }
        if let range = base.range(of: "\\s(feat\\.?|ft\\.)\\s.*$", options: [.regularExpression, .caseInsensitive]) {
            base.removeSubrange(range)
        }
        return base
    }

    /// `compact` para titulos: "Vol. 52", "#52" y "52/66" son el mismo numero; "q" es "que" y un "<3" (que dejaria un 3 suelto) no cuenta.
    private static func titleKey(_ title: String) -> String {
        let text = title
            .replacingOccurrences(of: "</?3", with: "", options: .regularExpression)
            .replacingOccurrences(of: "(?<!\\S)q(?!\\S)", with: "que", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "\\bvol(ume|\\.)?\\s*(?=\\d)|(?<=\\d)/\\d+", with: "", options: [.regularExpression, .caseInsensitive])
        return compact(text.trimmingCharacters(in: .whitespaces).isEmpty ? title : text)
    }

    /// El titulo con su version (remix, directo...) pero sin los invitados, para preferir la que se pidio.
    private static func versionKey(_ title: String) -> String {
        titleKey(title.replacingOccurrences(of: "\\s*[(\\[](feat\\.?|ft\\.|with|con)\\s[^)\\]]*[)\\]]", with: "", options: [.regularExpression, .caseInsensitive]))
    }

    /// ¿El titulo del resultado es el pedido? Vale entero o sin parentesis; en el resultado, tambien cualquiera de los trozos de "Artista - Titulo"; en lo
    /// pedido, tambien lo de antes del guion ("Titulo - Remix").
    private static func matches(title asked: String, song: SongItem) -> Bool {
        let askedBare = bareTitle(asked)
        let askedForms = [asked, askedBare, splitEntry(askedBare).artist].map { titleKey($0) }.filter { !$0.isEmpty }
        let found = bareTitle(song.title)
        let segments = found.replacingOccurrences(of: "\\s[-–—|:]\\s|:\\s", with: "\n", options: .regularExpression).components(separatedBy: "\n")
        let foundForms = Set(([song.title, found] + segments).map { titleKey($0) }.filter { !$0.isEmpty })
        return askedForms.contains { foundForms.contains($0) }
    }

    /// El resultado de una busqueda es la cancion pedida: mismo artista y mismo titulo. Sin artista en la entrada ("Titulo" a secas) basta con que
    /// el titulo encontrado este dentro de lo pedido.
    private static func isAsked(_ song: SongItem, entry: String, parts: (artist: String, title: String)) -> Bool {
        if parts.artist.isEmpty {
            let title = compact(bareTitle(song.title))
            return title.count >= 3 && compact(entry).contains(title)
        }
        return matches(artist: parts.artist, song: song) && matches(title: parts.title, song: song)
    }

    private static func isStale(_ song: SongItem, recent: Set<String>) -> Bool {
        let key = RadioBlocklist.dedupeKey(for: song)
        let level = TasteMemory.shared.verdict(for: song).level
        return TasteMemory.shared.heardRecently(key: key, days: 14)
            || level == .tired
            || level == .notNow
            || recent.contains(key)
    }

    private static func findArtist(_ name: String) async -> ArtistItem? {
        guard let raw = try? await SearchService.shared.search(query: name) else { return nil }
        var found: ArtistItem?
        if case .artist(let artist)? = SearchParser.topResult(from: raw) {
            found = artist
        } else {
            search: for section in SearchParser.parseSearchResults(from: raw) {
                for item in section.items {
                    if case .artist(let artist) = item {
                        found = artist
                        break search
                    }
                }
            }
        }
        // Que sea el artista pedido y no otro que se le parece.
        guard let found else { return nil }
        return artistForms(name).isDisjoint(with: artistForms(found.name)) ? nil : found
    }

    /// De los resultados, el que es la cancion pedida y puede entrar (primero el de la misma version). `rejected`: esta, pero no puede entrar.
    private static func pick(_ found: [SongItem], entry: String, parts: (artist: String, title: String), seen: inout Set<String>, keys: Set<String>, allowed: (SongItem) -> Bool) -> (song: SongItem?, rejected: Bool) {
        // Primero la del titulo tal cual: un directo o un remix no le quita el sitio a la original (ni al reves).
        let wanted = versionKey(parts.title)
        let ordered = found.filter { versionKey($0.title) == wanted } + found.filter { versionKey($0.title) != wanted }
        var rejected = false
        for candidate in ordered {
            guard isAsked(candidate, entry: entry, parts: parts) else { continue }
            // Es la pedida pero no puede entrar (bloqueada, repetida...): en el registro no es un fallo de busqueda.
            rejected = true
            guard allowed(candidate), !keys.contains(RadioBlocklist.dedupeKey(for: candidate)) else { continue }
            if seen.insert(candidate.videoId).inserted { return (candidate, false) }
        }
        return (nil, rejected)
    }

    /// Busca en YouTube Music cada "Artista - Titulo" (una tras otra y con una pausa corta) y se queda con un resultado que sea esa cancion (artista y titulo):
    /// primero en "Canciones" y, si no aparece, un segundo intento con la busqueda en todo. Lo que pidio Gemini y lo que se encontro queda en el registro.
    /// Se para al llegar a `limit` canciones; lo que no se llego a buscar vuelve en `rest`.
    private static func resolve(_ entries: [String], seen: inout Set<String>, keys: inout Set<String>, limit: Int, allowed: (SongItem) -> Bool, onEvent: (RadioSearchEvent) -> Void) async -> (songs: [SongItem], requests: Int, rest: [String], notFound: Int, heard: Int) {
        var songs: [SongItem] = []
        var requests = 0
        var notFound = 0
        var heard = 0
        var index = 0
        while index < entries.count, songs.count < limit {
            if Task.isCancelled { break }
            let entry = entries[index]
            index += 1
            onEvent(.searching)
            let parts = splitEntry(entry)
            // Lo que ya oiste entero hace poco ni se busca.
            if TasteMemory.shared.heardRecently(key: RadioBlocklist.dedupeKey(title: parts.title, artist: firstArtist(parts.artist)), days: 14) {
                heard += 1
                continue
            }
            requests += 1
            let query = parts.artist.isEmpty ? entry : parts.artist + " " + parts.title
            var search = await searchCatalog(query, params: songsFilter)
            var result = pick(search.songs, entry: entry, parts: parts, seen: &seen, keys: keys, allowed: allowed)
            var how = result.song?.videoId == search.cardId ? "tarjeta" : "canciones"
            var shapes = "en Canciones: \(search.shape)"
            var shown = search.songs
            if result.song == nil, !result.rejected, !search.failed, !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 150_000_000)
                requests += 1
                search = await searchCatalog(query, params: nil)
                result = pick(search.songs, entry: entry, parts: parts, seen: &seen, keys: keys, allowed: allowed)
                how = result.song?.videoId == search.cardId ? "en todo, tarjeta" : "en todo"
                shapes += " | en todo: \(search.shape)"
                if shown.isEmpty { shown = search.songs }
            }
            if let picked = result.song {
                keys.insert(RadioBlocklist.dedupeKey(for: picked))
                songs.append(picked)
                onEvent(.found(picked))
                PlaybackReport.record("radio: pedida «\(entry)» -> \(picked.videoId) «\(picked.artistNamesDisplay) - \(picked.title)» (\(how))")
            } else {
                notFound += 1
                let list = shown.prefix(3).map { "«\($0.artistNamesDisplay) - \($0.title)»" }.joined(separator: ", ")
                let why = result.rejected
                    ? "esta, pero no puede entrar (bloqueada, repetida o ya en la cola)"
                    : "no aparece (salen: \(list.isEmpty ? "nada" : list)) [\(shapes)]"
                PlaybackReport.record("radio: pedida «\(entry)»: \(why)")
            }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        return (songs, requests, Array(entries[index...]), notFound, heard)
    }

    /// Los lanzamientos de este año (o del anterior hasta marzo) de cada artista segun su pagina en YouTube Music: la primera cancion de sus 2 ultimos sencillos o albumes,
    /// intercalando artistas. Por artista: una peticion para encontrarlo (ninguna si ya se sabe su pagina, `pages`), otra para su pagina y otra por lanzamiento.
    private static func releaseSongs(of artists: [String], pages: [String: String] = [:], perArtist limit: Int = 2, seen: inout Set<String>, keys: inout Set<String>, allowed: (SongItem) -> Bool) async -> (songs: [SongItem], requests: Int) {
        let calendar = Calendar.current
        let year = calendar.component(.year, from: Date())
        let minimumYear = calendar.component(.month, from: Date()) <= 3 ? year - 1 : year
        var perArtist: [[SongItem]] = []
        var requests = 0
        for name in artists {
            if Task.isCancelled { break }
            var page = pages[HiddenArtists.normalize(name)]
            if page == nil {
                requests += 1
                page = await findArtist(name)?.browseId
            }
            guard let browseId = page else {
                PlaybackReport.record("radio: novedades: \(name): no se encontro el artista")
                continue
            }
            requests += 1
            guard let json = try? await YouTubeRead.browse(browseId: browseId) else { continue }
            let info = ArtistDetailViewModel.parseArtistDetail(from: json, browseId: browseId)
            let all = info.singles + info.albums
            // Los de este año, del mas nuevo al mas viejo (a igual año, en el orden de la pagina).
            let thisYear = all.enumerated().filter { ($0.element.year ?? 0) >= minimumYear }
            let ordered = thisYear.sorted { lhs, rhs in
                let left = lhs.element.year ?? 0
                let right = rhs.element.year ?? 0
                return left != right ? left > right : lhs.offset < rhs.offset
            }
            let recent = ordered.map { $0.element }
            let years = all.prefix(6).map { String($0.year ?? 0) }.joined(separator: ",")
            PlaybackReport.record("radio: novedades: \(name): \(recent.count) lanzamientos desde \(minimumYear) de \(all.count) (años vistos \(years))")
            var songs: [SongItem] = []
            for album in recent.prefix(limit) {
                // Las tarjetas de la pagina del artista tampoco traen la lista del disco: se abre su pagina.
                requests += 1
                if var song = await firstSong(of: album) {
                    if song.artists.isEmpty { song.artists = [YTArtist(name: name, id: browseId)] }
                    if song.year == nil { song.year = album.year }
                    songs.append(song)
                }
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
            perArtist.append(songs)
        }
        var result: [SongItem] = []
        var round = 0
        while perArtist.contains(where: { round < $0.count }) {
            for list in perArtist where round < list.count {
                let song = list[round]
                guard allowed(song), !keys.contains(RadioBlocklist.dedupeKey(for: song)), seen.insert(song.videoId).inserted else { continue }
                keys.insert(RadioBlocklist.dedupeKey(for: song))
                result.append(song)
            }
            round += 1
        }
        return (result, requests)
    }

    /// Arma una tanda: lanzamientos recientes (si pide novedades) y canciones que Gemini eligio, ya buscadas en YouTube Music. Lo que ya oiste hace poco, lo que has saltado
    /// y lo que la radio puso hace poco se quedan fuera (solo vuelve si no hay otras). `firstCount`: busca solo esas primeras y deja el resto en `pending...`.
    private static func gather(recipe: RadioRecipe, entries: [String], artists: [String], exclude: Set<String>, excludeKeys: Set<String>, firstCount: Int?, startSeed: SongItem?, onEvent: ((RadioSearchEvent) -> Void)?) async -> RadioQueue {
        let sleepWanted = SleepFilter.keywordLevel(title: recipe.request + " " + recipe.summary, artist: "") != .none
            || (startSeed.map { SleepFilter.shared.isSleep(videoId: $0.videoId) } ?? false)
        func allowed(_ song: SongItem) -> Bool { usable(song, allowSleep: sleepWanted) }
        var seen = exclude
        var keys = excludeKeys
        var collected: [SongItem] = []
        var requests = 0
        var pendingArtists: [String] = []
        var pendingSongs: [String] = []
        var sources: [String: String] = [:]
        // Se miran al empezar: la musica arranca antes de acabar la busqueda y lo que la radio ya esta poniendo no debe contar como "puesto hace poco".
        let recent = RadioMemory.recentKeys
        // A quien escucha la busqueda solo le llegan las que de verdad entran; las ya oidas se deciden al final.
        func announce(_ event: RadioSearchEvent) {
            if case .found(let song) = event, isStale(song, recent: recent) || TasteMemory.shared.verdict(for: song).level == .lowered { return }
            onEvent?(event)
        }
        if recipe.wantsNew, !artists.isEmpty {
            let released = await releaseSongs(of: Array(artists.prefix(5)), seen: &seen, keys: &keys, allowed: allowed)
            for song in released.songs {
                sources[song.videoId] = "novedad"
                announce(.found(song))
            }
            collected += released.songs
            requests += released.requests
            pendingArtists = Array(artists.dropFirst(5))
        }
        // Con novedades de verdad suficientes no se mezclan las de memoria del modelo (pueden ser viejas).
        if !(recipe.wantsNew && collected.count >= 8) {
            let resolved = await resolve(entries, seen: &seen, keys: &keys, limit: firstCount ?? Int.max, allowed: allowed, onEvent: { announce($0) })
            for song in resolved.songs { sources[song.videoId] = "gemini" }
            collected += resolved.songs
            requests += resolved.requests
            pendingSongs = resolved.rest
            PlaybackReport.record("radio: tanda de Gemini: \(entries.count) propuestas, \(resolved.songs.count) encontradas en YouTube Music, \(resolved.notFound) sin encontrar, \(resolved.heard) ya oidas enteras hace poco")
        }
        // Reserva, solo al arrancar (`firstCount`): si salieron pocas, las radios de YouTube de las primeras canciones encontradas (o de la cancion
        // de partida). El resto de la tanda y las tandas nuevas son listas cortas: rellenarlas metia 15 canciones de otro estilo.
        if firstCount != nil, collected.count < 8 {
            var seeds: [(id: String, title: String)] = []
            var seedArtists = Set<String>()
            if let startSeed {
                seeds.append((id: startSeed.videoId, title: startSeed.title))
                seedArtists.insert(artistKey(startSeed))
            }
            for song in collected where seeds.count < 2 {
                if seedArtists.insert(artistKey(song)).inserted { seeds.append((id: song.videoId, title: song.title)) }
            }
            if !seeds.isEmpty {
                requests += seeds.count
                let radios = await ParaTiMix.loadRadios(seeds)
                var added = 0
                for song in radios.songs where allowed(song) && !keys.contains(RadioBlocklist.dedupeKey(for: song)) && seen.insert(song.videoId).inserted {
                    keys.insert(RadioBlocklist.dedupeKey(for: song))
                    sources[song.videoId] = "radioYT"
                    collected.append(song)
                    announce(.found(song))
                    added += 1
                    if added >= 15 { break }
                }
                PlaybackReport.record("radio: pocas canciones de la receta (\(collected.count - added)): se completa con \(added) de la radio de YouTube")
            }
        }
        var fresh: [SongItem] = []
        var stale: [SongItem] = []
        for song in collected {
            if isStale(song, recent: recent) { stale.append(song) } else { fresh.append(song) }
        }
        PlaybackReport.record("radio: tanda: \(fresh.count) nuevas para ti y \(stale.count) ya oidas, saltadas o puestas hace poco (solo entran si hacen falta)")
        let songs = RadioMemory.pushDownLowered(fresh) + stale.prefix(max(0, 10 - fresh.count))
        // Las que entran aun estando oidas, saltadas o puestas hace poco se marcan: son las que mas se saltan.
        for song in stale.prefix(max(0, 10 - fresh.count)) { sources[song.videoId] = (sources[song.videoId] ?? "otra") + "-repetida" }
        return RadioQueue(songs: songs, requests: requests, pendingSongs: pendingSongs, pendingArtists: pendingArtists, sources: sources)
    }

    /// Lo que quedaba por buscar de una tanda, o una tanda nueva de Gemini (`nextBatch`): se busca entero (sin limite de 12) y se devuelve para añadirlo a la cola.
    static func continueQueue(recipe: RadioRecipe, songs: [String], artists: [String], exclude: Set<String>, excludeKeys: Set<String>, onEvent: ((RadioSearchEvent) -> Void)? = nil) async -> RadioQueue {
        await gather(recipe: recipe, entries: songs, artists: artists, exclude: exclude, excludeKeys: excludeKeys, firstCount: nil, startSeed: nil, onEvent: onEvent)
    }

    /// Reparte las tres fuentes en un patron fijo (mas busquedas que radios y de vez en cuando una conocida) sin repetir artista en 3 seguidas.
    private static func compose(search: [SongItem], radio: [SongItem], familiar: [SongItem], first: [SongItem] = []) -> [SongItem] {
        // `first`: las canciones concretas de la receta (con epoca) salen antes que el resto de las busquedas.
        // Al azar, pero lo que la radio puso hace poco (ver RadioMemory) va al final de cada lista.
        // En la lista "a", las canciones de la receta van antes que las busquedas, pero solo dentro de lo no reciente: las de la receta que
        // ya salieron hace poco (el modelo propone casi siempre las mismas) van detras de las busquedas nuevas.
        let anchors = RadioMemory.split(first)
        let searched = RadioMemory.split(search)
        var pools: [String: [SongItem]] = [
            "a": anchors.fresh + searched.fresh + anchors.stale + searched.stale,
            "b": RadioMemory.prioritized(radio),
            "c": RadioMemory.prioritized(familiar)
        ]
        let pattern = ["a", "b", "a", "c", "b", "a"]
        var result: [SongItem] = []
        var usedKeys = Set<String>()
        var step = 0
        while result.count < 30, pools.values.contains(where: { !$0.isEmpty }) {
            let order = (0..<pattern.count).map { pattern[(step + $0) % pattern.count] }
            step += 1
            guard let name = order.first(where: { !(pools[$0] ?? []).isEmpty }), var pool = pools[name] else { continue }
            // La misma cancion con otro id (version de audio y de video) no entra dos veces en la cola.
            pool.removeAll { usedKeys.contains(RadioBlocklist.dedupeKey(for: $0)) }
            guard !pool.isEmpty else {
                pools[name] = pool
                continue
            }
            let recent = result.suffix(3).map(artistKey)
            let index = pool.firstIndex { song in
                let key = artistKey(song)
                return key.isEmpty || !recent.contains(key)
            } ?? 0
            let picked = pool.remove(at: index)
            usedKeys.insert(RadioBlocklist.dedupeKey(for: picked))
            result.append(picked)
            pools[name] = pool
        }
        return result
    }
}
