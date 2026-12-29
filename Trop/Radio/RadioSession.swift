//
//  RadioSession.swift
//  Trop
//
//  La radio de Sónar FM. Un toque en "Radio": los locutores preguntan que quieres oir, hablas, Gemini lo convierte en una receta, la app busca las
//  canciones, los locutores confirman y empieza la musica. Mientras suena, entre canciones hay comentarios (un "mini" casi siempre y de vez en cuando
//  una charla con cuña) que se generan por adelantado (con la cancion siguiente ya conocida) y se guardan en el movil; la musica baja mientras hablan.
//
//  Nunca se bloquea nada por esperar a Gemini: si una frase no llega a tiempo, ese hueco queda solo con musica; sin clave, sin red o con el tope de
//  gasto alcanzado, la radio sigue con musica sola. Si se pone otra musica (otra cola), la radio termina sola. El volumen siempre se devuelve a su sitio.
//

import AVFoundation
import Foundation
import Observation

/// Por donde va la busqueda de la cola: cuantas propuestas se han mirado, de cuantas, y las encontradas.
struct RadioPreparation: Equatable {
    var searched = 0
    var total = 0
    var found: [String] = []
}

/// Lo que va encontrando la busqueda mientras se prepara la radio.
@MainActor
private final class RadioFindings {
    private(set) var songs: [SongItem] = []
    /// Ids (los de la busqueda, antes de cambiar a la version de audio) que ya estan en la cola.
    var used: Set<String> = []
    /// Las que se han añadido con la musica ya puesta.
    var streamed: [SongItem] = []
    var sink: ((SongItem) -> Void)?
    var result: RadioQueue?
    /// Otra subida de la cancion de partida no entra.
    private let skipKey: String?

    init(skipKey: String?) {
        self.skipKey = skipKey
    }

    func add(_ song: SongItem) {
        guard skipKey == nil || RadioBlocklist.key(for: song) != skipKey else { return }
        songs.append(song)
        sink?(song)
    }
}

@Observable
@MainActor
final class RadioSession {
    static let shared = RadioSession()

    private(set) var isActive = false
    private(set) var isStarting = false
    /// De que va lo que se pidio ("Reggaeton clasico"), para la pestaña Radio mientras esta en el aire.
    private(set) var currentSummary = ""
    /// Para la pestaña Radio: quien habla, la seccion que esta en el aire, la frecuencia del dial y cuando toca la siguiente seccion.
    private(set) var speakingHost: String?
    /// Lo que dice ahora el que habla (subtitulos de la pestaña Radio); vacio si nadie habla.
    private(set) var speakingText = ""
    /// Lo ultimo que se dijo y quien lo dijo: la tarjeta de subtitulos lo deja (atenuado) hasta que vuelven a hablar.
    private(set) var lastText = ""
    private(set) var lastHost: String?
    private(set) var airingSection: RadioSectionKind?
    private(set) var frequency = 98.7
    /// Que seccion viene y cuando (para "A continuacion"); `nil` si no va a haber (solo musica, sin secciones o una en el aire).
    private(set) var sectionForecast: RadioSectionForecast?
    @ObservationIgnored private var nextSectionKind = RadioSectionKind.noticiero
    /// Las ultimas canciones que ya han sonado en esta emision (la mas reciente primero), para "Ha sonado" en la pestaña Radio.
    private(set) var recentSongs: [SongItem] = []

    private struct ReadyPiece {
        let kind: RadioPieceKind
        let clip: RadioClip
        let entry: RadioClip?
        let outro: RadioClip?
        let section: RadioSectionAssets?
        let turns: [RadioTurn]
        /// El golpe musical de Lyria que suena bajo el grito de entrada de una charla.
        var golpe: URL? = nil
    }

    /// La seccion que toca y aun no ha sonado. Se queda aunque saltes la cancion donde iba: sale al final de la siguiente.
    private struct PendingSection {
        /// Para que una respuesta que llega tarde (seccion anulada, otra radio) no se cuele.
        let token: Int
        /// La ya grabada (`nil`: sin preparar).
        var piece: ReadyPiece?
        /// La cancion siguiente para la que se escribio (solo la llamada y los mensajes la nombran).
        var nextKey = ""
        var generating = false
        /// Se salto la cancion donde iba, o no llegaba a tiempo.
        var carried = false
    }

    /// `true` mientras hay un corte previsto (o en marcha): AutoMix no mezcla en ese paso (ver `MixTransition.mixingEnabled`).
    var holdsMix: Bool { holdsMixFlag }

    /// Cuanto queda la musica mientras hay voz (ajuste) y hacia donde sube en las pausas entre frases.
    private var duckLevel: Double { RadioSettings.duckLevel }
    private var pauseLevel: Double { min(1, max(duckLevel + 0.15, 0.85)) }

    @ObservationIgnored private var loop: Task<Void, Never>?
    private let player = RadioClipPlayer()
    private let bedPlayer = RadioBedPlayer()
    @ObservationIgnored private var radioKeys: Set<String> = []
    @ObservationIgnored private var recipe: RadioRecipe?
    @ObservationIgnored private var familiar: [SongItem] = []
    @ObservationIgnored private var tasteText = ""
    @ObservationIgnored private var currentId: String?
    @ObservationIgnored private var currentSong: SongItem?
    @ObservationIgnored private var activatedAt = Date()
    @ObservationIgnored private var matchedOnce = false
    @ObservationIgnored private var transitionCount = 0
    @ObservationIgnored private var talkCount = 0
    @ObservationIgnored private var plannedKind: [String: RadioPieceKind] = [:]
    @ObservationIgnored private var ready: [String: ReadyPiece] = [:]
    @ObservationIgnored private var generating: Set<String> = []
    @ObservationIgnored private var played: Set<String> = []
    @ObservationIgnored private var speaking = false
    /// Cuando acabo de hablar la ultima pieza: con saltos seguidos las canciones duran segundos y se juntaban dos minis a 30-60 s (informe 2026-12-11).
    @ObservationIgnored private var lastSpeechEndedAt = Date.distantPast
    @ObservationIgnored private var speakingToKey: String?
    @ObservationIgnored private var radioIds: Set<String> = []
    @ObservationIgnored private var pausedTicks = 0
    @ObservationIgnored private var speechTask: Task<Void, Never>?
    @ObservationIgnored private var duckTask: Task<Void, Never>?
    @ObservationIgnored private var followerTask: Task<Void, Never>?
    @ObservationIgnored private var holdsMixFlag = false
    @ObservationIgnored private var breakActive = false
    @ObservationIgnored private var pausedByRadio = false
    @ObservationIgnored private var breakResumesCurrent = false
    @ObservationIgnored private var breakOutId = ""
    @ObservationIgnored private var breakNextKey = ""
    @ObservationIgnored private var breakPausedId: String?
    @ObservationIgnored private var breakStartedAt = Date()
    /// Cuanto puede durar el corte antes de que el vigilante lo de por colgado: 90 s, o mas si la seccion es larga (nota de voz, efectos).
    @ObservationIgnored private var breakLimit: TimeInterval = 90
    /// Cuando la radio pauso la cancion saliente del corte, y hasta cuando no cuenta que suene como "has pulsado reproducir" (un final tardio de la cancion).
    @ObservationIgnored private var breakPausedAt: Date?
    @ObservationIgnored private var ignorePlayUntil = Date.distantPast
    @ObservationIgnored private var breakTask: Task<Void, Never>?
    @ObservationIgnored private var handoverTask: Task<Void, Never>?
    /// Durante el relevo (la siguiente cancion ya entra bajo la voz): la musiquita se desvanece sola y el cambio de cancion que provoco el propio relevo no cancela el corte.
    @ObservationIgnored private var handingOver = false
    @ObservationIgnored private var handoverSongId: String?
    @ObservationIgnored private var sectionCount = 0
    @ObservationIgnored private var pendingSection: PendingSection?
    @ObservationIgnored private var sectionToken = 0
    /// Cuando entro la cancion que suena: recien cambiada, el reproductor aun puede dar los tiempos de la anterior.
    @ObservationIgnored private var songChangedAt = Date.distantPast
    /// Hasta donde ha llegado la cancion que suena y cuanto dura: al cambiar, dice si la has oido o la has saltado.
    @ObservationIgnored private var heardUpTo: Double = 0
    @ObservationIgnored private var heardDuration: Double = 0
    /// El ultimo cambio a mano que ya se conocia al entrar esta cancion: uno distinto es que la has cambiado tu.
    @ObservationIgnored private var manualSkipSeen: Date?
    /// El ultimo "siguiente" (o "Mezclar ya") con mezcla: la cancion sigue sonando unos segundos, pero el salto fue al pulsar.
    @ObservationIgnored private var mixSkip: (id: String, position: Double, at: Date)?
    /// Cuanto vale un salto con mezcla que no ha cambiado de cancion (con mala red la mezcla tarda 20 s o mas).
    private static let mixSkipWindow: TimeInterval = 60
    /// Canciones cuya mini o charla ya se oyo (o no se pudo hacer): las demas, si cambias de cancion, se quedan pendientes.
    @ObservationIgnored private var settled: Set<String> = []
    @ObservationIgnored private var toppingUp = false
    @ObservationIgnored private var topUps = 0
    /// Si una tanda nueva no llego, no se vuelve a pedir hasta esta hora (el bucle mira la cola cada segundo).
    @ObservationIgnored private var topUpRetryAt = Date.distantPast
    /// Ritmo irregular: tras cada comentario se sortea cuantos pasos de cancion faltan para el siguiente; y cada cuantos comentarios toca seccion.
    @ObservationIgnored private var nextTalkAt = 2
    @ObservationIgnored private var lastSectionTalk = 0
    @ObservationIgnored private var sectionInterval = 4
    @ObservationIgnored private var lastTalkWasCharla = false
    /// Cuantos comentarios seguidos (de paso en paso) llevan sorteados.
    @ObservationIgnored private var shortStreak = 0
    /// Las secciones salen en orden barajado (todas antes de repetir ninguna).
    @ObservationIgnored private var sectionQueue: [RadioSectionKind] = []
    /// "Por que suena": el motivo REAL de algunas canciones (solo en "Sónar FM para ti"), por clave de titulo y artista; `history`: sale de tu historial (solo con "La radio recuerda").
    @ObservationIgnored private var origins: [String: (text: String, history: Bool)] = [:]
    /// De donde sale cada cancion de la radio con receta (por id): receta, gemini, novedad, radioYT... con "-nueva" o "-resto" si llego en una ampliacion. Solo para el registro.
    @ObservationIgnored private var sources: [String: String] = [:]
    /// Sube al empezar la radio o al cambiar el ambiente: una ampliacion de la cola que tarda y llega despues ya no vale.
    @ObservationIgnored private var queueEpoch = 0
    /// Por donde va la busqueda de la cola (para la pantalla); `nil` si no se esta buscando nada.
    private(set) var preparation: RadioPreparation?
    /// La busqueda de la cola y lo que sigue añadiendo canciones con la musica ya puesta.
    @ObservationIgnored private var searchTask: Task<RadioQueue, Never>?
    @ObservationIgnored private var fillTask: Task<Void, Never>?
    @ObservationIgnored private var pendingConfirmation: Task<RadioClip?, Never>?
    /// Sube con cada busqueda (lo que cuente una anterior ya no vale) y con cada parada (una voz pendiente ya no suena).
    @ObservationIgnored private var prepToken = 0
    @ObservationIgnored private var stopCount = 0

    private init() {}

    /// Cuantos pasos de cancion hasta el proximo comentario, segun el ajuste "Cada N" y la regularidad: exacta (siempre N), natural (N-1, N o N+1, casi siempre N)
    /// o imprevisible (de 1 a 2N-1). Nunca mas del doble de N, y con N de 2 o mas, nunca tres comentarios seguidos. Con "Cada cancion" solo puede saltarse alguna.
    private func randomGap() -> Int {
        let base = RadioSettings.talkEvery
        var gap = base
        switch RadioSettings.rhythm {
        case 1:
            gap = (base == 1 ? [1, 1, 1, 1, 2] : [base - 1, base, base, base + 1]).randomElement() ?? base
        case 2:
            gap = base == 1 ? ([1, 1, 2].randomElement() ?? 1) : Int.random(in: 1...(2 * base - 1))
        default:
            break
        }
        gap = min(max(gap, 1), 2 * base)
        if base >= 2, gap == 1, shortStreak >= 2 { gap = 2 }
        shortStreak = gap == 1 ? shortStreak + 1 : 0
        return gap
    }

