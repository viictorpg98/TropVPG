//
//  SleepSession.swift
//  Trop
//
//  "Sesion de dormir": se enciende SOLO con el interruptor grande del chip Dormir o al elegir una cancion dentro de ese chip. Mientras esta en marcha:
//  - Cada cancion que lleva 30 s sonando se marca como "de dormir" (SleepFilter): deja de salir en Inicio, historial, "Para ti", widgets y radios, y solo
//    se ve en la pantalla Dormir (y en la busqueda y las listas). Se marca por cancion, nunca por artista.
//  - Lo que suena NO enseña nada: ni Top 100, ni historial, ni notas de gustos, ni saltos, ni se apunta en tu cuenta de YouTube Music.
//  - Excepcion: una cancion con "me gusta", o que ya oias de dia (2 veces o mas entre las 6:00 y las 23:00), no se marca (esa vez simplemente no cuenta).
//    Tampoco se marca una que dijiste "no es de dormir".
//  Las excepciones se miran por titulo y artista (cualquier subida de la cancion), no solo por esa subida.
//  Se acaba sola a los 30 min sin sonar nada (lo que pasa cuando el temporizador te para la musica) o a las 10 h; tambien se apaga a mano.
//  Va sin Timer: cuando la musica para, la app queda suspendida y un Timer no dispararia; la caducidad se calcula al preguntar.
//

import Combine
import Foundation

final class SleepSession: ObservableObject, @unchecked Sendable {
    static let shared = SleepSession()

    private static let startedKey = "sleepSession.startedAt.v1"
    private static let lastStartKey = "sleepSession.lastStart.v1"
    private static let activityKey = "sleepSession.lastActivity.v1"
    private static let idleLimit: TimeInterval = 30 * 60
    private static let maxLength: TimeInterval = 10 * 3600

    private let lock = NSLock()
    private var startedAt: Double
    private var lastActivity: Double
    private var lastPersisted: Double = 0
    /// El interruptor esta vaciando el reproductor antes de encenderla (solo se toca en el hilo principal).
    @Published var isStarting = false

    private init() {
        let defaults = UserDefaults.standard
        startedAt = defaults.double(forKey: Self.startedKey)
        lastActivity = defaults.double(forKey: Self.activityKey)
    }

    /// Cuando empezo la ultima sesion, aunque ya se haya acabado (0 si nunca).
    static var lastStart: Double { UserDefaults.standard.double(forKey: lastStartKey) }

    /// ¿Hay una sesion en marcha? Si ya caduco, la cierra.
    var isActive: Bool {
        let now = Date().timeIntervalSince1970
        lock.lock()
        let result = Self.activeLocked(startedAt: startedAt, lastActivity: lastActivity, now: now)
        var expired = false
        if !result, startedAt > 0 {
            startedAt = 0
            expired = true
        }
        lock.unlock()
        if expired {
            UserDefaults.standard.set(0.0, forKey: Self.startedKey)
            PlaybackReport.record("dormir: la sesion de dormir se cierra sola (30 min sin sonar o 10 h)")
            notifyChange()
        }
        return result
    }

    private static func activeLocked(startedAt: Double, lastActivity: Double, now: Double) -> Bool {
        startedAt > 0 && now - startedAt < maxLength && now - lastActivity < idleLimit
    }

    func start() {
        let now = Date().timeIntervalSince1970
        lock.lock()
        startedAt = now
        lastActivity = now
        lastPersisted = now
        lock.unlock()
        let defaults = UserDefaults.standard
        defaults.set(now, forKey: Self.startedKey)
        defaults.set(now, forKey: Self.lastStartKey)
        defaults.set(now, forKey: Self.activityKey)
        PlaybackReport.record("dormir: empieza la sesion de dormir")
        notifyChange()
    }

    // MARK: - Encendido desde el chip

    private var chipOpen = false

    /// El chip Dormir del Inicio esta abierto: lo que se elija desde ahi enciende la sesion.
    var sleepChipOpen: Bool {
        get { lock.lock(); defer { lock.unlock() }; return chipOpen }
        set { lock.lock(); chipOpen = newValue; lock.unlock() }
    }

    private var tapped: (id: String, at: Double)?

    /// Cancion que se acaba de elegir dentro del chip Dormir: al empezar a sonar enciende la sesion.
    /// No se enciende en el momento del toque: la anterior todavia se esta contando y se marcaria como de dormir.
    /// Quien llama mira `sleepChipOpen` en el momento del toque: si se bloquea el movil justo despues, el chip ya se ha quitado.
    func noteTap(videoId: String) {
        lock.lock()
        tapped = (videoId, Date().timeIntervalSince1970)
        lock.unlock()
    }

