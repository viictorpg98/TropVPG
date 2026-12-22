//
//  SettingsStore.swift
//  Trop
//
//  Created by 686udjie on 20/08/2026.
//

import SwiftUI

protocol SettingsOption: CaseIterable, Hashable, Identifiable, RawRepresentable where RawValue == String {
    var displayName: String { get }
}

/// Espacio maximo de las canciones oidas que se guardan.
enum HeardSongsLimit: String, CaseIterable, Identifiable, SettingsOption {
    case mb250
    case mb500
    case gb1
    case gb2

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .mb250: return "250 MB"
        case .mb500: return "500 MB"
        case .gb1: return "1 GB"
        case .gb2: return "2 GB"
        }
    }

    var bytes: Int {
        switch self {
        case .mb250: return 250 * 1024 * 1024
        case .mb500: return 500 * 1024 * 1024
        case .gb1: return 1024 * 1024 * 1024
        case .gb2: return 2 * 1024 * 1024 * 1024
        }
    }
}

enum ThemeMode: String, CaseIterable, Identifiable, SettingsOption {
    case system
    case light
    case dark

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
}

enum PlayerBackgroundStyle: String, CaseIterable, Identifiable, SettingsOption {
    case dynamic
    case solid

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .dynamic: return "Album Art"
        case .solid: return "Solid"
        }
    }
}

/// En que punto de la cancion que suena acaba la mezcla de AutoMix.
enum AutoMixTiming: String, CaseIterable, Identifiable, SettingsOption {
    case early
    case balanced
    case late

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .early: return "Early"
        case .balanced: return "Balanced"
        case .late: return "Late"
        }
    }

    /// Lo mas que puede quedar de musica despues de que acabe la mezcla (ms).
    var maxEarlyMs: Int64 {
        switch self {
        case .early: return 30_000
        case .balanced: return 15_000
        case .late: return 0
        }
    }
}

enum LyricsAlignment: String, CaseIterable, Identifiable, SettingsOption {
    case left
    case center
    case right

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .left: return "Left"
        case .center: return "Center"
        case .right: return "Right"
        }
    }

    var iconName: String {
        switch self {
        case .left: return "text.alignleft"
        case .center: return "text.aligncenter"
        case .right: return "text.alignright"
        }
    }

    var textAlignment: Alignment {
        switch self {
        case .left: return .leading
        case .center: return .center
        case .right: return .trailing
        }
    }

    var multilineTextAlignment: TextAlignment {
        switch self {
        case .left: return .leading
        case .center: return .center
        case .right: return .trailing
        }
    }
}

extension AudioQuality: SettingsOption {
    public var displayName: String {
        switch self {
        case .auto: return "Auto"
        case .high: return "High"
        case .medium: return "Medium"
        case .low: return "Low"
        }
    }
}

extension DownloadQuality: SettingsOption {
    public var displayName: String {
        switch self {
        case .auto: return "Auto"
        case .high: return "High (128–192 kbps)"
        case .standard: return "Standard (64–96 kbps)"
        }
    }
}

struct AccentPreset: Identifiable, Hashable {
    let name: String
    let color: Color

    var id: String { name }

    /// The pre-baked alternate app icon matching this accent, or nil when
    /// the accent equals the default.
    var alternateIconName: String? {
        nil
    }

    static let all: [AccentPreset] = [
        AccentPreset(name: "Red", color: Color(red: 0.91, green: 0.22, blue: 0.22)),
        AccentPreset(name: "Blue", color: Color(red: 0, green: 0.48, blue: 1)),
        AccentPreset(name: "Orange", color: Color(red: 0.95, green: 0.45, blue: 0.13)),
        AccentPreset(name: "Amber", color: Color(red: 0.98, green: 0.70, blue: 0.15)),
        AccentPreset(name: "Green", color: Color(red: 0.18, green: 0.72, blue: 0.32)),
        AccentPreset(name: "Teal", color: Color(red: 0.12, green: 0.65, blue: 0.60)),
        AccentPreset(name: "Cyan", color: Color(red: 0.15, green: 0.70, blue: 0.90)),
        AccentPreset(name: "Purple", color: Color(red: 0.60, green: 0.35, blue: 0.90)),
        AccentPreset(name: "Pink", color: Color(red: 0.94, green: 0.35, blue: 0.66)),
        AccentPreset(name: "Indigo", color: Color(red: 0.33, green: 0.40, blue: 0.95)),
        AccentPreset(name: "Lime", color: Color(red: 0.55, green: 0.75, blue: 0.20)),
        AccentPreset(name: "Brown", color: Color(red: 0.62, green: 0.43, blue: 0.30))
    ]
}