    /// Saca la siguiente seccion del mazo barajado (si se acaba, se baraja otra vez evitando repetir la ultima).
    private func refillSections(avoiding last: RadioSectionKind? = nil) {
        guard sectionQueue.isEmpty else { return }
        var deck = RadioSettings.enabledSections.shuffled()
        if let last, deck.first == last, deck.count > 1 { deck.append(deck.removeFirst()) }
        sectionQueue = separatingGuests(deck, after: last)
    }

    /// Los mensajes de oyentes y la llamada en directo usan los dos un oyente inventado con voz de invitado: no salen seguidos.
    private func separatingGuests(_ deck: [RadioSectionKind], after last: RadioSectionKind?) -> [RadioSectionKind] {
        func isGuest(_ kind: RadioSectionKind) -> Bool { kind == .whatsapp || kind == .llamada }
        var result = deck
        var previous = last
        for index in result.indices {
            if let before = previous, isGuest(before), isGuest(result[index]),
               let other = result.indices.first(where: { $0 > index && !isGuest(result[$0]) }) {
                result.swapAt(index, other)
            }
            previous = result[index]
        }
        return result
    }

    private func report(_ text: String) {
        PlaybackReport.record("radio: " + text)
    }

    // MARK: - Empezar

    /// La radio desde el menu de una cancion: esa cancion primero (si ya suena, no se reinicia) y despues parecidas, con los locutores.
    func begin(from song: SongItem) async {
        let artists = song.artists.map(\.name).filter { !$0.isEmpty }.joined(separator: ", ")
        let request = "Música parecida a «\(song.title)»" + (artists.isEmpty ? "" : " de \(artists)")
        await begin(request: request, startingWith: song)
    }

    /// El flujo completo del boton "Radio" (pregunta, escucha, receta, canciones, confirmacion, musica).
    /// `startSong`: la radio empieza por esa cancion (menu de la cancion) y sigue con parecidas; sin pregunta ni micrófono.
    func begin(request typed: String? = nil, startingWith startSong: SongItem? = nil) async {
        guard !isStarting else { return }
        guard RadioSettings.isConfigured else {
            PlaybackNotice.shared.show(NSLocalizedString("Set up the radio in Settings > Radio first.", comment: ""), style: .radio)
            return
        }
        isStarting = true
        // Si la musica no llega a arrancar con la cola nueva, no queda nada buscando ni bloqueado.
        var armed = false
        defer {
            isStarting = false
            if !armed { cancelPreparation() }
        }
        if isActive { stop(reason: "nueva peticion") }
        cancelPreparation()
        let token = stopCount
        let startedAt = Date()
        func elapsed() -> String { String(format: "%.1f", Date().timeIntervalSince(startedAt)) }
        report("empieza (gasto estimado de hoy \(String(format: "%.3f", RadioSettings.spentToday)) €)")

        PlayerController.shared.assertAudioSession()
        let np = NowPlaying.shared
        // Desde una cancion: esa suena ya, mientras se preparan las parecidas.
        var seed: SongItem?
        if let startSong { seed = await playSeed(startSong) }
        // Con una peticion escrita (las pildoras de la pestaña Radio) no hay pregunta ni micrófono, y la musica sigue hasta que llega la nueva cola.
        let wasPlaying = np.isPlaying && typed == nil
        if wasPlaying { PlayerController.shared.setPaused(true) }
        var resume = wasPlaying
        defer { if resume { PlayerController.shared.setPaused(false) } }

        var heard: String?
        if let typed {
            heard = typed
            report(startSong == nil ? "peticion repetida: \"\(typed)\"" : "desde cancion: \"\(typed)\"")
        } else {
            // 1) La pregunta de los locutores (guardada en el movil; la primera vez de todas se genera ahora).
            if RadioSettings.musicOnly {
                report("solo musica: sin pregunta")
            } else if let question = await RadioContent.question() {
                _ = await playClip(question)
            } else {
                report("sin pregunta (ni guardada ni se pudo generar)")
            }

            // 2) Escuchar lo que quieres oir.
            heard = await VoiceSearch.listenForRadio()
            guard heard != nil else {
                report("no se oyo nada")
                PlaybackNotice.shared.show(NSLocalizedString("I didn't catch that. Try the radio again.", comment: ""), style: .error)
                return
            }
            report("oido: \"\(heard ?? "")\"")
        }
        guard let spoken = heard else { return }

        // 3) La receta, mientras suena una frase de relleno guardada.
        preparation = RadioPreparation()
        let taste = await RadioPlanner.taste()
        let recipeStarted = Date()
        // Si Gemini no responde a la primera (timeout de 8 s o error), se reintenta una vez.
        let recipeTask = Task { () async -> RadioRecipe? in
            do {
                return try await RadioPlanner.recipe(for: spoken, taste: taste.text, level: startSong == nil ? "medium" : "low")
            } catch {
                if Task.isCancelled { return nil }
                self.report("receta: primer intento fallido (\(error.localizedDescription)); se reintenta una vez")
                return try? await RadioPlanner.recipe(for: spoken, taste: taste.text, level: startSong == nil ? "medium" : "low")
            }
        }
        let fillerTask = Task { await self.playFiller() }
        let recipe = await SonarMix.withTimeout(seconds: 50) { () async -> RadioRecipe? in await recipeTask.value }
        guard let recipe else {
            _ = await fillerTask.value
            resume = false
            if let startSong, let seed {
                report("receta: sin respuesta a tiempo; se pone la radio de YouTube de la cancion")
                if isSeed(seed, original: startSong) { PlaybackQueue.startRadio(for: seed) }
            } else {
                report("receta: sin respuesta a tiempo; se pone Para ti")
                _ = await SonarMix.start()
            }
            return
        }
        let recipeMs = Int(Date().timeIntervalSince(recipeStarted) * 1000)
        tasteText = taste.text
        RadioDiary.recordSession(request: spoken, summary: recipe.summary)
        // Las peticiones desde una cancion no van a las pildoras (repetirlas no empezaria por la cancion).
        if startSong == nil { RadioRecents.add(spoken) }
        currentSummary = recipe.summary
        frequency = Self.frequency(for: spoken)
        report("receta (\(recipeMs) ms): \(recipe.summary); confianza \(recipe.confidence); \(recipe.songs.count) canciones y \(recipe.artists.count) artistas elegidos por Gemini\(recipe.wantsNew ? "; pide novedades" : ""); entendio: \(recipe.interpretation)")

        // 4) La confirmacion y la busqueda, cada una por su lado: la voz suena en cuanto esta lista, sin esperar a las canciones.
        let talks = !RadioSettings.musicOnly
        let confirmationTask: Task<RadioClip?, Never>? = talks ? Task { await RadioPlanner.confirmationClip(spoken: spoken, recipe: recipe) } : nil
        pendingConfirmation = confirmationTask
        let voiceTask = Task { [weak self] in
            _ = await fillerTask.value
            guard let self, let confirmationTask else { return }
            await self.playConfirmation(confirmationTask, token: token, startedAt: startedAt)
        }
        let startKey = startSong.map { RadioBlocklist.key(for: $0) }
        let findings = RadioFindings(skipKey: startKey)
        let search = startSearch(recipe, familiar: taste.familiar, exclude: Set([startSong?.videoId, seed?.videoId].compactMap { $0 }), seed: startSong, findings: findings)
        // Se espera solo a las primeras (una si ya suena la cancion de partida, dos si no); el resto se busca con la musica puesta.
        let needed = startSong == nil ? 2 : 1
        var waits = 0
        while findings.result == nil, findings.songs.count < needed, waits < 400 {
            try? await Task.sleep(nanoseconds: 100_000_000)
            waits += 1
        }
        if let startSong, let seed, !isSeed(seed, original: startSong), np.lastAutomaticChange < startedAt {
            report("has puesto otra musica mientras se preparaba: no se toca")
            resume = false
            stopCount += 1
            confirmationTask?.cancel()
            player.stop()
            await voiceTask.value
            restoreVolumeNow()
            return
        }
        let built = findings.result
        let found = built?.songs ?? findings.songs
        let enough = built == nil ? !findings.songs.isEmpty : (found.count >= 5 || findings.songs.count >= needed)
        guard enough else {
            report("cola: \(found.count) canciones (peticiones a YouTube \(built?.requests ?? 0)); se pone \(startSong == nil ? "Para ti" : "la radio de YouTube de la cancion")")
            await voiceTask.value
            resume = false
            if let startSong, let seed {
                if isSeed(seed, original: startSong) { PlaybackQueue.startRadio(for: seed) }
            } else {
                _ = await SonarMix.start()
            }
            return
        }
        // Desde una cancion: ella va la primera y las parecidas detras.
        // (sin otra subida de la misma: el video oficial y el audio, o un remaster, tienen otro id pero la misma clave)
        var queue = found.filter { RadioBlocklist.key(for: $0) != startKey }
        findings.used = Set(queue.map(\.videoId))
        var initialSources = built?.sources ?? Dictionary(queue.map { ($0.videoId, "gemini") }, uniquingKeysWith: { first, _ in first })
        var seedPlaying = false
        if let startSong, let seed {
            var head = seed
            seedPlaying = isSeed(seed, original: startSong)
            if seedPlaying, np.queueSongs.indices.contains(np.queueIndex) { head = np.queueSongs[np.queueIndex] }
            queue.insert(head, at: 0)
            initialSources[head.videoId] = "semilla"
        }

        // 5) La musica empieza ya (si los locutores estan hablando, la voz la baja sola).
        resume = false
        // La cola se pone antes de activar la radio: su reloj no debe ver la cola anterior.
        if !seedPlaying { await startQueue(queue) }
        // La primera puede haberse cambiado por su version de audio (otro id y a veces otro titulo): la radio apunta las dos.
        activate(songs: seedPlaying ? queue : queue + np.queueSongs, recipe: recipe, familiar: taste.familiar)
        sources = initialSources
        if seedPlaying {
            // La cancion ya suena: no se reinicia, solo se cambia lo que viene detras.
            np.queueSongs = queue
            np.queueIndex = 0
            np.persistQueueState()
            np.applyAudioVersions()
            if !AutoMixEngine.shared.isActive { AutoMixEngine.shared.replan() }
        }
        armed = true
        report("musica a los \(elapsed()) s con \(queue.count) canciones")
        SonarLog.queue("radio: cola inicial", queue) { initialSources[$0.videoId] ?? "" }
        RadioMemory.note(queue)
        RadioReactions.reset()
        // Lo que falta de la tanda se busca ya con la musica sonando.
        fill(search, findings: findings, recipe: recipe, startedAt: startedAt)
        await voiceTask.value
        report("en marcha tras \(elapsed()) s en total")
    }

    /// Desde una cancion: la pone a sonar (si no sonaba) sin esperar a la receta ni a la cola. Devuelve la que suena (puede ser su version de audio).
    private func playSeed(_ song: SongItem) async -> SongItem {
        let np = NowPlaying.shared
        np.radioPreparing = true
        if isSeed(song, original: song) {
            if !np.isPlaying { PlayerController.shared.setPaused(false) }
            // La que suena de verdad (puede ser su version de audio): si no, la radio de reserva la reiniciaria.
            if np.queueSongs.indices.contains(np.queueIndex), np.queueSongs[np.queueIndex].videoId == np.videoId { return np.queueSongs[np.queueIndex] }
            return song
        }
        let item = await AudioCounterpartStore.shared.resolve(song)
        await startQueue([item])
        return item
    }

    /// ¿Lo que suena (o esta puesto) es la cancion de partida? Vale tambien su version de audio, que tiene otro id.
    private func isSeed(_ seed: SongItem, original: SongItem) -> Bool {
        let np = NowPlaying.shared
        let ids: Set<String> = [seed.videoId, original.videoId, AudioCounterpartStore.shared.preferAudio(original).videoId]
        if let id = np.videoId, ids.contains(id) { return true }
        return np.queueSongs.indices.contains(np.queueIndex) && ids.contains(np.queueSongs[np.queueIndex].videoId)
    }

    /// Pone la cola de la radio y la arranca. Al volver, la cola YA es la nueva: `PlaybackQueue.play` puede tardar en ponerla y lo que se añadiera antes se perderia.
    private func startQueue(_ songs: [SongItem]) async {
        guard let first = songs.first else { return }
        var list = songs
        list[0] = await AudioCounterpartStore.shared.resolve(first)
        let videoId = list[0].videoId
        SonarLog.action("reproducir (radio): «\(list[0].title)», puesto 1 de \(list.count)")
        PlayLog.setQueueLabel("lista:radio", seed: videoId)
        let np = NowPlaying.shared
        np.setQueue(list, startIndex: 0)
        np.beginLoadingFeedback(videoId: videoId)
        AnimatedArtworkService.shared.prefetch(list[0])
        loggedTask(Log.nowPlaying, "radio failed") {
            try await PlaybackManager.shared.resolveAndPlay(videoId: videoId, onlyIfCurrent: true)
        }
    }