    /// `videoId` se toco en el chip Dormir y todavia no ha empezado a sonar (no la consume).
    func isTapPending(videoId: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return tapped?.id == videoId
    }

    /// Cierto (una sola vez) si `videoId` es la cancion recien tocada en el chip Dormir.
    func consumeTap(videoId: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let tap = tapped, tap.id == videoId else { return false }
        tapped = nil
        return Date().timeIntervalSince1970 - tap.at < 120
    }

    /// Se ha elegido una cancion en el chip Dormir: enciende la sesion si no lo estaba.
    func startFromChip() {
        guard !isActive else { return }
        start()
        PlaybackReport.record("dormir: se enciende al elegir una cancion en el chip Dormir")
        Task { @MainActor in
            PlaybackNotice.shared.show(NSLocalizedString("Sleep session on. Good night!", comment: ""), style: .sleep)
        }
    }

    func stop() {
        lock.lock()
        let wasActive = startedAt > 0
        startedAt = 0
        lock.unlock()
        UserDefaults.standard.set(0.0, forKey: Self.startedKey)
        if wasActive {
            PlaybackReport.record("dormir: se acaba la sesion de dormir (a mano)")
        }
        notifyChange()
    }

    /// Hay musica sonando: la sesion sigue viva. No revive una caducada. Se guarda en disco como mucho una vez por minuto.
    func touch() {
        let now = Date().timeIntervalSince1970
        lock.lock()
        let active = Self.activeLocked(startedAt: startedAt, lastActivity: lastActivity, now: now)
        if active {
            lastActivity = now
        }
        let persist = active && now - lastPersisted >= 60
        if persist { lastPersisted = now }
        lock.unlock()
        if persist { UserDefaults.standard.set(now, forKey: Self.activityKey) }
    }

    private func notifyChange() {
        DispatchQueue.main.async { [self] in objectWillChange.send() }
    }

    // MARK: - Marcar

    /// Una cancion elegida en el chip, o que lleva 30 s sonando en la sesion: se marca como de dormir salvo las excepciones.
    func markIfFits(_ song: SongItem) async {
        let id = song.videoId
        guard !id.isEmpty, isActive else { return }
        if SleepFilter.shared.isMarked(id) {
            // Para la luna de la mañana: las ya marcadas no tienen fecha nueva (las que se marquen ahora entran por ella).
            await SleepReview.noteHeard(id)
            return
        }
        if SleepFilter.shared.isAllowed(id) {
            PlaybackReport.record("dormir: «\(song.title)» no se marca (dijiste que no es de dormir)")
            return
        }
        // Las otras subidas de la misma cancion. Con palabras de dormir en el titulo no: «X (Slowed)» es otra cosa que «X».
        var ids = [id]
        var liked = false
        let artist = song.artists.first?.name ?? ""
        if !artist.isEmpty, SleepFilter.keywordLevel(title: song.title, artist: artist) == .none {
            let key = SleepSuspicion.songKey(title: song.title, artist: artist)
            let rows = (try? await DatabaseService.shared.songKeyRows()) ?? []
            for row in rows where row.id != id && SleepSuspicion.songKey(title: row.title, artist: row.artist) == key {
                ids.append(row.id)
                if row.liked { liked = true }
            }
        }
        let allIds = ids
        let likedNow = await MainActor.run { allIds.contains { LikeStore.shared.isLiked(videoId: $0) } }
        if liked || likedNow {
            PlaybackReport.record("dormir: «\(song.title)» no se marca (tiene me gusta)")
            return
        }
        var daytime = 0
        for other in allIds {
            daytime += (try? await DatabaseService.shared.daytimeEventCount(songId: other)) ?? 0
        }
        if daytime >= 2 {
            PlaybackReport.record("dormir: «\(song.title)» no se marca (la oyes de dia: \(daytime) veces)")
            return
        }
        SleepFilter.shared.mark(song)
        PlaybackReport.record("dormir: marcada «\(song.title)» de \(song.artistNamesDisplay)")
    }

    /// Lo mismo, a partir del id (la cancion se busca en la cola que suena).
    func markPlaying(videoId: String) async {
        let song: SongItem? = await MainActor.run { NowPlaying.shared.queueSongs.first(where: { $0.videoId == videoId }) }
        guard let song else { return }
        await markIfFits(song)
    }
}