@Observable
final class SettingsStore {
    static let shared = SettingsStore()

    // MARK: - Appearance

    var themeMode: ThemeMode {
        didSet { Self.defaults.set(themeMode.rawValue, forKey: Keys.themeMode) }
    }

    /// El color de acento elegido en Ajustes.
    var presetAccent: Color = AccentPreset.all[0].color

    /// Sin acento de color: blanco en el tema oscuro y negro en el claro.
    var neutralAccent: Bool {
        didSet { Self.defaults.set(neutralAccent, forKey: Keys.neutralAccent) }
    }

    /// El acento que usa toda la app: el elegido en Ajustes o, con el acento neutro, el color primario del tema.
    var accentColor: Color {
        neutralAccent ? Color.primary : presetAccent
    }

    /// El color de los interruptores encendidos: el acento, o un gris con el acento neutro (blanco sobre blanco no se ve).
    var toggleTint: Color {
        neutralAccent ? Color(uiColor: .systemGray) : accentColor
    }

    /// El color de lo que va encima de algo relleno con el acento (texto o icono): blanco, o el inverso con el acento neutro.
    var accentOnColor: Color {
        neutralAccent ? Color(uiColor: .systemBackground) : Color.white
    }

    var accentName: String {
        didSet {
            Self.defaults.set(accentName, forKey: Keys.accentName)
            presetAccent = AccentPreset.all.first { $0.name == accentName }?.color ?? AccentPreset.all[0].color
        }
    }

    var playerBackgroundStyle: PlayerBackgroundStyle {
        didSet { Self.defaults.set(playerBackgroundStyle.rawValue, forKey: Keys.playerBackgroundStyle) }
    }