    private func playConfirmation(_ task: Task<RadioClip?, Never>, token: Int, startedAt: Date) async {
        let confirmation = await SonarMix.withTimeout(seconds: 15) { () async -> RadioClip? in await task.value }
        guard stopCount == token else { return }
        guard let confirmation else {
            report("sin confirmacion (no llego a tiempo o fallo)")
            return
        }
        report("confirmacion a los \(String(format: "%.1f", Date().timeIntervalSince(startedAt))) s: \(String(format: "%.1f", confirmation.seconds)) s de voz")
        _ = await playClipDucked(confirmation)
        await duck(to: 1, over: 1.0)
    }

    // MARK: - Busqueda de la cola

    private func startSearch(_ recipe: RadioRecipe, familiar: [SongItem], exclude: Set<String>, seed: SongItem?, findings: RadioFindings) -> Task<RadioQueue, Never> {
        prepToken += 1
        let token = prepToken
        preparation = RadioPreparation(total: recipe.songs.count)
        let task = Task { () async -> RadioQueue in
            let built = await RadioPlanner.buildQueue(recipe: recipe, familiar: familiar, exclude: exclude, seed: seed, onEvent: { [weak self] event in
                self?.noteSearch(event, token: token)
                if case .found(let song) = event { findings.add(song) }
            })
            findings.result = built
            return built
        }
        searchTask = task
        return task
    }

    private func noteSearch(_ event: RadioSearchEvent, token: Int) {
        guard token == prepToken else { return }
        switch event {
        case .searching: preparation?.searched += 1
        case .found(let song): preparation?.found.append("\(song.artistNamesDisplay) - \(song.title)")
        }
    }

    /// Con la musica ya puesta: lo que la busqueda va encontrando se añade al final de la cola y, al acabar, lo que falte de la tanda.
    private func fill(_ search: Task<RadioQueue, Never>, findings: RadioFindings, recipe: RadioRecipe, startedAt: Date) {
        let epoch = queueEpoch
        // Ni la radio pide otra tanda ni la cola se rellena con la de YouTube mientras esta se esta buscando.
        toppingUp = true
        NowPlaying.shared.radioPreparing = true
        let add: (SongItem) -> Void = { [weak self] song in
            // Si acabas de poner otra cosa (y el reloj de la radio aun no la ha parado), no se le añade nada.
            guard let self, self.isActive, self.queueEpoch == epoch, self.isPlayingRadioQueue, findings.used.insert(song.videoId).inserted else { return }
            self.appendFound(song)
            findings.streamed.append(song)
        }
        findings.sink = add
        findings.songs.forEach(add)
        fillTask = Task { [weak self] in
            let built = await search.value
            findings.sink = nil
            guard let self, !Task.isCancelled, self.isActive, self.queueEpoch == epoch else { return }
            self.sources.merge(built.sources) { old, new in old == "semilla" ? old : new }
            if !findings.streamed.isEmpty { SonarLog.queue("radio: ampliacion", findings.streamed) { self.sources[$0.videoId] ?? "" } }
            var rest = built
            rest.songs = built.songs.filter { !findings.used.contains($0.videoId) && !self.radioKeys.contains(RadioBlocklist.key(for: $0)) }
            self.toppingUp = false
            if !rest.songs.isEmpty { self.appendToQueue(rest, label: "tanda") }
            self.report("cola: \(NowPlaying.shared.queueSongs.count) canciones a los \(String(format: "%.1f", Date().timeIntervalSince(startedAt))) s (peticiones a YouTube \(built.requests))")
            self.finishPending(built, recipe: recipe)
        }
    }

    private var isPlayingRadioQueue: Bool {
        let np = NowPlaying.shared
        guard np.queueSongs.indices.contains(np.queueIndex) else { return false }
        let current = np.queueSongs[np.queueIndex]
        return radioIds.contains(current.videoId) || radioKeys.contains(RadioBlocklist.key(for: current))
    }

    private func appendFound(_ song: SongItem) {
        let np = NowPlaying.shared
        np.queueSongs.append(song)
        np.persistQueueState()
        np.applyAudioVersions()
        radioKeys.insert(RadioBlocklist.key(for: song))
        radioIds.insert(song.videoId)
        if sources[song.videoId] == nil { sources[song.videoId] = "gemini" }
        RadioMemory.note([song])
    }

    private func endPreparation() {
        preparation = nil
        NowPlaying.shared.radioPreparing = false
    }

    private func cancelPreparation() {
        searchTask?.cancel()
        searchTask = nil
        fillTask?.cancel()
        fillTask = nil
        prepToken += 1
        endPreparation()
    }

    /// "Sónar FM para ti": un toque, sin pregunta ni microfono. Mezcla lo que mas escuchas, favoritas que llevas tiempo sin poner y novedades, y los locutores
    /// saben de donde sale cada cancion (ver `origins`). Sin canciones suficientes, suena "Para ti" de siempre.
    func beginForYou() async {
        guard !isStarting else { return }
        guard RadioSettings.isConfigured else {
            PlaybackNotice.shared.show(NSLocalizedString("Set up the radio in Settings > Radio first.", comment: ""), style: .radio)
            return
        }
        isStarting = true
        defer { isStarting = false }
        if isActive { stop(reason: "nueva peticion") }
        let startedAt = Date()
        report("empieza 'para ti' (gasto estimado de hoy \(String(format: "%.3f", RadioSettings.spentToday)) €)")
        PlayerController.shared.assertAudioSession()
        // La musica que suena sigue hasta que llega la nueva cola.
        let taste = await RadioPlanner.taste()
        let built = await SonarMix.withTimeout(seconds: 20) { () async -> RadioPlanner.ForYou? in await RadioPlanner.forYou(taste: taste) }
        guard let built else {
            report("para ti: sin canciones suficientes (o no llegaron a tiempo); se pone Para ti de siempre")
            _ = await SonarMix.start()
            return
        }
        let talks = !RadioSettings.musicOnly
        tasteText = taste.text
        RadioDiary.recordSession(request: "Sónar FM para ti", summary: built.recipe.summary)
        currentSummary = built.recipe.summary
        frequency = Self.frequency(for: "Sónar FM para ti")
        report("para ti: \(built.songs.count) canciones (\(built.liked) conocidas, \(built.forgotten) favoritas olvidadas, \(built.fresh) novedades; peticiones a YouTube \(built.requests))")
        let note = "ES LA RADIO PERSONAL DE LA PERSONA: mezcla lo que mas escucha, favoritas que hace tiempo no pone y alguna novedad. No cites titulos ni artistas."
        let confirmationTask: Task<RadioClip?, Never>? = talks
            ? Task { await RadioPlanner.confirmationClip(spoken: "Pon mi radio personal", recipe: built.recipe, note: note) }
            : nil
        let controller = PlayerController.shared
        if talks {
            controller.volumeScale = duckLevel
            controller.applyPlayerVolume()
        }
        activate(songs: built.songs, recipe: built.recipe, familiar: taste.familiar)
        origins = built.origins
        SonarLog.queue("radio: para ti", built.songs) { SonarLog.originTag(built.origins[RadioBlocklist.key(for: $0)]?.text ?? "") }
        RadioMemory.note(built.songs)
        PlaybackQueue.play(built.songs, startIndex: 0, log: Log.nowPlaying, context: "radio")
        let confirmation = await SonarMix.withTimeout(seconds: 12) { () async -> RadioClip? in await confirmationTask?.value }
        if let confirmation {
            report("confirmacion: \(String(format: "%.1f", confirmation.seconds)) s de voz")
            _ = await playClipDucked(confirmation)
        } else if talks {
            report("sin confirmacion (no llego a tiempo o fallo)")
        }
        await duck(to: 1, over: 1.0)
        report("en marcha tras \(String(format: "%.1f", Date().timeIntervalSince(startedAt))) s en total")
    }

    /// "Cambiar ambiente": la radio sigue en el aire y la cancion que suena NO se corta; solo cambian las que vienen detras. `typed`: lo escrito o una sugerencia;
    /// `nil`: se escucha por voz (la musica baja mientras se escucha). Si algo falla, la radio sigue como estaba.
    func changeVibe(_ typed: String?) async {
        guard isActive, !isStarting else { return }
        guard !breakActive else {
            PlaybackNotice.shared.show(NSLocalizedString("Wait for the segment to finish.", comment: ""), style: .radio)
            return
        }
        isStarting = true
        defer { isStarting = false }
        let np = NowPlaying.shared
        var heard = typed
        if heard == nil {
            let wasPlaying = np.isPlaying
            cancelSpeech()
            let controller = PlayerController.shared
            controller.volumeScale = 0.12
            controller.applyPlayerVolume()
            heard = await VoiceSearch.listenForRadio()
            restoreVolumeNow()
            controller.assertAudioSession()
            if wasPlaying {
                // Abrir el microfono cambia la sesion de audio: si la musica se quedo parada, se reanuda.
                try? await Task.sleep(nanoseconds: 400_000_000)
                if !np.isPlaying {
                    report("cambio de ambiente: la musica quedo parada tras escuchar; se reanuda")
                    controller.setPaused(false)
                }
            }
        }
        guard let spoken = heard?.trimmingCharacters(in: .whitespacesAndNewlines), !spoken.isEmpty else {
            report("cambio de ambiente: no se oyo nada")
            PlaybackNotice.shared.show(NSLocalizedString("I didn't catch that. Try the radio again.", comment: ""), style: .error)
            return
        }
        report("cambio de ambiente: \"\(spoken)\"\(typed == nil ? " (por voz)" : "")")
        let tasteSnapshot = tasteText
        let familiarSnapshot = familiar
        let newRecipe = await SonarMix.withTimeout(seconds: 50) { () async -> RadioRecipe? in try? await RadioPlanner.recipe(for: spoken, taste: tasteSnapshot) }
        guard isActive, let newRecipe else {
            report("cambio de ambiente: sin receta a tiempo; la radio sigue como estaba")
            PlaybackNotice.shared.show(NSLocalizedString("Couldn't change the vibe. The radio keeps going.", comment: ""), style: .error)
            return
        }
        let confirmationTask: Task<RadioClip?, Never>? = RadioSettings.musicOnly
            ? nil
            : Task { await RadioPlanner.confirmationClip(spoken: spoken, recipe: newRecipe) }
        let exclude = Set(np.queueSongs.map(\.videoId))
        let excludeKeys = Set(np.queueSongs.map { RadioBlocklist.dedupeKey(for: $0) })
        prepToken += 1
        let vibeToken = prepToken
        preparation = RadioPreparation(total: newRecipe.songs.count)
        // Se crea aqui (hilo principal) y no dentro del cierre del limite de tiempo.
        let listener: (RadioSearchEvent) -> Void = { [weak self] event in
            self?.noteSearch(event, token: vibeToken)
        }
        let built = await SonarMix.withTimeout(seconds: 75) { () async -> RadioQueue? in
            await RadioPlanner.buildQueue(recipe: newRecipe, familiar: familiarSnapshot, exclude: exclude, excludeKeys: excludeKeys, onEvent: listener)
        }
        guard isActive, let built, built.songs.count >= 5 else {
            preparation = nil
            report("cambio de ambiente: \(built?.songs.count ?? 0) canciones; la radio sigue como estaba")
            PlaybackNotice.shared.show(NSLocalizedString("Couldn't change the vibe. The radio keeps going.", comment: ""), style: .error)
            return
        }
        guard isActive, np.queueSongs.indices.contains(np.queueIndex) else {
            preparation = nil
            report("cambio de ambiente: la radio ya no estaba en el aire; no se toca la cola")
            return
        }
        // Lo que quedara por añadir del ambiente anterior ya no entra.
        searchTask?.cancel()
        fillTask?.cancel()
        // La cancion que suena se queda y lo que viene detras es nuevo (sin reiniciarla, como en "desde esta cancion"). Si hay una mezcla de AutoMix armada o un corte de
        // seccion en marcha, tambien se queda la siguiente (esa mezcla o ese corte ya cuentan con ella): el ambiente nuevo empieza una cancion mas tarde.
        let keepNext = AutoMixEngine.shared.isActive || breakActive
        let head = Array(np.queueSongs.prefix(min(np.queueSongs.count, np.queueIndex + (keepNext ? 2 : 1))))
        np.queueSongs = head + built.songs
        np.persistQueueState()
        np.applyAudioVersions()
        if keepNext {
            report("cambio de ambiente: la siguiente se queda (mezcla o seccion en marcha)")
        } else {
            AutoMixEngine.shared.replan()
            ready = [:]
        }
        for queued in built.songs {
            radioIds.insert(queued.videoId)
            radioKeys.insert(RadioBlocklist.key(for: queued))
        }
        recipe = newRecipe
        origins = [:]
        topUps = 0
        toppingUp = false
        queueEpoch += 1
        currentSummary = newRecipe.summary
        frequency = Self.frequency(for: spoken)
        RadioDiary.recordSession(request: spoken, summary: newRecipe.summary)
        RadioRecents.add(spoken)
        report("cambio de ambiente: \(newRecipe.summary); \(built.songs.count) canciones nuevas detras de la que suena (peticiones a YouTube \(built.requests))")
        sources.merge(built.sources) { _, new in new }
        SonarLog.queue("radio: cambio de ambiente", built.songs) { built.sources[$0.videoId] ?? "" }
        RadioMemory.note(built.songs)
        topUpRetryAt = .distantPast
        RadioReactions.reset()
        finishPending(built, recipe: newRecipe)
        if let confirmationTask {
            let confirmation = await SonarMix.withTimeout(seconds: 12) { () async -> RadioClip? in await confirmationTask.value }
            if let confirmation, isActive, !breakActive, !speaking {
                report("confirmacion: \(String(format: "%.1f", confirmation.seconds)) s de voz")
                _ = await playClipDucked(confirmation)
                await duck(to: 1, over: 1.0)
            } else {
                report("cambio de ambiente: sin confirmacion")
            }
        }
    }

    private func playClip(_ clip: RadioClip) async -> Bool {
        await player.play(clip.needsBoost ? RadioAudio.boosted(clip.wav) : clip.wav)
    }

    /// Reproduce un clip con la musica por debajo, como en una radio de verdad: baja mientras hay voz y sube en las pausas entre frases. Se sigue la
    /// posicion del audio contra un mapa de donde hay voz.
    private func playClipDucked(_ clip: RadioClip, turns: [RadioTurn]? = nil, golpe: URL? = nil) async -> Bool {
        let map = RadioAudio.activity(of: clip.wav)
        followerTask?.cancel()
        // Con golpe musical (la entrada de una charla): suena junto al grito, baja mientras se habla y sube en las pausas, como la musica de una radio.
        if let golpe { bedPlayer.start(url: golpe, volume: 0.5) }
        let shownTurns = turns ?? clip.turns
        let starts = shownTurns.map { RadioAudio.starts(of: clip, turns: $0) } ?? []
        let follower = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let index = Int(self.player.currentTime / RadioAudio.activityWindow)
                let talking = map.indices.contains(index) ? map[index] : true
                let target = talking ? self.duckLevel : self.pauseLevel
                let controller = PlayerController.shared
                controller.volumeScale += (target - controller.volumeScale) * 0.3
                controller.applyPlayerVolume()
                if golpe != nil {
                    let wanted: Float = talking ? 0.12 : 0.5
                    self.bedPlayer.volume += (wanted - self.bedPlayer.volume) * 0.25
                }
                if let shownTurns { self.updateHost(turns: shownTurns, starts: starts, seconds: clip.seconds) }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
        }
        followerTask = follower
        let finished = await playClip(clip)
        follower.cancel()
        if golpe != nil {
            // El golpe se apaga con un fundido corto cuando acaba el grito.
            bedPlayer.fade(to: 0, over: 0.6)
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 700_000_000)
                if self?.breakActive == false { self?.bedPlayer.stop() }
            }
        }
        if shownTurns != nil { setHost(nil) }
        return finished
    }

    /// Quien habla ahora. `starts` son los segundos en que empieza cada frase (ver `RadioAudio.turnStarts`); si no se pudieron calcular, se reparte la duracion
    /// del audio entre los turnos segun lo que dice cada uno.
    private func updateHost(turns: [RadioTurn], starts: [Double], seconds: Double) {
        guard seconds > 0, !turns.isEmpty else { return }
        var index = turns.count - 1
        if starts.count == turns.count {
            index = 0
            let now = player.currentTime
            for (position, start) in starts.enumerated() where now >= start { index = position }
        } else {
            let fraction = min(max(player.currentTime / seconds, 0), 0.999)
            let total = Double(turns.reduce(0) { $0 + max(1, $1.text.count) })
            var accumulated = 0.0
            for (position, turn) in turns.enumerated() {
                accumulated += Double(max(1, turn.text.count)) / total
                if fraction < accumulated {
                    index = position
                    break
                }
            }
        }
        let host: String? = turns[index].speaker
        let line = turns[index].text
        // La risa va como etiqueta en el texto: en pantalla no se enseña.
        let shown = line.replacingOccurrences(of: "<laugh>", with: "").trimmingCharacters(in: .whitespaces)
        if speakingText != shown { speakingText = shown }
        if !shown.isEmpty, lastText != shown {
            lastText = shown
            lastHost = host
        }
        setHost(host)
    }

    private func setHost(_ host: String?) {
        if host == nil, !speakingText.isEmpty { speakingText = "" }
        if speakingHost != host { speakingHost = host }
    }

    /// La frecuencia del dial (88,1 a 107,9) sale de lo que pides, asi que cada peticion cae en un punto distinto.
    private static func frequency(for text: String) -> Double {
        let sum = text.lowercased().unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 1_000 }
        return 88.1 + Double(sum % 199) / 10.0
    }

    private func playFiller() async {
        guard !RadioSettings.musicOnly, let filler = RadioContent.cachedFiller() else { return }
        // Con la musica por debajo si esta sonando (desde una cancion, o mientras sigue la anterior).
        _ = await playClipDucked(filler)
        await duck(to: 1, over: 0.6)
    }

    // MARK: - Sesion

    private func activate(songs: [SongItem], recipe: RadioRecipe, familiar: [SongItem]) {
        self.recipe = recipe
        self.familiar = familiar
        radioKeys = Set(songs.map { RadioBlocklist.key(for: $0) })
        radioIds = Set(songs.map(\.videoId))
        origins = [:]
        sources = [:]
        queueEpoch += 1
        pausedTicks = 0
        ready = [:]
        generating = []
        played = []
        plannedKind = [:]
        pendingSection = nil
        settled = []
        mixSkip = nil
        manualSkipSeen = NowPlaying.shared.lastManualSkipTime
        heardUpTo = 0
        heardDuration = 0
        sectionForecast = nil
        currentId = nil
        currentSong = nil
        recentSongs = []
        lastText = ""
        lastHost = nil
        transitionCount = 0
        talkCount = 0
        topUps = 0
        toppingUp = false
        matchedOnce = false
        activatedAt = Date()
        lastSectionTalk = 0
        sectionInterval = Int.random(in: 3...4)
        lastTalkWasCharla = false
        shortStreak = 0
        // El primer comentario nunca tarda mas de lo que pides (el sorteo solo reparte los siguientes).
        nextTalkAt = min(randomGap(), RadioSettings.talkEvery)
        sectionQueue = []
        refillSections()
        nextSectionKind = sectionQueue.first ?? .noticiero
        // Se calientan los datos del mundo (sin Gemini) para que el tiempo en directo ya este cuando toque un comentario.
        Task { _ = await RadioWorld.snapshot() }
        isActive = true
        WidgetDataStore.shared.radioChanged(true)
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.tick()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    func stop(reason: String = "parada") {
        guard isActive else { return }
        isActive = false
        stopCount += 1
        pendingConfirmation?.cancel()
        pendingConfirmation = nil
        cancelPreparation()
        WidgetDataStore.shared.radioChanged(false)
        loop?.cancel()
        loop = nil
        currentSummary = ""
        speakingHost = nil
        speakingText = ""
        lastText = ""
        lastHost = nil
        airingSection = nil
        currentSong = nil
        recentSongs = []
        cancelBreak(resume: true)
        cancelSpeech()
        setHold(false)
        restoreVolumeNow()
        ready = [:]
        plannedKind = [:]
        generating = []
        pendingSection = nil
        sectionForecast = nil
        report("termina (\(reason))")
        Task { await LogUploader.shared.upload() }
    }

    /// Para el registro: de donde sale una cancion de la radio ("" si no es de la radio).
    func logOrigin(for song: SongItem) -> String {
        guard isActive else { return "" }
        let key = RadioBlocklist.key(for: song)
        guard radioKeys.contains(key) || radioIds.contains(song.videoId) else { return "" }
        if let origin = origins[key] { return "radio-" + SonarLog.originTag(origin.text) }
        if let source = sources[song.videoId] { return "radio-" + source }
        return "radio"
    }

    /// Se ha metido una descargada porque la siguiente no cargaba: sigue siendo la radio, no "otra musica".
    func adoptFiller(_ song: SongItem) {
        guard isActive else { return }
        radioIds.insert(song.videoId)
        radioKeys.insert(RadioBlocklist.key(for: song))
    }

    /// "Esto no, en la radio": la cancion no vuelve a salir en la radio y pasa a la siguiente si es la que suena.
    func notThisOne(_ song: SongItem) {
        RadioBlocklist.add(song)
        RadioDiary.recordNotThis()
        report("esto no: \(song.title)")
        PlaybackNotice.shared.show(NSLocalizedString("Got it. That one won't play on the radio again.", comment: ""), style: .radio)
        let np = NowPlaying.shared
        guard np.queueSongs.indices.contains(np.queueIndex) else { return }
        let head = Array(np.queueSongs.prefix(np.queueIndex + 1))
        let tail = np.queueSongs.dropFirst(np.queueIndex + 1).filter { !RadioBlocklist.contains($0) }
        if head.count + tail.count != np.queueSongs.count {
            np.queueSongs = head + tail
            np.persistQueueState()
        }
        if RadioBlocklist.contains(np.queueSongs[np.queueIndex]), np.hasNext {
            np.playNext()
        }
    }

    // MARK: - Cada segundo

    private func tick() {
        guard isActive else { return }
        let np = NowPlaying.shared
        guard let id = np.videoId, np.queueSongs.indices.contains(np.queueIndex) else { return }
        let song = np.queueSongs[np.queueIndex]
        if radioKeys.contains(RadioBlocklist.key(for: song)) || radioIds.contains(id) {
            matchedOnce = true
            // Las versiones de audio cambian el titulo y el id de las canciones que vienen: se apuntan todas las de la cola para no confundirlas
            // con otra musica.
            for queued in np.queueSongs {
                radioIds.insert(queued.videoId)
                radioKeys.insert(RadioBlocklist.key(for: queued))
            }
        } else if matchedOnce || Date().timeIntervalSince(activatedAt) > 45 {
            // Suena otra cosa (otra cola): la radio termina.
            stop(reason: "has puesto otra musica")
            return
        } else {
            return
        }
        if id != currentId { songChanged(to: id, song: song) }
        // Recien cambiada, el reproductor aun puede dar los tiempos de la anterior.
        if np.loadingTrackId == nil, Date().timeIntervalSince(songChangedAt) >= 5 {
            heardUpTo = max(heardUpTo, np.currentTime)
            if np.duration > 0 { heardDuration = np.duration }
        }
        // Sin mezcla en el paso donde toca seccion. Solo se pide con AutoMix libre: si aun esta terminando la mezcla que trae esta cancion, apagarla
        // la cancelaria y recargaria la cancion en ese punto.
        cancelPendingSectionIfSwitchedOff()
        if RadioSettings.musicOnly, holdsMixFlag, !breakActive { setHold(false) }
        if plannedKind[id] == RadioPieceKind.section, !RadioSettings.musicOnly, !holdsMixFlag, !breakActive, !AutoMixEngine.shared.isActive { setHold(true) }
        updateSectionForecast()
        if breakActive {
            // Un corte en marcha: la cancion esta pausada por la radio. Si pasan 90 s o pulsas reproducir, se acaba y sigue la musica.
            if Date().timeIntervalSince(breakStartedAt) > breakLimit {
                report("corte: pasaron \(Int(breakLimit)) s, se reanuda la musica")
                cancelBreak(resume: true)
            } else if pausedByRadio, np.isPlaying, Date() > ignorePlayUntil {
                report("corte: has pulsado reproducir, se salta la seccion")
                cancelBreak(resume: id == breakOutId)
            }
            return
        }
        // En pausa no hay voz. Al cambiar de cancion el reproductor puede pasar un instante por "no suena" mientras carga la siguiente: eso no es una
        // pausa (si lo fuera, se cortaria la voz justo en el cambio). Solo cuenta si no esta cargando y sigue asi 2 segundos seguidos.
        guard np.isPlaying || np.loadingTrackId != nil else {
            pausedTicks += 1
            // Con una voz hablando se aguanta mas (5 s): si la siguiente cancion falla al cargar (403) y se vuelve a pedir, el reproductor pasa un par de segundos
            // sin sonar ni "cargar" y cortaba la voz a medias, dejando la musica baja (informe 2026-12-04). Una pausa de verdad dura mas que eso.
            if pausedTicks >= (speaking ? 5 : 2), speaking { cancelSpeech(reason: "el reproductor lleva \(pausedTicks) s sin sonar ni cargar") }
            return
        }
        pausedTicks = 0
        topUpIfNeeded()
        // Con "siguiente" y mezcla la cancion sigue unos segundos: no esta acabando, no se prepara ni se lanza nada para ella.
        if let skip = mixSkip, skip.id == id, Date().timeIntervalSince(skip.at) < Self.mixSkipWindow { return }
        // "Solo musica" (o cambiando el ambiente): no se prepara ni se emite nada de voz.
        guard !RadioSettings.musicOnly, !isStarting, np.queueIndex + 1 < np.queueSongs.count, let kind = plannedKind[id] else { return }
        let next = np.queueSongs[np.queueIndex + 1]
        let key = id + ">" + next.videoId

        // Si el DJ reordeno y la siguiente ya no es la que tenia el comentario, ese comentario ya no vale.
        if let stale = ready.keys.first(where: { $0.hasPrefix(id + ">") && $0 != key }) {
            ready[stale] = nil
            report("comentario descartado: cambio la cancion siguiente")
        }

        // Una seccion: se prepara con la cancion sonando y se emite como un corte justo al final de esta (no se come ninguna cancion).
        if kind == .section {
            tickSection(id: id, key: key, next: next)
            return
        }

        // Se pide el comentario cuando la cancion lleva un rato sonando (si la saltas enseguida, no se gasta).
        if ready[key] == nil, !generating.contains(key), !played.contains(key) {
            if np.currentTime >= 8 {
                // Igual que en las secciones: se espera a que falte poco para la voz (antes se pedia a los 8 s y, si saltabas de cancion, se tiraba).
                let budget = generationBudget(for: kind)
                let until = secondsUntilCut(of: id)
                if let until, until > budget { return }
                // Una pieza no se prepara si la anterior acaba de acabar (menos de 45 s): saldria otra casi pegada.
                if Date().timeIntervalSince(lastSpeechEndedAt) < 45 { return }
                if let until, tooLate(until, kind: kind == .charla ? .charla : .mini, key: key) { return }
                report("preparando \(kind == .charla ? "charla" : "mini") a los \(Int(np.currentTime)) s de la cancion (faltan \(until.map { String(Int($0)) } ?? "?") s para el corte; margen \(Int(budget)) s)")
                generate(key: key, kind: kind, previous: song, next: next)
            }
            return
        }
        guard let piece = ready[key], !played.contains(key), !speaking else { return }

        // La voz empieza para que la mayor parte suene sobre la INTRO de la siguiente cancion (como un locutor de verdad, que habla sobre la entrada del tema) y solo
        // el principio sobre el final de esta.
        var end = np.duration
        // Solo si la mezcla esta preparada de verdad (o aun falta tiempo para que lo este: se prepara 30 s antes del corte). Si a menos de 20 s del corte no lo esta (403 en la
        // entrante), la cancion sigue hasta su final real y la voz se calcula contra el (informe 258).
        if let planned = AutoMixEngine.shared.plannedMixStart(for: id), planned > np.currentTime,
           AutoMixEngine.shared.hasPreparedMix(for: id) || planned - np.currentTime > 20 { end = planned }
        guard end > 0 else { return }
        let remaining = end - np.currentTime
        let share = voiceShareOverNext(next: next, seconds: piece.clip.seconds)
        let lead = piece.clip.seconds * (1 - share) + 0.5 + (piece.entry?.seconds ?? 0)
        if remaining <= lead {
            if remaining > lead - 4 {
                startSpeech(piece, key: key, expectingKey: RadioBlocklist.key(for: next))
            } else {
                played.insert(key)
                report("comentario descartado: llego tarde (faltaban \(Int(remaining)) s)")
            }
        }
    }

    private func tickSection(id: String, key: String, next: SongItem) {
        guard var pending = pendingSection else {
            plannedKind[id] = nil
            releaseMix()
            return
        }
        // La llamada y los mensajes presentan la cancion que viene: con otra siguiente hay que escribirlas otra vez.
        if let kind = pending.piece?.section?.kind, kind.namesNextSong, pending.nextKey != RadioBlocklist.key(for: next) {
            report("\(kind.title): la siguiente cancion es otra, se escribe de nuevo")
            sectionQueue.removeAll { $0 == kind }
            sectionQueue.insert(kind, at: 0)
            pending.piece = nil
            pendingSection = pending
        }
        // Una pendiente llega ya grabada: sin esperar a que la cancion este puesta de verdad, el corte entraba al principio con los tiempos de la anterior.
        guard Date().timeIntervalSince(songChangedAt) >= 5, NowPlaying.shared.loadingTrackId == nil else { return }
        let clock = PlayerController.shared
        let total = clock.duration > 0 ? clock.duration : NowPlaying.shared.duration
        // Como AutoMix, la seccion no espera al ultimo segundo: con la cancion analizada entra cuando acaba su ultimo estribillo (o, como mucho, lo que permite el ajuste
        // "Momento de la mezcla" antes del final), con el fundido cayendo sobre la salida natural de la cancion.
        let entry = total > 0 ? sectionEntryTime(for: id, total: total) : 0
        let until = entry - clock.currentTime
        guard let piece = pending.piece else {
            if pending.generating {
                // Ya no llega a esta cancion: que mezcle, y sale al final de la siguiente.
                if total > 0, until < 10 { postponeSection(on: id) }
                return
            }
            guard NowPlaying.shared.currentTime >= 8 else { return }
            // No se prepara nada hasta que falta poco para la voz (si saltas antes, no se ha gastado nada), salvo una que quedo pendiente: con saltos al final no llegaria
            // nunca, y mientras esta pendiente no hay otros comentarios.
            let independent = upcomingSectionKind()?.namesNextSong == false
            if total > 0 {
                let budget = generationBudget(for: .section)
                if until > budget, !pending.carried { return }
                if tooLate(until, kind: .section, key: key) {
                    postponeSection(on: id)
                    if independent {
                        report("seccion: se prepara ya para tenerla lista")
                        generateSection(next: next)
                    }
                    return
                }
                report("preparando seccion a los \(Int(clock.currentTime)) s de la cancion (faltan \(Int(until)) s para el corte; margen \(Int(budget)) s)")
            }
            generateSection(next: next)
            return
        }
        // El corte se corto antes de oirse (pulsaste reproducir durante el fundido): vuelve la mezcla y sale al final de la siguiente.
        if played.contains(key) {
            postponeSection(on: id)
            return
        }
        guard total > 0 else { return }
        if total - clock.currentTime <= 7.5 || clock.currentTime >= entry {
            if entry < total - 8.5 { report("seccion: entra en el segundo \(Int(clock.currentTime)) (la cancion dura \(Int(total)) s): su ultimo estribillo acaba antes del final") }
            startBreak(piece, key: key, outId: id, nextKey: RadioBlocklist.key(for: next))
        }
    }

    /// La mezcla vuelve cuando ya no va a haber corte en esta cancion (si se quedaba bloqueada, la siguiente entraba sin seccion y sin mezcla).
    private func releaseMix() {
        guard holdsMixFlag, !breakActive else { return }
        setHold(false)
        AutoMixEngine.shared.replan()
    }

    /// No llega a esta cancion: vuelve la mezcla y la seccion queda para la siguiente.
    private func postponeSection(on id: String) {
        report("seccion: a esta cancion no llega, queda para el final de la siguiente")
        plannedKind[id] = nil
        pendingSection?.carried = true
        releaseMix()
    }

    private func cancelPendingSection(_ reason: String) {
        guard pendingSection != nil else { return }
        pendingSection = nil
        report("seccion pendiente anulada: \(reason)")
        if let id = currentId, plannedKind[id] == RadioPieceKind.section { plannedKind[id] = nil }
        releaseMix()
    }

    /// Lo que se apaga anula la pendiente: "Solo musica", "Sin secciones", su interruptor (o la Historia de medianoche fuera de su horario).
    private func cancelPendingSectionIfSwitchedOff() {
        guard let pending = pendingSection, !breakActive else { return }
        if RadioSettings.musicOnly {
            cancelPendingSection("solo musica")
        } else if !RadioSettings.sectionsEnabled || RadioSettings.enabledSections.isEmpty {
            cancelPendingSection("secciones apagadas")
        } else if let kind = pending.piece?.section?.kind, !RadioSettings.enabledSections.contains(kind) {
            cancelPendingSection("\(kind.name) apagada o fuera de su horario")
        }
    }

    /// La que va a salir: la ya grabada, la que se esta preparando o la primera encendida del mazo.
    private func upcomingSectionKind() -> RadioSectionKind? {
        if let kind = pendingSection?.piece?.section?.kind { return kind }
        if pendingSection?.generating == true { return nextSectionKind }
        let enabled = RadioSettings.enabledSections
        return sectionQueue.first { enabled.contains($0) } ?? enabled.first
    }

    private func updateSectionForecast() {
        let forecast = makeSectionForecast()
        if forecast != sectionForecast { sectionForecast = forecast }
    }

    private func makeSectionForecast() -> RadioSectionForecast? {
        guard isActive, !breakActive, !RadioSettings.musicOnly, RadioSettings.sectionsEnabled, let kind = upcomingSectionKind() else { return nil }
        if pendingSection != nil {
            // Pendiente: al final de esta, o de la siguiente si a esta ya no llega.
            let here = currentId.map { plannedKind[$0] == RadioPieceKind.section } ?? false
            return RadioSectionForecast(kind: kind, songs: here ? 0 : 1, exact: true)
        }
        // Sin planear aun: cuantos comentarios faltan para que toque, y cuantas canciones hasta ese. Mas alla del proximo comentario solo es exacto con el ritmo "Exacto".
        let talks = max(1, lastSectionTalk + sectionInterval - talkCount)
        let songs = max(1, nextTalkAt - transitionCount) + (talks - 1) * RadioSettings.talkEvery
        return RadioSectionForecast(kind: kind, songs: songs, exact: talks == 1 || RadioSettings.rhythm == 0)
    }

    /// Lo que tardo en prepararse la ultima pieza de cada tipo (texto + voz), para saber con cuanta antelacion pedir la siguiente.
    @ObservationIgnored private var generationTimes: [RadioPieceKind: Double] = [:]
    /// Piezas que no se prepararon por no llegar a tiempo (para avisarlo una sola vez en el informe).
    @ObservationIgnored private var skippedLate: Set<String> = []

    /// Con cuantos segundos de antelacion (antes del corte de esta cancion) hay que empezar a preparar una pieza: el doble de lo que tardo la ultima de ese tipo (por si Gemini
    /// o Fish van lentos), no menos de 45 s, mas lo que se oye de la voz sobre el final de esta cancion (unos 35 s; en una seccion, 8 s del fundido). Con canciones cortas la cuenta
    /// sale ya desde el principio y se pide a los 8 s como antes.
    private func generationBudget(for kind: RadioPieceKind) -> Double {
        let last = generationTimes[kind] ?? (kind == .section ? 30 : 15)
        return min(110, max(45, last * 2) + (kind == .section ? 8 : 35))
    }

    /// `true` si ya falta tan poco para el corte que la pieza no llegaria (tras un salto con mezcla o saltos en cadena la cancion nueva ya tiene el corte a 5-7 s: informe 2026-12-11,
    /// 3 de 4 charlas asi se tiraron). Las minis (5 s de peticion) aun llegan con poco; una charla necesita unos 18 s y una seccion unos 30.
    private func tooLate(_ until: Double, kind: RadioPieceKind, key: String) -> Bool {
        let minimum: Double
        switch kind {
        case .mini: minimum = 5
        case .charla: minimum = 18
        case .section: minimum = 30
        }
        guard until < minimum else { return false }
        if skippedLate.insert(key).inserted {
            report("no se prepara \(kind == .section ? "la seccion" : (kind == .charla ? "la charla" : "la mini")): faltan \(Int(max(0, until))) s para el corte y no llegaria (minimo \(Int(minimum)) s)")
        }
        return true
    }

    private func noteGeneration(_ kind: RadioPieceKind, seconds: Double) {
        let old = generationTimes[kind] ?? seconds
        generationTimes[kind] = max(seconds, old * 0.7)
    }

    /// Cuanto falta para que acabe esta cancion o, si AutoMix ya tiene planeada la mezcla, para el corte; `nil` si no se sabe lo que dura.
    private func secondsUntilCut(of id: String) -> Double? {
        let np = NowPlaying.shared
        var end = np.duration
        if let planned = AutoMixEngine.shared.plannedMixStart(for: id), planned > np.currentTime { end = planned }
        guard end > 0 else { return nil }
        return end - np.currentTime
    }

    /// El segundo de la cancion en que empieza el fundido hacia una seccion. Sin analisis de la cancion, a 7,5 s del final (como siempre). Con analisis, el fundido (7 s) acaba donde
    /// AutoMix daria por terminada la cancion (el final de su ultimo estribillo, sin pasarse del ajuste "Momento de la mezcla"), empezando en un inicio de compas, y nunca antes
    /// de los 30 s.
    private func sectionEntryTime(for id: String, total: Double) -> Double {
        let fallback = total - 7.5
        guard let out = TrackAnalysisStore.shared.structure(for: id, role: .outgoing), out.musicEndMs > 0 else { return fallback }
        let naturalEnd = max(out.lastChorusEndMs ?? out.musicEndMs, out.musicEndMs - SettingsStore.shared.autoMixTiming.maxEarlyMs)
        var start = Double(naturalEnd) / 1000 - 7
        if let bar = out.downbeatsMs.last(where: { Double($0) / 1000 <= start }), start - Double(bar) / 1000 < out.beatMs * 4 / 1000 {
            start = Double(bar) / 1000
        }
        return min(fallback, max(30, start))
    }

    /// Que parte de la voz suena ya sobre la siguiente cancion: si el analisis de la cancion dice cuanto dura su intro, casi toda la voz cabe encima de ella
    /// (hasta el 90 %); si no se sabe, el 60 %. Antes era un 30 %.
    private func voiceShareOverNext(next: SongItem, seconds: Double) -> Double {
        guard seconds > 0 else { return 0.6 }
        if let ms = TrackAnalysisStore.shared.structure(for: next.videoId, role: .incoming)?.introEndMs, ms >= 3_000 {
            return min(0.9, max(0.5, Double(ms) / 1_000 / seconds))
        }
        return 0.6
    }

    /// El usuario pasa a la siguiente con una mezcla (ver AutoMixEngine.mixNow).
    func noteMixSkip(of videoId: String, at position: Double) {
        guard isActive else { return }
        mixSkip = (videoId, position, Date())
    }

    /// `true` si la cancion que acaba de dejar de sonar la cambiaste tu antes de la mitad. Lo que acaba solo (tambien arrastrando la barra hasta el final,
    /// o el relevo tras una seccion) cuenta siempre como oida.
    private func leftEarly(_ videoId: String) -> Bool {
        let np = NowPlaying.shared
        let position: Double
        if let skip = mixSkip, skip.id == videoId, Date().timeIntervalSince(skip.at) < Self.mixSkipWindow {
            position = skip.position
        } else if let manual = np.lastManualSkipTime, manual != manualSkipSeen, manual != np.lastRadioAdvance {
            position = heardUpTo
        } else {
            return false
        }
        return heardDuration > 0 ? position < heardDuration / 2 : position < 60
    }

    private func songChanged(to id: String, song: SongItem) {
        let previousId = currentId
        let skipped = previousId.map { leftEarly($0) } ?? false
        // El salto con mezcla ya esta contado (si vuelves a esa cancion, se puede hablar en ella).
        if mixSkip?.id != id { mixSkip = nil }
        manualSkipSeen = NowPlaying.shared.lastManualSkipTime
        heardUpTo = 0
        heardDuration = Double(song.duration)
        currentId = id
        songChangedAt = Date()
        // La que acaba de dejar de sonar pasa a "Ha sonado" (no si es la misma con otra version de audio).
        if let previous = currentSong, RadioBlocklist.key(for: previous) != RadioBlocklist.key(for: song) {
            recentSongs.removeAll { RadioBlocklist.key(for: $0) == RadioBlocklist.key(for: previous) }
            recentSongs.insert(previous, at: 0)
            if recentSongs.count > 5 { recentSongs.removeLast(recentSongs.count - 5) }
        }
        currentSong = song
        RadioDiary.recordPlay(song)
        // Un corte en marcha se acaba si cambia la cancion por tu mano (o si la radio ya la dejo pausada); solo la siguiente que llega sola, mientras la
        // saliente aun se funde, se deja a `runBreak`.
        if breakActive, handingOver {
            // El primer cambio durante el relevo es el que provoca el propio relevo (aunque cambie el titulo o el id por la version de audio); otro distinto es que has saltado.
            if let own = handoverSongId, own != id { cancelBreak(resume: false) } else { handoverSongId = id }
        } else if breakActive, pausedByRadio, id != breakOutId, RadioBlocklist.key(for: song) == breakNextKey,
                  let pausedAt = breakPausedAt, Date().timeIntervalSince(pausedAt) < 3 {
            // La cancion saliente acabo SOLA justo cuando la radio la pausaba (un tiron de la pantalla basta): no es que hayas saltado. La siguiente que ha entrado se
            // pausa en cuanto suena y vuelve a empezar desde 0 cuando acabe la seccion (como cuando la siguiente arranca sola antes de pausar).
            report("corte: la cancion acabo sola al pausarla; la seccion sigue")
            breakPausedId = id
            breakResumesCurrent = true
            ignorePlayUntil = Date().addingTimeInterval(5)
            let controller = PlayerController.shared
            controller.volumeScale = 0
            controller.applyPlayerVolume()
            Task { [weak self] in
                let np = NowPlaying.shared
                var waited = 0
                while waited < 60, np.loadingTrackId != nil || !np.isPlaying {
                    try? await Task.sleep(nanoseconds: 50_000_000)
                    waited += 1
                }
                guard let self, self.breakActive else { return }
                controller.setPaused(true)
            }
        } else if breakActive, pausedByRadio || RadioBlocklist.key(for: song) != breakNextKey {
            cancelBreak(resume: false, reason: "cambio la cancion durante el corte (pausada por la radio: \(pausedByRadio ? "si" : "no"), era la esperada: \(RadioBlocklist.key(for: song) == breakNextKey ? "si" : "no"))")
        }
        // La voz sigue si la que suena ahora es la que esperaba (se compara por titulo y artista: el id puede cambiar a la version de audio).
        if speaking, speakingToKey != RadioBlocklist.key(for: song) { cancelSpeech(reason: "cambio la cancion (suena \"\(song.title)\" y se esperaba otra)") }
        ready = ready.filter { $0.key.hasPrefix(id + ">") }
        // Una cancion saltada no cuenta para el turno de los locutores: lo que tocaba sigue tocando, en la siguiente que dejes sonar.
        if skipped {
            report("salto antes de la mitad: no cuenta para el turno")
        } else {
            transitionCount += 1
        }
        // La mini o la charla que no llego a sonar (la saltaste o no dio tiempo) no se pierde: pasa a esta cancion, y el orden se mantiene.
        var owed: RadioPieceKind?
        if let previousId, let kind = plannedKind[previousId], kind != .section, !settled.contains(previousId) {
            owed = kind
            plannedKind[previousId] = nil
        }
        if !RadioSettings.musicOnly, !breakActive, pendingSection != nil {
            // La seccion que aun no ha sonado ocupa este paso (y el siguiente comentario se sortea desde aqui, para que no salga pegado).
            pendingSection?.carried = true
            plannedKind[id] = RadioPieceKind.section
            played = played.filter { !$0.hasPrefix(id + ">") }
            lastTalkWasCharla = false
            if !skipped { nextTalkAt = transitionCount + randomGap() }
        } else if !RadioSettings.musicOnly, let owed {
            plannedKind[id] = owed
            settled.remove(id)
            played = played.filter { !$0.hasPrefix(id + ">") }
            report("\(owed == .charla ? "charla" : "mini") pendiente: pasa a esta cancion")
            if !skipped { nextTalkAt = transitionCount + randomGap() }
        } else if !RadioSettings.musicOnly, !skipped, pendingSection == nil, transitionCount >= nextTalkAt {
            talkCount += 1
            settled.remove(id)
            nextTalkAt = transitionCount + randomGap()
            // Una seccion cada 3 o 4 comentarios (si estan activadas); entre medias, sobre todo minis y, antes de la seccion, una charla.
            let since = talkCount - lastSectionTalk
            if since >= sectionInterval {
                lastSectionTalk = talkCount
                sectionInterval = Int.random(in: 3...4)
                if RadioSettings.sectionsEnabled, !RadioSettings.enabledSections.isEmpty {
                    plannedKind[id] = RadioPieceKind.section
                    sectionToken += 1
                    pendingSection = PendingSection(token: sectionToken)
                    lastTalkWasCharla = false
                } else {
                    plannedKind[id] = RadioPieceKind.charla
                    lastTalkWasCharla = true
                }
            } else {
                let wantsCharla = (since == sectionInterval - 1 || Int.random(in: 0..<4) == 0) && !lastTalkWasCharla
                plannedKind[id] = wantsCharla ? RadioPieceKind.charla : RadioPieceKind.mini
                lastTalkWasCharla = wantsCharla
            }
        }
        // El bloqueo del paso anterior se quita aqui; el de este (si toca seccion) se pone en `tick` cuando AutoMix esta libre.
        setHold(false)
    }

    private func setHold(_ on: Bool) {
        guard holdsMixFlag != on else { return }
        holdsMixFlag = on
        if on { AutoMixEngine.shared.replan() }
    }

    // MARK: - Comentarios entre canciones

    private func generate(key: String, kind: RadioPieceKind, previous: SongItem, next: SongItem) {
        generating.insert(key)
        let started = Date()
        // El comentario se escribe mientras suena la cancion anterior y se oye al final de ella: la hora que se le da es la de ENTONCES.
        let clock = PlayerController.shared
        let total = clock.duration > 0 ? clock.duration : NowPlaying.shared.duration
        let spoken = started.addingTimeInterval(max(0, total - clock.currentTime))
        Task { [weak self] in
            // La hora y el momento del dia solo se mencionan de vez en cuando (y entonces en la charla y en sus datos a la vez).
            let allowHour = RadioContent.reserveHourSlot()
            let facts = kind == .charla ? RadioDiary.factsBlock(tasteText: self?.tasteText ?? "", at: spoken, includeClock: allowHour) : ""
            // Datos reales opcionales: lo que has escuchado de la siguiente (4 de cada 10 veces) y el tiempo ya bajado (1 de cada 4).
            var extras: [String] = []
            // Lo del historial va con "La radio recuerda": con la memoria apagada no se manda ningun titulo de lo que has escuchado.
            // Con picante o negro, las minis no reciben estos datos (las convertian en un parte del tiempo o en una ficha): solo las charlas, donde dan para una burla.
            let extrasAllowed = kind == .charla || RadioHumor.current == .mild
            // "Por que suena": el motivo REAL de esta cancion (solo en "Sónar FM para ti"; los que salen del historial, solo con "La radio recuerda"). Sale tambien en
            // las minis con picante o negro (es una frase corta, no una ficha); mitad de las charlas y tercio de las minis.
            if let origin = self?.origins[RadioBlocklist.key(for: next)], !origin.history || RadioSettings.memoryEnabled, Int.random(in: 0..<(kind == .charla ? 2 : 3)) == 0 {
                extras.append(origin.text)
            }
            if extras.isEmpty, extrasAllowed, RadioSettings.memoryEnabled, Int.random(in: 0..<10) < 4, let line = await RadioSongFacts.line(for: next) { extras.append(line) }
            if extrasAllowed, Int.random(in: 0..<4) == 0, let weather = RadioWorld.weatherLine() { extras.append(weather) }
            var turns = await RadioContent.piece(kind: kind, previous: previous, next: next, facts: facts, extras: extras, spoken: spoken, allowHour: allowHour)
            var clip: RadioClip?
            if !turns.isEmpty {
                let made = await RadioVoice.attempt(turns)
                clip = made.clip
                // Si la VOZ de Google se niega a decir esa pieza (aunque el texto pasara), se escribe otra en suave para no quedarse en silencio.
                if clip == nil, made.blocked, RadioHumor.current != .mild {
                    PlaybackReport.record("radio: la voz de Google ha bloqueado una pieza con humor \(RadioHumor.name(RadioHumor.current)); se reescribe en suave")
                    turns = await RadioContent.piece(kind: kind, previous: previous, next: next, facts: facts, extras: extras, spoken: spoken, allowHour: allowHour, humor: .mild)
                    if !turns.isEmpty { clip = await RadioVoice.clip(turns) }
                }
            }
            let finalTurns = turns
            // Las charlas ya no vuelven con un grito inventado (informe del 2026-12-06: frases sin sentido); las secciones siguen con su careta fija.
            let entry: RadioClip? = nil
            let golpe: URL? = nil
            guard let self else { return }
            self.generating.remove(key)
            guard self.isActive else { return }
            let name = kind == .mini ? "mini" : "charla"
            let elapsed = String(format: "%.1f", Date().timeIntervalSince(started))
            guard let clip else {
                self.report("\(name): no salio (\(elapsed) s)")
                self.played.insert(key)
                self.settled.insert(String(key.prefix { $0 != ">" }))
                return
            }
            self.noteGeneration(kind, seconds: Date().timeIntervalSince(started))
            // Si ya se cambio de cancion, ese comentario ya no vale.
            guard key.hasPrefix((self.currentId ?? "") + ">") else {
                self.report("\(name): llego con la cancion ya cambiada")
                return
            }
            self.ready[key] = ReadyPiece(kind: kind, clip: clip, entry: entry, outro: nil, section: nil, turns: finalTurns, golpe: golpe)
            if kind == .charla, RadioSettings.memoryEnabled {
                Task {
                    let note = await RadioContent.recallNote(for: finalTurns)
                    RadioDiary.recordNote(note)
                }
            }
            let extraText = extras.isEmpty ? "" : "; datos: " + extras.joined(separator: " ")
            var shoutText = ""
            if kind == .charla { shoutText = entry.map { "; grito: «\($0.label)»" } ?? "; sin grito" }
            self.report("\(name) listo en \(elapsed) s (\(String(format: "%.1f", clip.seconds)) s de voz; gasto de hoy \(String(format: "%.3f", RadioSettings.spentToday)) €)\(extraText)\(shoutText)\(allowHour ? "; con hora" : "")\(kind == .charla || kind == .mini ? "; humor \(RadioHumor.name(RadioHumor.current))" : ""): "
                + finalTurns.map { turn in "\(turn.speaker)\(turn.tone.map { "[\($0)]" } ?? ""): \(turn.text)" }.joined(separator: " / "))
        }
    }

    private func startSpeech(_ piece: ReadyPiece, key: String, expectingKey: String) {
        played.insert(key)
        settled.insert(String(key.prefix { $0 != ">" }))
        speaking = true
        speakingToKey = expectingKey
        report("habla (\(piece.kind == .mini ? "mini" : "charla")\(piece.entry != nil ? ", con grito" : ""))")
        speechTask = Task { [weak self] in
            guard let self else { return }
            await self.duck(to: self.duckLevel, over: 0.6)
            if !Task.isCancelled, let entry = piece.entry { _ = await self.playClipDucked(entry, golpe: piece.golpe) }
            var cutShort = false
            if !Task.isCancelled, self.speaking {
                let began = Date()
                let finished = await self.playClipDucked(piece.clip, turns: piece.turns)
                cutShort = !finished
                self.report(String(format: "voz terminada: %@ a los %.1f s de %.1f s; volumen de la musica %.2f; suena %@", finished ? "entera" : "cortada", Date().timeIntervalSince(began), piece.clip.seconds, PlayerController.shared.volumeScale, NowPlaying.shared.videoId ?? "?"))
            }
            if !Task.isCancelled, self.speaking, let outro = piece.outro { _ = await self.playClipDucked(outro) }
            guard !Task.isCancelled, self.speaking else { return }
            // Con la voz cortada a medias no se espera: la musica vuelve enseguida (en el informe del 2026-12-10 se quedaba bajada varios segundos).
            if !cutShort { try? await Task.sleep(nanoseconds: 700_000_000) }
            await self.duck(to: 1, over: cutShort ? 0.4 : 1.0)
            self.speaking = false
            self.speakingToKey = nil
            self.lastSpeechEndedAt = Date()
        }
    }

    /// Corta la voz que suena (otra cancion, pausa, fin de la radio) y devuelve el volumen.
    private func cancelSpeech(reason: String = "") {
        if speaking, !reason.isEmpty { report("voz cortada: \(reason)") }
        speechTask?.cancel()
        speechTask = nil
        player.stop()
        // El golpe de la entrada de una charla se corta con ella (en un corte de seccion la musiquita la arranca despues).
        if !breakActive { bedPlayer.stop() }
        speaking = false
        speakingToKey = nil
        setHost(nil)
        restoreVolumeNow()
    }

    // MARK: - Secciones y cortes

    /// Prepara una seccion para el paso actual (noticiero, tiempo, anuncios o tendencias, rotando; si una no tiene datos, prueba la siguiente).
    private func generateSection(next: SongItem) {
        guard var pending = pendingSection, !pending.generating else { return }
        // Las secciones apagadas en Ajustes no salen (aunque estuvieran ya en el mazo); si no queda ninguna, este paso va sin seccion.
        let enabled = RadioSettings.enabledSections
        sectionQueue.removeAll { !enabled.contains($0) }
        refillSections()
        guard !sectionQueue.isEmpty else {
            cancelPendingSection("no queda ninguna seccion encendida")
            return
        }
        pending.generating = true
        pending.nextKey = RadioBlocklist.key(for: next)
        pendingSection = pending
        let token = pending.token
        let started = Date()
        // El mazo barajado: la primera es la que tocaba; si no tiene datos o no sale, se prueban las demas por orden.
        let first = sectionQueue.removeFirst()
        let order = [first] + sectionQueue + enabled.filter { $0 != first && !sectionQueue.contains($0) }
        sectionCount += 1
        refillSections(avoiding: first)
        // La pantalla sigue mostrando la que se prepara ahora hasta que sale al aire.
        nextSectionKind = first
        // Lo que suena ahora, por si la seccion de oyentes lo usa de gancho ("acaba de sonar...").
        var playingNow: String?
        let nowPlaying = NowPlaying.shared
        if nowPlaying.queueSongs.indices.contains(nowPlaying.queueIndex), nowPlaying.queueSongs[nowPlaying.queueIndex].videoId != next.videoId {
            let current = nowPlaying.queueSongs[nowPlaying.queueIndex]
            playingNow = "«\(RadioSpeech.title(of: current))»\(RadioSpeech.byArtist(current))"
        }
        let playingText = playingNow
        Task { [weak self] in
            var assets: RadioSectionAssets?
            for kind in order {
                assets = await RadioSections.make(kind: kind, next: next, playing: playingText)
                if assets != nil { break }
            }
            if let made = assets, let self, let index = self.sectionQueue.firstIndex(of: made.kind) {
                // Salio otra distinta de la primera: ya ha salido, no vuelve a salir hasta que se baraje de nuevo.
                self.sectionQueue.remove(at: index)
                self.refillSections(avoiding: made.kind)
                self.nextSectionKind = made.kind
            }
            guard let self else { return }
            // Anulada mientras se preparaba (o ya es otra radio): no vale.
            guard self.isActive, self.pendingSection?.token == token else { return }
            self.pendingSection?.generating = false
            let elapsed = String(format: "%.1f", Date().timeIntervalSince(started))
            guard let assets else {
                self.report("seccion: sin datos o no salio (\(elapsed) s)")
                self.cancelPendingSection("no salio")
                self.advanceNextSection()
                return
            }
            self.noteGeneration(.section, seconds: Date().timeIntervalSince(started))
            // Se guarda aunque la cancion ya sea otra: es la pendiente.
            self.pendingSection?.piece = ReadyPiece(kind: .section, clip: assets.voice, entry: nil, outro: nil, section: assets, turns: assets.turns)
            let text = assets.turns.map { turn in "\(turn.speaker)\(turn.tone.map { "[\($0)]" } ?? ""): \(turn.text)" }.joined(separator: " / ")
            let noteText = assets.note.map { "; nota de voz de \(String(format: "%.0f", $0.seconds)) s" } ?? ""
            let noteLines = assets.noteTurns.isEmpty ? "" : " / NOTA: " + assets.noteTurns.map { "\($0.speaker): \($0.text)" }.joined(separator: " ")
            let reactionLines = assets.reactionTurns.isEmpty ? "" : " / REACCION: " + assets.reactionTurns.map { "\($0.speaker): \($0.text)" }.joined(separator: " ")
            let shoutNote = assets.shout.map { "; grito: «\($0.label)»" } ?? "; sin grito"
            self.report("\(assets.kind.title) lista en \(elapsed) s (\(String(format: "%.1f", assets.voice.seconds)) s de voz\(noteText)\(shoutNote); gasto de hoy \(String(format: "%.3f", RadioSettings.spentToday)) €; humor \(RadioHumor.name(RadioHumor.current))): " + text + noteLines + reactionLines)
        }
    }

    /// La seccion ya ha salido al aire (o no hay datos para ella): la pantalla pasa a la siguiente del mazo.
    private func advanceNextSection() {
        nextSectionKind = sectionQueue.first ?? nextSectionKind
    }

    private func startBreak(_ piece: ReadyPiece, key: String, outId: String, nextKey: String) {
        guard let section = piece.section else {
            played.insert(key)
            return
        }
        played.insert(key)
        cancelSpeech()
        breakActive = true
        pausedByRadio = false
        breakResumesCurrent = false
        breakOutId = outId
        breakNextKey = nextKey
        breakPausedId = nil
        breakPausedAt = nil
        ignorePlayUntil = .distantPast
        handoverTask = nil
        handingOver = false
        handoverSongId = nil
        breakStartedAt = Date()
        let contentSeconds = section.voice.seconds + (section.note?.seconds ?? 0) + (section.reaction?.seconds ?? 0) + (section.shout?.seconds ?? 0) + (section.outro?.seconds ?? 0)
        breakLimit = max(90, contentSeconds + 30 + (section.kind == .medianoche ? 15 : 0))
        report("corte: \(section.kind.title) (\(String(format: "%.0f", section.voice.seconds)) s de voz; musiquita \(section.bed != nil ? "si" : "no"); grito \(section.shout != nil ? "si" : "no"))")
        breakTask = Task { [weak self] in
            await self?.runBreak(section)
        }
    }

    /// El corte, mezclado como lo haria AutoMix. ENTRADA: unos 7 s antes del final la cancion y la musiquita de la seccion se cruzan con curvas de potencia constante (la
    /// cancion baja y la musiquita sube desde su principio; la cancion llega a 0 justo al final, donde se pausa), y cuando la cancion ya casi no se oye entra el grito de la
    /// seccion. Despues habla la seccion con la musiquita de fondo (sube un poco en las pausas). SALIDA: unos 4 s antes de que acabe la voz, la SIGUIENTE cancion empieza
    /// bajita (entra con la misma curva) y la musiquita se desvanece por debajo, asi la ultima frase del locutor cae sobre la intro. Cuando la voz acaba, la cancion sube a su volumen.
    /// La posicion se mira cada 50 ms.
    private func runBreak(_ section: RadioSectionAssets) async {
        let np = NowPlaying.shared
        let controller = PlayerController.shared
        airingSection = section.kind
        advanceNextSection()
        // 1) Fundido cruzado: la musiquita entra desde su principio mientras la cancion baja hasta apagarse justo en su final.
        let total0 = controller.duration > 0 ? controller.duration : np.duration
        // El fundido acaba con 1,5 s de margen antes del final (antes 0,35 s: un tiron de la pantalla y la cancion acababa sola antes de pausarla).
        // La Historia de medianoche entra mas despacio: el cambio de ambiente se nota.
        let cross = min(section.kind == .medianoche ? 11.0 : 7.0, max(2.5, total0 - controller.currentTime - 1.5))
        if let url = section.bed { bedPlayer.start(url: url, volume: 0, loop: true) }
        let started = Date()
        while !Task.isCancelled {
            guard let current = np.videoId else { break }
            if current != breakOutId {
                // La siguiente ya empezo sola: se pausa esa y, al terminar, se vuelve a empezar desde el principio. Si aun esta cargando, se espera (hasta
                // 3 s, con la musica a 0): pausar antes de que suene no hace nada y luego arrancaria sola.
                controller.volumeScale = 0
                controller.applyPlayerVolume()
                bedPlayer.volume = 0.8
                var waited = 0
                while waited < 60, !Task.isCancelled, np.loadingTrackId != nil || !np.isPlaying {
                    try? await Task.sleep(nanoseconds: 50_000_000)
                    waited += 1
                }
                guard !Task.isCancelled else { return }
                controller.setPaused(true)
                pausedByRadio = true
                breakPausedId = np.videoId
                breakPausedAt = Date()
                breakResumesCurrent = true
                break
            }
            let progress = min(1, Date().timeIntervalSince(started) / cross)
            controller.volumeScale = cbrt(max(0, cos(progress * .pi / 2)))  // mpv aplica el volumen al CUBO: asi la ganancia real sigue el coseno
            controller.applyPlayerVolume()
            bedPlayer.volume = Float(sin(progress * .pi / 2)) * 0.9
            let total = controller.duration > 0 ? controller.duration : np.duration
            if progress >= 1 || total - controller.currentTime <= 1.2 {
                controller.setPaused(true)
                pausedByRadio = true
                breakPausedId = np.videoId
                breakPausedAt = Date()
                break
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        // Desde aqui ya se oye: se da por emitida (saltar antes, durante el fundido, no la pierde).
        if !Task.isCancelled { pendingSection = nil }
        // El grito (nuevo cada vez) entra cuando la cancion ya se ha apagado, con la musiquita arriba; en cuanto habla, la musiquita baja bajo la voz.
        if !Task.isCancelled, let shout = section.shout { _ = await playClipOverBed(shout) }
        guard !Task.isCancelled else { return }

        // 2) La seccion, con la musiquita por debajo (sube un poco en las pausas entre frases).
        bedPlayer.fade(to: 0.2, over: 1.0)
        try? await Task.sleep(nanoseconds: 700_000_000)
        if !Task.isCancelled {
            if section.note == nil { scheduleHandover(clipSeconds: section.voice.seconds) }
            _ = await playClipOverBed(section.voice, turns: section.turns)
        }
        if !Task.isCancelled, let note = section.note {
            // La Historia de medianoche: el paso a la historia se nota (un par de segundos solo con la musiquita arriba) y el Narrador va con ella mas baja.
            let story = section.kind == .medianoche
            if story {
                bedPlayer.fade(to: 0.55, over: 0.8)
                try? await Task.sleep(nanoseconds: 2_200_000_000)
            }
            // La nota de voz del oyente (otra voz, sin locutores en pantalla); la siguiente cancion entra por debajo de ella (o de los locutores, si reaccionan despues).
            if section.reaction == nil { scheduleHandover(clipSeconds: note.seconds) }
            _ = await playClipOverBed(note, turns: section.noteTurns, bedScale: story ? 0.7 : 1)
        }
        if !Task.isCancelled, let reaction = section.reaction {
            // La llamada en directo: los locutores reaccionan a lo que ha dicho el oyente.
            scheduleHandover(clipSeconds: reaction.seconds)
            _ = await playClipOverBed(reaction, turns: section.reactionTurns)
        }
        guard !Task.isCancelled else { return }

        // 3) La siguiente cancion ya viene entrando (o se arranca ahora si la voz fue muy corta); se espera a que termine su fundido y sube a su volumen.
        if handoverTask == nil { scheduleHandover(clipSeconds: 0) }
        await handoverTask?.value
        guard !Task.isCancelled else { return }
        breakActive = false
        breakTask = nil
        airingSection = nil
        handoverTask = nil
        await duck(to: 1, over: 1.5)
        report("corte terminado: sigue la musica")
        bedPlayer.fade(to: 0, over: 1.2)
        try? await Task.sleep(nanoseconds: 1_400_000_000)
        bedPlayer.stop()
        handingOver = false
    }

    /// Programa la entrada de la siguiente cancion para unos 4 s antes de que acabe el audio que suena ahora (o ya, si dura menos).
    private func scheduleHandover(clipSeconds: Double) {
        handoverTask?.cancel()
        let lead = min(4.5, clipSeconds * 0.6)
        handoverTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0, clipSeconds - lead) * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            await self.handOver()
        }
    }

    /// Arranca la siguiente cancion (o la vuelve a empezar si ya habia empezado sola) a volumen 0 y la sube con curva de potencia constante hasta el nivel
    /// de "hay voz" mientras la musiquita se apaga por debajo.
    private func handOver() async {
        handingOver = true
        let resumesCurrent = breakResumesCurrent
        report("relevo: la siguiente cancion entra bajo la voz\(resumesCurrent ? " (vuelve a empezar la que ya habia arrancado sola)" : "")")
        pausedByRadio = false
        setHold(false)
        let controller = PlayerController.shared
        controller.volumeScale = 0
        controller.applyPlayerVolume()
        let np = NowPlaying.shared
        if resumesCurrent {
            controller.seek(to: 0)
            controller.setPaused(false)
        } else if np.hasNext {
            np.playNext(byRadio: true)
        } else {
            controller.setPaused(false)
        }
        bedPlayer.fade(to: 0, over: 5.0)
        // El fundido de entrada cuenta desde que la cancion SUENA (cargar puede tardar un par de segundos).
        var waited = 0
        while waited < 100, !Task.isCancelled, np.loadingTrackId != nil || !np.isPlaying {
            try? await Task.sleep(nanoseconds: 50_000_000)
            waited += 1
        }
        let steps = 60
        for step in 1...steps {
            if Task.isCancelled { return }
            controller.volumeScale = duckLevel * cbrt(sin(Double(step) / Double(steps) * .pi / 2))
            controller.applyPlayerVolume()
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    private func playClipOverBed(_ clip: RadioClip, turns: [RadioTurn]? = nil, bedScale: Float = 1) async -> Bool {
        let map = RadioAudio.activity(of: clip.wav)
        let shownTurns = turns ?? clip.turns
        let starts = shownTurns.map { RadioAudio.starts(of: clip, turns: $0) } ?? []
        followerTask?.cancel()
        let follower = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let index = Int(self.player.currentTime / RadioAudio.activityWindow)
                let talking = map.indices.contains(index) ? map[index] : true
                let target: Float = (talking ? 0.13 : 0.45) * bedScale
                if !self.handingOver {
                    let current = self.bedPlayer.volume
                    self.bedPlayer.volume = current + (target - current) * 0.25
                }
                if let shownTurns { self.updateHost(turns: shownTurns, starts: starts, seconds: clip.seconds) }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
        }
        followerTask = follower
        let finished = await playClip(clip)
        follower.cancel()
        if shownTurns != nil { setHost(nil) }
        return finished
    }

    /// Corta un corte (otra cancion, reproducir, 90 s, fin de la radio): para la voz y la musiquita y devuelve el volumen. Con `resume`, si la radio habia
    /// pausado la musica, sigue con la siguiente cancion (o con esta, si era la que ya habia empezado).
    private func cancelBreak(resume: Bool, reason: String = "") {
        guard breakActive else { return }
        let paused = pausedByRadio
        let resumesCurrent = breakResumesCurrent
        breakActive = false
        pausedByRadio = false
        airingSection = nil
        setHost(nil)
        breakTask?.cancel()
        breakTask = nil
        handoverTask?.cancel()
        handoverTask = nil
        handingOver = false
        handoverSongId = nil
        followerTask?.cancel()
        followerTask = nil
        player.stop()
        bedPlayer.stop()
        setHold(false)
        let controller = PlayerController.shared
        controller.volumeScale = 1
        controller.applyPlayerVolume()
        // Solo se reanuda si lo que suena (o esta pausado) sigue siendo lo que la radio dejo pausado: si pusiste otra musica, no se toca.
        if resume, paused, NowPlaying.shared.videoId == breakPausedId {
            if resumesCurrent {
                controller.seek(to: 0)
                controller.setPaused(false)
            } else if NowPlaying.shared.hasNext {
                NowPlaying.shared.playNext(byRadio: true)
            } else {
                controller.setPaused(false)
            }
        }
        report("corte cancelado" + (reason.isEmpty ? "" : ": " + reason))
    }

    // MARK: - Volumen

    /// Baja o sube la musica poco a poco (con el mismo volumen interno que usa el temporizador de sueño).
    private func duck(to target: Double, over seconds: Double) async {
        duckTask?.cancel()
        let task = Task { @MainActor in
            let controller = PlayerController.shared
            let start = controller.volumeScale
            let steps = max(1, Int(seconds / 0.05))
            for index in 1...steps {
                if Task.isCancelled { return }
                controller.volumeScale = start + (target - start) * Double(index) / Double(steps)
                controller.applyPlayerVolume()
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
        }
        duckTask = task
        await task.value
    }

    private func restoreVolumeNow() {
        followerTask?.cancel()
        followerTask = nil
        duckTask?.cancel()
        duckTask = nil
        let controller = PlayerController.shared
        if controller.volumeScale != 1 {
            controller.volumeScale = 1
            controller.applyPlayerVolume()
        }
    }

    // MARK: - Mas canciones

    /// Con 8 canciones o menos por delante se piden mas, SIN tope, con la receta nueva (Gemini elige): una tanda nueva con lo que ya sono y como has reaccionado
    /// (entera, saltada, me gusta). Con la receta de "Para ti" (busquedas y artistas) sigue como antes: con menos de 6 por delante y hasta 3 veces por sesion.
    private func topUpIfNeeded() {
        let np = NowPlaying.shared
        guard !toppingUp, Date() >= topUpRetryAt, let recipe else { return }
        guard np.queueSongs.count - np.queueIndex - 1 <= (recipe.picked ? 8 : 5) else { return }
        if !recipe.picked, topUps >= 3 { return }
        toppingUp = true
        topUps += 1
        let exclude = Set(np.queueSongs.map(\.videoId))
        let excludeKeys = Set(np.queueSongs.map { RadioBlocklist.dedupeKey(for: $0) })
        let queueNames = np.queueSongs.map { "\($0.artists.first?.name ?? "") - \($0.title)" }
        let familiar = self.familiar
        let taste = tasteText
        let epoch = queueEpoch
        Task { [weak self] in
            let built: RadioQueue
            if recipe.picked {
                if let batch = await RadioPlanner.nextBatch(recipe: recipe, taste: taste, queueNames: queueNames) {
                    built = await RadioPlanner.continueQueue(recipe: recipe, songs: batch.songs, artists: batch.artists, exclude: exclude, excludeKeys: excludeKeys)
                } else {
                    built = RadioQueue(songs: [], requests: 0)
                }
            } else {
                built = await RadioPlanner.buildQueue(recipe: recipe, familiar: familiar, exclude: exclude, excludeKeys: excludeKeys, anchors: false)
            }
            guard let self, self.isActive, self.queueEpoch == epoch else { return }
            self.toppingUp = false
            guard !built.songs.isEmpty else {
                self.topUpRetryAt = Date().addingTimeInterval(90)
                self.report("cola: no se pudieron añadir mas canciones (se reintenta en 90 s)")
                return
            }
            self.appendToQueue(built, label: "tanda nueva")
            // Si Gemini dio tan pocas que la cola sigue corta, la siguiente tanda se pide dentro de un rato y no en el acto.
            if np.queueSongs.count - np.queueIndex - 1 <= (recipe.picked ? 8 : 5) { self.topUpRetryAt = Date().addingTimeInterval(90) }
        }
    }

    /// Lo que quedaba por buscar de la tanda de arranque (canciones o artistas de novedades) se busca con la musica ya sonando y se añade al final de la cola.
    private func finishPending(_ built: RadioQueue, recipe: RadioRecipe) {
        guard !built.pendingSongs.isEmpty || !built.pendingArtists.isEmpty else {
            endPreparation()
            return
        }
        let np = NowPlaying.shared
        let exclude = Set(np.queueSongs.map(\.videoId))
        let excludeKeys = Set(np.queueSongs.map { RadioBlocklist.dedupeKey(for: $0) })
        let epoch = queueEpoch
        let token = prepToken
        toppingUp = true
        np.radioPreparing = true
        let listener: (RadioSearchEvent) -> Void = { [weak self] event in
            self?.noteSearch(event, token: token)
        }
        fillTask = Task { [weak self] in
            let more = await RadioPlanner.continueQueue(recipe: recipe, songs: built.pendingSongs, artists: built.pendingArtists, exclude: exclude, excludeKeys: excludeKeys, onEvent: listener)
            guard let self, !Task.isCancelled, self.isActive, self.queueEpoch == epoch else { return }
            self.toppingUp = false
            self.appendToQueue(more, label: "resto de la tanda")
            self.endPreparation()
        }
    }

    private func appendToQueue(_ built: RadioQueue, label: String) {
        let np = NowPlaying.shared
        guard !built.songs.isEmpty else {
            report("cola: no se pudieron añadir mas canciones (\(label))")
            return
        }
        np.queueSongs.append(contentsOf: built.songs)
        np.persistQueueState()
        radioKeys.formUnion(built.songs.map { RadioBlocklist.key(for: $0) })
        for song in built.songs { radioIds.insert(song.videoId) }
        report("cola ampliada (\(label)): +\(built.songs.count) canciones (peticiones a YouTube \(built.requests))")
        let suffix = label == "tanda nueva" ? "-nueva" : (label == "resto de la tanda" ? "-resto" : "")
        for song in built.songs { sources[song.videoId] = (built.sources[song.videoId] ?? "otra") + suffix }
        SonarLog.queue("radio: ampliacion", built.songs) { self.sources[$0.videoId] ?? "" }
        RadioMemory.note(built.songs)
    }
}