    var preferredColorScheme: ColorScheme? {
        switch themeMode {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    var defaultTab: Int {
        didSet { Self.defaults.set(defaultTab, forKey: Keys.defaultTab) }
    }

    // MARK: - Lyrics appearance

    var lyricsFontSize: Double {
        didSet { Self.defaults.set(lyricsFontSize, forKey: Keys.lyricsFontSize) }
    }

    var lyricsAlignment: LyricsAlignment {
        didSet { Self.defaults.set(lyricsAlignment.rawValue, forKey: Keys.lyricsAlignment) }
    }

    /// Shifts lyric timing by this many seconds (positive = later, negative = earlier).
    var lyricsOffsetSeconds: Double {
        didSet { Self.defaults.set(lyricsOffsetSeconds, forKey: Keys.lyricsOffsetSeconds) }
    }

    /// La pantalla no se apaga mientras se ve la letra y suena la cancion.
    var lyricsKeepScreenOn: Bool {
        didSet { Self.defaults.set(lyricsKeepScreenOn, forKey: Keys.lyricsKeepScreenOn) }
    }

    /// Si ninguna fuente da los tiempos de cada palabra, se calculan en el telefono escuchando la cancion.
    var lyricsAlignOnDevice: Bool {
        didSet { Self.defaults.set(lyricsAlignOnDevice, forKey: Keys.lyricsAlignOnDevice) }
    }

    /// Shows a progress ring during long instrumental gaps in synced lyrics.
    var showIntervalIndicator: Bool {
        didSet { Self.defaults.set(showIntervalIndicator, forKey: Keys.showIntervalIndicator) }
    }

    /// Displays romanized lyrics for Japanese/Korean/Cyrillic lines when available.
    var romanizeCurrentTrack: Bool {
        didSet { Self.defaults.set(romanizeCurrentTrack, forKey: Keys.romanizeCurrentTrack) }
    }

    // MARK: - Playback

    var equalizerEnabled: Bool {
        didSet { Self.defaults.set(equalizerEnabled, forKey: Keys.equalizerEnabled) }
    }

    /// The id of the selected preset, or "custom" when the user edited bands manually.
    var equalizerPresetID: String {
        didSet { Self.defaults.set(equalizerPresetID, forKey: Keys.equalizerPresetID) }
    }

    /// Current band gains in dB, one per `equalizerFrequencies`.
    var equalizerGains: [Double] {
        didSet { Self.defaults.set(equalizerGains, forKey: Keys.equalizerGains) }
    }

    var audioQuality: AudioQuality {
        didSet { Self.defaults.set(audioQuality.rawValue, forKey: Keys.audioQuality) }
    }

    var audioNormalization: Bool {
        didSet { Self.defaults.set(audioNormalization, forKey: Keys.audioNormalization) }
    }

    var gaplessPlayback: Bool {
        didSet { Self.defaults.set(gaplessPlayback, forKey: Keys.gaplessPlayback) }
    }

    /// Mezcla las canciones descargadas una con otra como un DJ (solapadas y con el tempo igualado).
    var autoMixEnabled: Bool {
        didSet { Self.defaults.set(autoMixEnabled, forKey: Keys.autoMixEnabled) }
    }

    /// "Siguiente" pasa a la siguiente cancion con una mezcla lo antes posible (como un DJ); un segundo toque salta de golpe. Solo con AutoMix encendido.
    var mixOnSkip: Bool {
        didSet { Self.defaults.set(mixOnSkip, forKey: Keys.mixOnSkip) }
    }

    /// Cuando acaba la mezcla respecto al final de la musica de la cancion que suena.
    var autoMixTiming: AutoMixTiming {
        didSet { Self.defaults.set(autoMixTiming.rawValue, forKey: Keys.autoMixTiming) }
    }

    /// AutoMix aprende de las valoraciones de las mezclas (duracion y tempo) y las ajusta a lo que te gusta.
    var autoMixLearns: Bool {
        didSet { Self.defaults.set(autoMixLearns, forKey: Keys.autoMixLearns) }
    }

    /// Un solo interruptor para los "extras" que gastan datos: carátulas animadas, video por adelantado y AutoMix con canciones
    /// en streaming. Apagado (por defecto): solo con Wi-Fi.
    var extrasUseMobileData: Bool {
        didSet {
            Self.defaults.set(extrasUseMobileData, forKey: Keys.extrasUseMobileData)
            autoMixUsesMobileData = extrasUseMobileData
            videoPreloadUsesMobileData = extrasUseMobileData
            animatedArtworkUsesMobileData = extrasUseMobileData
        }
    }

    /// Carátulas oficiales y animadas cuando la cancion las tiene (junta "carátulas de alta calidad" y "carátulas animadas").
    var richCovers: Bool {
        didSet {
            Self.defaults.set(richCovers, forKey: Keys.richCovers)
            animatedArtworkEnabled = richCovers
            preferAppleCovers = richCovers
        }
    }

    /// Guardar el historial (busquedas y reproducciones) en el dispositivo.
    var saveHistory: Bool {
        didSet {
            Self.defaults.set(saveHistory, forKey: Keys.saveHistory)
            trackSearchHistory = saveHistory
            trackPlayHistory = saveHistory
        }
    }

    /// Sincronizar la biblioteca de la cuenta (artistas, listas, albumes, podcasts y canciones que te gustan).
    var syncLibrary: Bool {
        didSet {
            Self.defaults.set(syncLibrary, forKey: Keys.syncLibrary)
            syncArtists = syncLibrary
            syncPlaylists = syncLibrary
            syncAlbums = syncLibrary
            syncPodcasts = syncLibrary
            syncSongs = syncLibrary
        }
    }

    /// Mezclar tambien canciones en streaming con datos moviles (por defecto solo con Wi-Fi: hay que bajar su audio extra).
    var autoMixUsesMobileData: Bool {
        didSet { Self.defaults.set(autoMixUsesMobileData, forKey: Keys.autoMixUsesMobileData) }
    }

    /// Reproductor grande con la carátula de lado a lado y el fondo del color de la carátula (como Apple Music).
    /// Video en bucle detras de la caratula del reproductor (Apple Music / TIDAL), cuando la cancion lo tiene.
    /// Sustituir la caratula por la de alta calidad de Apple Music / TIDAL cuando se encuentra la misma cancion (sobre todo
    /// videoclips y remixes, cuya miniatura de YouTube es un fotograma).
    var preferAppleCovers: Bool {
        didSet { Self.defaults.set(preferAppleCovers, forKey: Keys.preferAppleCovers) }
    }

    /// Barra de progreso con la forma de onda de la cancion (y la marca de donde empezara la proxima mezcla).
    var waveformProgressBar: Bool {
        didSet { Self.defaults.set(waveformProgressBar, forKey: Keys.waveformProgressBar) }
    }

    /// Fondo del reproductor grande en movimiento (se apaga solo con el modo de bajo consumo).
    var liveBackground: Bool {
        didSet { Self.defaults.set(liveBackground, forKey: Keys.liveBackground) }
    }

    /// Dejar el video del videoclip listo detras de la caratula mientras el reproductor grande esta abierto, para que pasar a
    /// video sea instantaneo. Descarga el video aunque no se vea.
    var videoPreloadEnabled: Bool {
        didSet { Self.defaults.set(videoPreloadEnabled, forKey: Keys.videoPreloadEnabled) }
    }

    /// Hacerlo tambien con datos moviles.
    var videoPreloadUsesMobileData: Bool {
        didSet { Self.defaults.set(videoPreloadUsesMobileData, forKey: Keys.videoPreloadUsesMobileData) }
    }

    var animatedArtworkEnabled: Bool {
        didSet { Self.defaults.set(animatedArtworkEnabled, forKey: Keys.animatedArtworkEnabled) }
    }

    /// Buscar y bajar esos videos tambien con datos moviles (por defecto solo con Wi-Fi).
    var animatedArtworkUsesMobileData: Bool {
        didSet { Self.defaults.set(animatedArtworkUsesMobileData, forKey: Keys.animatedArtworkUsesMobileData) }
    }

    var fullWidthArtwork: Bool {
        didSet { Self.defaults.set(fullWidthArtwork, forKey: Keys.fullWidthArtwork) }
    }

    var autoplaySimilar: Bool {
        didSet { Self.defaults.set(autoplaySimilar, forKey: Keys.autoplaySimilar) }
    }

    /// Aleatorio inteligente: lo escuchado hace poco va al final y no suenan seguidas dos canciones del mismo artista.
    var smartShuffle: Bool {
        didSet { Self.defaults.set(smartShuffle, forKey: Keys.smartShuffle) }
    }

    /// Registro detallado de la sesion (pantallas, red, tirones, CPU, memoria, bateria) para el informe. Gasta algo de bateria.
    var detailedLog: Bool {
        didSet {
            Self.defaults.set(detailedLog, forKey: Keys.detailedLog)
            DiagLog.isEnabled = detailedLog
            Task { @MainActor in
                if detailedLog { DiagLog.shared.start() } else { DiagLog.shared.stop() }
            }
        }
    }

    var persistQueue: Bool {
        didSet { Self.defaults.set(persistQueue, forKey: Keys.persistQueue) }
    }

    var lastRadioStyle: RadioStyle {
        didSet { Self.defaults.set(lastRadioStyle.rawValue, forKey: Keys.lastRadioStyle) }
    }

    var lastRadioLimit: Int {
        didSet { Self.defaults.set(lastRadioLimit, forKey: Keys.lastRadioLimit) }
    }

    var lastRadioAllowExplicit: Bool {
        didSet { Self.defaults.set(lastRadioAllowExplicit, forKey: Keys.lastRadioAllowExplicit) }
    }

    var playerVolume: Double {
        didSet { Self.defaults.set(playerVolume, forKey: Keys.playerVolume) }
    }

    var artworkSwipeNavigation: Bool {
        didSet { Self.defaults.set(artworkSwipeNavigation, forKey: Keys.artworkSwipeNavigation) }
    }

    // MARK: - Content

    var hideExplicit: Bool {
        didSet { Self.defaults.set(hideExplicit, forKey: Keys.hideExplicit) }
    }

    var showQuickPicks: Bool {
        didSet { Self.defaults.set(showQuickPicks, forKey: Keys.showQuickPicks) }
    }

    var topListsLength: Int {
        didSet { Self.defaults.set(topListsLength, forKey: Keys.topListsLength) }
    }

    var contentCountry: String {
        didSet {
            Self.defaults.set(contentCountry, forKey: Keys.contentCountry)
            Task { await InnerTubeClient.tropShared.syncTropLocale() }
        }
    }

    // MARK: - Lyrics providers

    var disabledLyricsProviders: Set<String> {
        didSet { Self.defaults.set(disabledLyricsProviders.sorted(), forKey: Keys.disabledLyricsProviders) }
    }

    // MARK: - Privacy

    var trackSearchHistory: Bool {
        didSet { Self.defaults.set(trackSearchHistory, forKey: Keys.trackSearchHistory) }
    }

    var trackPlayHistory: Bool {
        didSet { Self.defaults.set(trackPlayHistory, forKey: Keys.trackPlayHistory) }
    }

    // MARK: - Downloads & storage

    var downloadQuality: DownloadQuality {
        didSet { Self.defaults.set(downloadQuality.rawValue, forKey: Keys.downloadQuality) }
    }

    var wifiOnlyDownloads: Bool {
        didSet { Self.defaults.set(wifiOnlyDownloads, forKey: Keys.wifiOnlyDownloads) }
    }

    var autoDownloadOnLike: Bool {
        didSet { Self.defaults.set(autoDownloadOnLike, forKey: Keys.autoDownloadOnLike) }
    }

    var autoDownloadNewEpisodes: Bool {
        didSet { Self.defaults.set(autoDownloadNewEpisodes, forKey: Keys.autoDownloadNewEpisodes) }
    }

    /// Mantener descargadas unas canciones de la mezcla para "Pon mi musica" (solo con Wi-Fi).
    var offlineMixEnabled: Bool {
        didSet { Self.defaults.set(offlineMixEnabled, forKey: Keys.offlineMixEnabled) }
    }

    var offlineMixSize: Int {
        didSet { Self.defaults.set(offlineMixSize, forKey: Keys.offlineMixSize) }
    }

    /// Con poco espacio, borrar las descargas que llevan meses sin escucharse.
    var smartCleanupEnabled: Bool {
        didSet { Self.defaults.set(smartCleanupEnabled, forKey: Keys.smartCleanupEnabled) }
    }

    /// Si ningun cliente de YouTube da audio, probar SABR (el protocolo de la web) antes de rendirse.
    var sabrLastResort: Bool {
        didSet { Self.defaults.set(sabrLastResort, forKey: Keys.sabrLastResort) }
    }

    /// El analisis de AutoMix corrige con un modelo de pulsos el tempo cuando ha tomado otro.
    var beatModelEnabled: Bool {
        didSet { Self.defaults.set(beatModelEnabled, forKey: Keys.beatModelEnabled) }
    }

    /// Conserva en el movil las canciones que AutoMix ya baja para mezclar, y el reproductor suena desde ellas.
    var keepHeardSongs: Bool {
        didSet { Self.defaults.set(keepHeardSongs, forKey: Keys.keepHeardSongs) }
    }

    var heardSongsLimit: HeardSongsLimit {
        didSet { Self.defaults.set(heardSongsLimit.rawValue, forKey: Keys.heardSongsLimit) }
    }

    // MARK: - Sync

    var syncArtists: Bool {
        didSet { Self.defaults.set(syncArtists, forKey: Keys.syncArtists) }
    }

    var syncPlaylists: Bool {
        didSet { Self.defaults.set(syncPlaylists, forKey: Keys.syncPlaylists) }
    }

    var syncAlbums: Bool {
        didSet { Self.defaults.set(syncAlbums, forKey: Keys.syncAlbums) }
    }

    var syncPodcasts: Bool {
        didSet { Self.defaults.set(syncPodcasts, forKey: Keys.syncPodcasts) }
    }

    var syncSongs: Bool {
        didSet { Self.defaults.set(syncSongs, forKey: Keys.syncSongs) }
    }

    // MARK: - Spotify Canvas

    var canvasEnabled: Bool {
        didSet { Self.defaults.set(canvasEnabled, forKey: Keys.canvasEnabled) }
    }

    var canvasOverCellular: Bool {
        didSet { Self.defaults.set(canvasOverCellular, forKey: Keys.canvasOverCellular) }
    }

    // MARK: - Keys

    private enum Keys {
        static let themeMode = "settings.themeMode"
        static let accentName = "settings.accentName"
        static let playerBackgroundStyle = "settings.playerBackgroundStyle"
        static let defaultTab = "settings.defaultTab"
        // Con "2": la letra paso a ser grande y a la izquierda, y lo guardado antes era para la pantalla de antes.
        static let lyricsFontSize = "settings.lyricsFontSize2"
        static let lyricsAlignment = "settings.lyricsAlignment2"
        static let lyricsKeepScreenOn = "settings.lyricsKeepScreenOn"
        static let lyricsAlignOnDevice = "settings.lyricsAlignOnDevice"
        static let lyricsOffsetSeconds = "settings.lyricsOffsetSeconds"
        static let showIntervalIndicator = "settings.showIntervalIndicator"
        static let romanizeCurrentTrack = "settings.romanizeCurrentTrack"
        static let equalizerEnabled = "settings.equalizerEnabled"
        static let equalizerPresetID = "settings.equalizerPresetID"
        static let equalizerGains = "settings.equalizerGains"
        static let audioQuality = "settings.audioQuality"
        static let audioNormalization = "settings.audioNormalization"
        static let gaplessPlayback = "settings.gaplessPlayback"
        static let autoMixEnabled = "settings.autoMixEnabled"
        static let mixOnSkip = "settings.mixOnSkip"
        static let autoMixUsesMobileData = "settings.autoMixUsesMobileData"
        static let autoMixLearns = "settings.autoMixLearns"
        static let autoMixTiming = "settings.autoMixTiming"
        static let neutralAccent = "settings.neutralAccent"
        static let extrasUseMobileData = "settings.extrasUseMobileData"
        static let richCovers = "settings.richCovers"
        static let saveHistory = "settings.saveHistory"
        static let syncLibrary = "settings.syncLibrary"
        static let fullWidthArtwork = "settings.fullWidthArtwork"
        static let animatedArtworkEnabled = "settings.animatedArtworkEnabled"
        static let preferAppleCovers = "settings.preferAppleCovers"
        static let waveformProgressBar = "settings.waveformProgressBar"
        static let liveBackground = "settings.liveBackground"
        static let videoPreloadEnabled = "settings.videoPreloadEnabled"
        static let videoPreloadUsesMobileData = "settings.videoPreloadUsesMobileData"
        static let animatedArtworkUsesMobileData = "settings.animatedArtworkUsesMobileData"
        static let autoplaySimilar = "settings.autoplaySimilar"
        static let smartShuffle = "settings.smartShuffle"
        static let detailedLog = "settings.detailedLog"
        static let persistQueue = "settings.persistQueue"
        static let lastRadioStyle = "settings.lastRadioStyle"
        static let lastRadioLimit = "settings.lastRadioLimit"
        static let lastRadioAllowExplicit = "settings.lastRadioAllowExplicit"
        static let playerVolume = "settings.playerVolume"
        static let artworkSwipeNavigation = "settings.artworkSwipeNavigation"
        static let hideExplicit = "settings.hideExplicit"
        static let showQuickPicks = "settings.showQuickPicks"
        static let topListsLength = "settings.topListsLength"
        static let contentCountry = "settings.contentCountry"
        static let disabledLyricsProviders = "settings.disabledLyricsProviders"
        static let trackSearchHistory = "settings.trackSearchHistory"
        static let trackPlayHistory = "settings.trackPlayHistory"
        static let downloadQuality = "settings.downloadQuality"
        static let wifiOnlyDownloads = "settings.wifiOnlyDownloads"
        static let autoDownloadOnLike = "settings.autoDownloadOnLike"
        static let autoDownloadNewEpisodes = "settings.autoDownloadNewEpisodes"
        static let offlineMixEnabled = "settings.offlineMixEnabled"
        static let offlineMixSize = "settings.offlineMixSize"
        static let smartCleanupEnabled = "settings.smartCleanupEnabled"
        static let keepHeardSongs = "settings.keepHeardSongs"
        static let beatModelEnabled = "settings.beatModelEnabled"
        static let sabrLastResort = "settings.sabrLastResort"
        static let heardSongsLimit = "settings.heardSongsLimit"
        static let syncArtists = "settings.syncArtists"
        static let syncPlaylists = "settings.syncPlaylists"
        static let syncAlbums = "settings.syncAlbums"
        static let syncPodcasts = "settings.syncPodcasts"
        static let syncSongs = "settings.syncSongs"
        static let canvasEnabled = "settings.canvasEnabled"
        static let canvasOverCellular = "settings.canvasOverCellular"
    }

    private static let defaults: UserDefaults = .standard

    private static func load<T>(_ key: String, default defaultValue: T) -> T {
        defaults.object(forKey: key) as? T ?? defaultValue
    }

    private static func loadString(_ key: String, default defaultValue: String) -> String {
        defaults.string(forKey: key) ?? defaultValue
    }

    private static func loadEnum<E: RawRepresentable>(_ key: String, default defaultValue: E) -> E where E.RawValue == String {
        E(rawValue: defaults.string(forKey: key) ?? "") ?? defaultValue
    }

    private init() {
        let d = Self.defaults
        themeMode = Self.loadEnum(Keys.themeMode, default: .system)
        presetAccent = AccentPreset.all
            .first { $0.name == (d.string(forKey: Keys.accentName) ?? AccentPreset.all[0].name) }?
            .color ?? AccentPreset.all[0].color
        neutralAccent = Self.load(Keys.neutralAccent, default: false)
        accentName = d.string(forKey: Keys.accentName) ?? AccentPreset.all[0].name
        playerBackgroundStyle = .dynamic
        // Migrated when Explore took index 2 (was Search): stored 2 → 3.
        defaultTab = 0
        lyricsFontSize = Self.load(Keys.lyricsFontSize, default: 32)
        lyricsAlignment = Self.loadEnum(Keys.lyricsAlignment, default: .left)
        lyricsKeepScreenOn = Self.load(Keys.lyricsKeepScreenOn, default: true)
        lyricsAlignOnDevice = Self.load(Keys.lyricsAlignOnDevice, default: true)
        lyricsOffsetSeconds = Self.load(Keys.lyricsOffsetSeconds, default: 0)
        showIntervalIndicator = Self.load(Keys.showIntervalIndicator, default: true)
        romanizeCurrentTrack = Self.load(Keys.romanizeCurrentTrack, default: true)
        equalizerEnabled = Self.load(Keys.equalizerEnabled, default: false)
        equalizerPresetID = Self.loadString(Keys.equalizerPresetID, default: "flat")
        if let saved = d.array(forKey: Keys.equalizerGains) as? [Double], saved.count == equalizerFrequencies.count {
            equalizerGains = saved
        } else {
            equalizerGains = EqualizerPresets.all.first?.gains ?? Array(repeating: 0, count: equalizerFrequencies.count)
        }
        audioQuality = Self.loadEnum(Keys.audioQuality, default: .auto)
        audioNormalization = false
        gaplessPlayback = true
        autoMixEnabled = Self.load(Keys.autoMixEnabled, default: false)
        mixOnSkip = Self.load(Keys.mixOnSkip, default: false)
        let extrasMobile = Self.load(Keys.extrasUseMobileData, default: false)
        extrasUseMobileData = extrasMobile
        autoMixUsesMobileData = extrasMobile
        autoMixLearns = Self.load(Keys.autoMixLearns, default: true)
        autoMixTiming = Self.loadEnum(Keys.autoMixTiming, default: .balanced)
        fullWidthArtwork = true
        let covers = Self.load(Keys.richCovers, default: true)
        richCovers = covers
        animatedArtworkEnabled = covers
        preferAppleCovers = covers
        waveformProgressBar = true
        liveBackground = true
        videoPreloadEnabled = true
        videoPreloadUsesMobileData = extrasMobile
        animatedArtworkUsesMobileData = extrasMobile
        autoplaySimilar = Self.load(Keys.autoplaySimilar, default: true)
        smartShuffle = Self.load(Keys.smartShuffle, default: true)
        let detailed = Self.load(Keys.detailedLog, default: true)
        detailedLog = detailed
        DiagLog.isEnabled = detailed
        persistQueue = true
        lastRadioStyle = Self.loadEnum(Keys.lastRadioStyle, default: .similar)
        lastRadioLimit = Self.load(Keys.lastRadioLimit, default: 25)
        lastRadioAllowExplicit = Self.load(Keys.lastRadioAllowExplicit, default: true)
        playerVolume = Self.load(Keys.playerVolume, default: 1)
        artworkSwipeNavigation = true
        hideExplicit = Self.load(Keys.hideExplicit, default: false)
        showQuickPicks = true
        topListsLength = 20
        contentCountry = Self.loadString(Keys.contentCountry, default: Locale.current.region?.identifier ?? "US")
        disabledLyricsProviders = Set(d.stringArray(forKey: Keys.disabledLyricsProviders) ?? [])
        let history = Self.load(Keys.saveHistory, default: Self.load(Keys.trackPlayHistory, default: true))
        saveHistory = history
        trackSearchHistory = history
        trackPlayHistory = history
        downloadQuality = Self.loadEnum(Keys.downloadQuality, default: .auto)
        wifiOnlyDownloads = Self.load(Keys.wifiOnlyDownloads, default: false)
        autoDownloadOnLike = Self.load(Keys.autoDownloadOnLike, default: false)
        autoDownloadNewEpisodes = Self.load(Keys.autoDownloadNewEpisodes, default: false)
        offlineMixEnabled = Self.load(Keys.offlineMixEnabled, default: true)
        offlineMixSize = Self.load(Keys.offlineMixSize, default: 30)
        smartCleanupEnabled = Self.load(Keys.smartCleanupEnabled, default: true)
        keepHeardSongs = Self.load(Keys.keepHeardSongs, default: true)
        beatModelEnabled = Self.load(Keys.beatModelEnabled, default: true)
        sabrLastResort = Self.load(Keys.sabrLastResort, default: true)
        heardSongsLimit = HeardSongsLimit(rawValue: Self.load(Keys.heardSongsLimit, default: HeardSongsLimit.mb500.rawValue)) ?? .mb500
        let sync = Self.load(Keys.syncLibrary, default: true)
        syncLibrary = sync
        syncArtists = sync
        syncPlaylists = sync
        syncAlbums = sync
        syncPodcasts = sync
        syncSongs = sync
        canvasEnabled = Self.load(Keys.canvasEnabled, default: false)
        canvasOverCellular = Self.load(Keys.canvasOverCellular, default: false)
    }
}

// MARK: - Environment Key

private struct SettingsStoreKey: EnvironmentKey {
    static let defaultValue: SettingsStore = .shared
}

extension EnvironmentValues {
    var settingsStore: SettingsStore {
        get { self[SettingsStoreKey.self] }
        set { self[SettingsStoreKey.self] = newValue }
    }
}
