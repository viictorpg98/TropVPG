//
//  RadioScreenView.swift
//  Trop
//
//  La pestaña "Radio" (entre Inicio y Biblioteca), con el lenguaje del resto de la app (fondo del sistema, tipografia del sistema, capsulas y tarjetas grises, el color de
//  acento de la app y el rojo de "en el aire") y SIN scroll: todo cabe en una pantalla, con cada pieza a su tamaño natural (nada se estira para rellenar). Los bloques de
//  abajo se recortan solos si el movil es pequeño (ViewThatFits: se quita lo menos importante hasta que cabe).
//
//  Apagada: "Sónar FM para ti", el campo para pedir escribiendo, las sugerencias, tus ultimas peticiones y "Tu programa" (las secciones y "Solo musica" a un toque).
//  En el aire: la pastilla roja, lo que suena y lo que viene luego, los subtitulos (quien habla y lo que dice), "Ha sonado" (las ultimas canciones, con corazon) y
//  "Cambiar ambiente". Fijos encima del mini reproductor, los botones para parar, escribir o pedir por voz. El gasto del dia es un indicador pequeño; los ajustes
//  estan detras del boton de arriba a la derecha.
//

import SwiftUI

/// Las ultimas peticiones a la radio (solo se guardan en el movil; no dependen de "La radio recuerda").
enum RadioRecents {
    private static let key = "radio.recents.v1"
    private static let limit = 8

    static var all: [String] {
        UserDefaults.standard.stringArray(forKey: key) ?? []
    }

    static func add(_ text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        var list = all.filter { $0.caseInsensitiveCompare(clean) != .orderedSame }
        list.insert(String(clean.prefix(60)), at: 0)
        UserDefaults.standard.set(Array(list.prefix(limit)), forKey: key)
    }
}

struct RadioScreenView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(MiniPlayerScrollState.self) private var miniScroll
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var router = AppRouter.shared
    @ObservedObject private var likeStore = LikeStore.shared
    private let radio = RadioSession.shared
    private let np = NowPlaying.shared
    @State private var recents = RadioRecents.all
    @State private var voiceBlocked = RadioVoice.exhaustedForDay
    @State private var showSettings = false
    @State private var showProgram = false
    @State private var visible = false
    @ScaledMetric(relativeTo: .title3) private var subtitleHeight: CGFloat = 96
    @AppStorage(RadioSettings.sectionsKey) private var sectionsOn = true
    @AppStorage(RadioSettings.sectionsOffKey) private var sectionsOff = ""
    @AppStorage(RadioSettings.musicOnlyKey) private var musicOnly = false
    @State private var suggestions: [String] = []
    @State private var showVibeAlert = false
    @State private var vibeText = ""
    @State private var requestText = ""

    /// Las animaciones solo corren con la pestaña a la vista y sin "Reducir movimiento".
    private var animate: Bool { visible && !reduceMotion }

    var body: some View {
        NavigationStack(path: $router.radioPath) {
            ZStack(alignment: .top) {
                background
                VStack(spacing: 12) {
                    header
                    if radio.isActive {
                        nowPlayingRow
                        subtitles
                        activeBottom
                    } else {
                        // Lo que se escribe va fuera del ViewThatFits: si cambiara de variante al salir el teclado, el campo perderia el foco.
                        startBlock
                        idleBottom
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            // Los botones quedan fijos justo encima del mini reproductor (que el sistema NO cuenta como zona segura: de ahi el margen).
            .safeAreaInset(edge: .bottom, spacing: 0) {
                controls
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 20 + miniScroll.insetHeight)
                    .background(Color(.systemBackground).opacity(0.92))
            }
            .toolbar(.hidden, for: .navigationBar)
            .detailRouteDestinations()
            .diagScreen("Radio")
            .onAppear {
                visible = true
                refresh()
                if suggestions.isEmpty { Task { await loadSuggestions() } }
            }
            .onDisappear { visible = false }
            .onChange(of: radio.isActive) { refresh() }
            .onChange(of: radio.isStarting) { refresh() }
            .sheet(isPresented: $showSettings, onDismiss: { refresh() }, content: { RadioQuickSettingsSheet() })
            .sheet(isPresented: $showProgram) { RadioProgramSheet() }
            .alert("What vibe do you want?", isPresented: $showVibeAlert) {
                TextField("For example: chill reggaeton", text: $vibeText)
                Button("Change") {
                    let text = vibeText
                    vibeText = ""
                    changeVibe(text)
                }
                Button("Cancel", role: .cancel) { vibeText = "" }
            }
        }
    }

    // MARK: - Lo de abajo (con el tipo borrado)

    // OJO: estas zonas devuelven AnyView a proposito. Sin borrar el tipo, el tipo de `body` (8 variantes de ViewThatFits con "Tu programa", chips y filas dentro de otros genericos)
    // se anida tanto que Swift desborda la pila al resolver su metadata (EXC_BAD_ACCESS en swift_getTypeByMangledName, informe del 2026-12-19). No quitar los AnyView.

    /// Lo de abajo se recorta solo si no cabe, empezando por lo ultimo: "Tu programa", "Cambiar ambiente", "Ha sonado" y, al final, "A continuacion".
    private var activeBottom: AnyView {
        AnyView(
            ViewThatFits(in: .vertical) {
                activeExtras(next: 3, songs: 3, chips: true, program: true)
                activeExtras(next: 3, songs: 2, chips: true, program: true)
                activeExtras(next: 3, songs: 1, chips: true, program: true)
                activeExtras(next: 3, songs: 0, chips: true, program: true)
                // Antes de quitar "Tu programa" se ve una cancion menos.
                activeExtras(next: 2, songs: 0, chips: true, program: true)
                activeExtras(next: 3, songs: 0, chips: true, program: false)
                activeExtras(next: 3, songs: 0, chips: false, program: false)
                activeExtras(next: 2, songs: 0, chips: false, program: false)
                activeExtras(next: 1, songs: 0, chips: false, program: false)
                activeExtras(next: 0, songs: 0, chips: false, program: false)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        )
    }

    private var idleBottom: AnyView {
        AnyView(
            ViewThatFits(in: .vertical) {
                idleExtras(recentsOn: true, program: true, suggestionCount: 3)
                idleExtras(recentsOn: true, program: true, suggestionCount: 2)
                idleExtras(recentsOn: false, program: true, suggestionCount: 2)
                idleExtras(recentsOn: false, program: false, suggestionCount: 2)
                idleExtras(recentsOn: false, program: false, suggestionCount: 1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        )
    }

    // MARK: - Fondo y cabecera

    /// Con la radio en el aire, el fondo toma el color de la portada que suena (y cambia con cada cancion).
    private var background: some View {
        // En el aire: el color de la portada. Apagada: un degradado morado y rosa de la paleta (antes era un hueco negro).
        let tint = np.videoId == nil ? settings.accentColor : (np.dominantColors.first ?? settings.accentColor)
        return ZStack(alignment: .top) {
            Color(.systemBackground)
            LinearGradient(
                colors: radio.isActive
                    ? [tint.opacity(0.5), tint.opacity(0.16), Color.clear]
                    : [SonarPalette.purple.opacity(0.42), SonarPalette.pink.opacity(0.18), Color.clear],
                startPoint: .top, endPoint: .bottom
            )
            .frame(height: 620)
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.8), value: radio.isActive)
        .animation(.easeInOut(duration: 0.8), value: np.videoId)
    }

    /// En el aire: la pastilla roja con la frecuencia. Apagada: el titulo de siempre. A la derecha, el indicador de gasto y los ajustes.
    private var header: some View {
        HStack(spacing: 10) {
            if radio.isActive {
                HStack(spacing: 6) {
                    OnAirDot(pulsing: animate)
                    Text(verbatim: NSLocalizedString("On the Air", comment: "") + " · " + String(format: "%.1f", radio.frequency))
                        .font(.caption.weight(.bold))
                        .textCase(.uppercase)
                        .foregroundStyle(Color.red)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(Color.red.opacity(0.15)))
            } else {
                Text("Radio")
                    .font(.largeTitle)
                    .fontWeight(.bold)
            }
            Spacer(minLength: 8)
            RadioFuelGauge(spent: RadioSettings.spentToday, cap: RadioSettings.dailyCap, accessibility: usageText)
            Button {
                showSettings = true
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Radio Settings"))
        }
        .padding(.top, 4)
    }

    // MARK: - En el aire

    /// La portada de lo que suena, su titulo y artista, y que viene luego. Si esta en el aire una seccion, su nombre.
    private var nowPlayingRow: some View {
        HStack(spacing: 12) {
            artwork
                .frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                if let kind = radio.airingSection {
                    Label(LocalizedStringKey(kind.displayKey), systemImage: kind.icon)
                        .font(.headline)
                        .lineLimit(1)
                } else {
                    Text(verbatim: np.title.isEmpty ? "—" : np.title)
                        .font(.headline)
                        .lineLimit(1)
                }
                Text(verbatim: nowSubline)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var artwork: some View {
        if let image = np.thumbnailUIImage {
            Image(uiImage: image).resizable().scaledToFill()
        } else {
            Rectangle().fill(Color(.systemGray5))
        }
    }

    /// El artista (la proxima seccion va en "A continuacion", en su sitio).
    private var nowSubline: String {
        radio.airingSection == nil && !np.artist.isEmpty ? np.artist : "Sónar FM"
    }

    /// Los subtitulos: quien habla (o la seccion) y lo que dice, grande y con altura fija para que lo de abajo no se mueva con cada frase. Sin voz, la ultima frase
    /// (atenuada), la peticion en curso o el estado de la radio.
    private var subtitles: AnyView {
        AnyView(Group {
            if subtitlesWaiting { waitingSubtitles } else { liveSubtitles }
        })
    }

    /// Nadie ha hablado aun (ni hay seccion en el aire): una linea corta, sin reservar la altura de los subtitulos.
    private var subtitlesWaiting: Bool {
        radio.speakingText.isEmpty && radio.lastText.isEmpty && radio.airingSection == nil
    }

    private var waitingSubtitles: some View {
        VStack(alignment: .leading, spacing: 2) {
            if musicOnly || RadioSettings.musicOnly {
                Text(verbatim: captionText)
                    .font(.title3.weight(.medium))
                    .foregroundStyle(.secondary)
            } else {
                Text("The hosts will be on in a moment.")
                    .font(.title3.weight(.medium))
                    .foregroundStyle(.secondary)
                if !radio.currentSummary.isEmpty {
                    Text(verbatim: String(format: NSLocalizedString("Request: %@", comment: ""), radio.currentSummary))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 2)
    }

    private var liveSubtitles: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !bubbleLabel.isEmpty {
                HStack(spacing: 6) {
                    if radio.speakingHost == nil, let kind = radio.airingSection {
                        Image(systemName: kind.icon)
                    }
                    Text(verbatim: bubbleLabel)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(radio.speakingHost != nil ? settings.accentColor : Color.secondary)
            }
            Text(verbatim: captionText)
                .font(.title3.weight(.medium))
                .foregroundStyle(!radio.speakingText.isEmpty ? Color.primary : Color.secondary)
                .multilineTextAlignment(.leading)
                .lineLimit(4)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
                .animation(.easeInOut(duration: 0.25), value: captionText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: subtitleHeight + 20, alignment: .topLeading)
        .padding(.top, 2)
    }

    private var bubbleLabel: String {
        if let host = radio.speakingHost { return hostTitle(host) }
        if let kind = radio.airingSection { return NSLocalizedString(kind.displayKey, comment: "") }
        if radio.isActive, !radio.lastText.isEmpty, let host = radio.lastHost { return hostTitle(host) }
        return ""
    }

    private func hostTitle(_ host: String) -> String {
        host == "Chuleta" ? "La Chuleta" : (host == "Pitirre" ? "El Pitirre" : (host == "Narrador" ? "El Narrador" : (host == "Aviso" ? "Letra pequeña" : host)))
    }

    private var captionText: String {
        if !radio.speakingText.isEmpty { return radio.speakingText }
        if radio.isActive, !radio.lastText.isEmpty { return radio.lastText }
        if radio.isActive, !radio.currentSummary.isEmpty {
            return String(format: NSLocalizedString("Request: %@", comment: ""), radio.currentSummary)
        }
        return statusText
    }

    /// Las proximas canciones de la cola de la radio (las que aun no han sonado).
    private var upcoming: [SongItem] {
        guard np.queueSongs.indices.contains(np.queueIndex) else { return [] }
        return Array(np.queueSongs.dropFirst(np.queueIndex + 1).prefix(3))
    }

    /// Lo que se recorta si no cabe: lo que viene, lo que ha sonado, los chips para cambiar de ambiente y "Tu programa".
    private func activeExtras(next: Int, songs: Int, chips: Bool, program: Bool) -> AnyView {
        AnyView(VStack(alignment: .leading, spacing: 12) {
            let coming = Array(upcoming.prefix(next))
            let section = radio.sectionForecast
            if !coming.isEmpty || section != nil {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        sectionLabel("Up Next")
                        // Con la musica ya puesta, la cola se sigue completando: por donde va.
                        if let progress = radio.preparation, progress.searched > 0 {
                            Text(verbatim: "· " + searchingText(progress))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    // La seccion va detras de las canciones que faltan para ella; si cae mas alla de las que se ven, al final con la cuenta.
                    if let section, section.songs == 0 { sectionRow(section) }
                    ForEach(Array(coming.enumerated()), id: \.offset) { index, song in
                        upcomingRow(song)
                        if let section, section.songs == index + 1 { sectionRow(section) }
                    }
                    if let section, section.songs > coming.count { sectionRow(section) }
                }
            }
            let played = Array(radio.recentSongs.prefix(songs))
            if !played.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    sectionLabel("Just Played")
                    ForEach(Array(played.enumerated()), id: \.offset) { _, song in
                        playedRow(song)
                    }
                }
            }
            if chips {
                VStack(alignment: .leading, spacing: 8) {
                    sectionLabel("Change Vibe")
                    vibeChips
                }
            }
            if program { programCard() }
        }
        .frame(maxWidth: .infinity, alignment: .leading))
    }

    private func sectionLabel(_ key: LocalizedStringKey) -> some View {
        Text(key)
            .font(.footnote)
            .foregroundStyle(.secondary)
    }

    /// La seccion que viene, en su sitio entre las canciones (con el tipo borrado, como el resto de las zonas de abajo).
    private func sectionRow(_ section: RadioSectionForecast) -> AnyView {
        AnyView(HStack(spacing: 10) {
            Image(systemName: section.kind.icon)
                .font(.body.weight(.semibold))
                .foregroundStyle(SonarPalette.pink)
                .frame(width: 28, height: 36)
            VStack(alignment: .leading, spacing: 1) {
                Text(LocalizedStringKey(section.kind.displayKey))
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(verbatim: sectionWhen(section))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .frame(height: 44)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(SonarPalette.pink.opacity(0.14)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(SonarPalette.pink, lineWidth: 1))
        .accessibilityElement(children: .combine))
    }

    private func sectionWhen(_ section: RadioSectionForecast) -> String {
        if section.songs == 0 { return NSLocalizedString("Section · after this song", comment: "") }
        if section.songs == 1 { return NSLocalizedString("Section · after the next song", comment: "") }
        let format = section.exact ? "Section · after %d songs" : "Section · after about %d songs"
        return String(format: NSLocalizedString(format, comment: ""), section.songs)
    }

    /// La portada pequeña con el titulo y el artista de una cancion.
    private func songLine(_ song: SongItem) -> some View {
        HStack(spacing: 10) {
            AsyncImageView(url: AudioCounterpartStore.shared.thumbnailURL(for: song))
                .frame(width: 36, height: 36)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: song.title)
                    .font(.subheadline)
                    .lineLimit(1)
                Text(verbatim: song.artistNamesDisplay)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    /// Una cancion que viene, con el boton para que no salga en la radio.
    private func upcomingRow(_ song: SongItem) -> some View {
        HStack(spacing: 10) {
            songLine(song)
            Spacer(minLength: 8)
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                radio.notThisOne(song)
            } label: {
                Image(systemName: "minus.circle")
                    .font(.title3)
                    .foregroundStyle(Color.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Not on the Radio"))
        }
        .frame(height: 44)
    }

    /// Una cancion que ya ha sonado en esta emision, con el corazon para guardarla.
    private func playedRow(_ song: SongItem) -> some View {
        let liked = likeStore.isLiked(videoId: song.videoId)
        return HStack(spacing: 10) {
            songLine(song)
            Spacer(minLength: 8)
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                Task { await likeStore.toggle(song: song) }
            } label: {
                Image(systemName: liked ? "heart.fill" : "heart")
                    .font(.title3)
                    .foregroundStyle(liked ? settings.accentColor : Color.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Like"))
        }
        .frame(height: 44)
    }

    /// Cambiar de ambiente sin parar la radio: otro al azar, las sugerencias y "Solo musica".
    private var vibeChips: AnyView {
        AnyView(ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(NSLocalizedString("Another Vibe", comment: ""), icon: "shuffle") { anotherVibe() }
                ForEach(suggestions.prefix(3), id: \.self) { text in
                    recentChip(text)
                }
                musicOnlyChip
            }
        })
    }

    private func anotherVibe() {
        let current = radio.currentSummary
        let options = suggestions.isEmpty ? RadioPlanner.suggestions(artists: []) : suggestions
        changeVibe(options.filter { $0 != current }.randomElement() ?? options.randomElement())
    }

    // MARK: - Botones y peticiones

    private var controls: some View {
        HStack(spacing: 12) {
            Button(action: tap) { mainLabel }
                .buttonStyle(.plain)
                .disabled(radio.isStarting && !radio.isActive)
            if radio.isActive {
                Button {
                    showVibeAlert = true
                } label: {
                    Image(systemName: "keyboard")
                        .font(.title3)
                        .frame(width: 52, height: 52)
                        .background(Circle().fill(Color(.systemGray5)))
                        .foregroundStyle(Color.primary)
                }
                .buttonStyle(.plain)
                .disabled(radio.isStarting)
                .accessibilityLabel(Text("Type a Vibe…"))
                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    changeVibe(nil)
                } label: {
                    Image(systemName: "mic.fill")
                        .font(.title3)
                        .frame(width: 52, height: 52)
                        .background(Circle().fill(Color.red.opacity(0.15)))
                        .foregroundStyle(Color.red)
                }
                .buttonStyle(.plain)
                .disabled(radio.isStarting)
                .accessibilityLabel(Text("New Request"))
            }
        }
        .opacity(radio.isStarting ? 0.6 : 1)
    }

    /// Parar: capsula gris con el cuadrado rojo. Pedir musica por voz (radio apagada): capsula gris con el microfono (el boton de acento es "Sónar FM para ti").
    private var mainLabel: some View {
        HStack(spacing: 10) {
            if radio.isActive {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(Color.red)
                    .frame(width: 11, height: 11)
            } else {
                Image(systemName: "mic.fill")
                    .foregroundStyle(settings.accentColor)
            }
            Text(LocalizedStringKey(radio.isActive ? "Stop the Radio" : "Ask for Music"))
                .font(.headline)
        }
        .frame(maxWidth: .infinity, minHeight: 52)
        .background(Capsule().fill(Color(.systemGray5)))
        .foregroundColor(.primary)
    }

    // MARK: - Apagada

    /// Radio apagada: "Sónar FM para ti" de un toque y el campo para pedir escribiendo (fijos; no cambian de variante).
    private var startBlock: AnyView {
        AnyView(VStack(alignment: .leading, spacing: 10) {
            Button {
                guard !radio.isStarting else { return }
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                Task { await radio.beginForYou() }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles")
                    Text("Sónar FM for You")
                        .font(.headline)
                }
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(
                    Capsule().fill(LinearGradient(
                        colors: [SonarPalette.purple, SonarPalette.pink, SonarPalette.coral],
                        startPoint: .leading, endPoint: .trailing
                    ))
                )
                .foregroundColor(.white)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(radio.isStarting)
            .opacity(radio.isStarting ? 0.6 : 1)
            // Pedir escribiendo: lo que se escriba arranca la radio igual que si se dijera.
            HStack(spacing: 8) {
                Image(systemName: "keyboard")
                    .foregroundStyle(.secondary)
                TextField("Type what you want to hear…", text: $requestText)
                    .submitLabel(.send)
                    .onSubmit { sendTypedRequest() }
                Button { sendTypedRequest() } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title2)
                        .foregroundStyle(requestText.trimmingCharacters(in: .whitespaces).isEmpty ? Color.secondary : settings.accentColor)
                }
                .buttonStyle(.plain)
                .disabled(requestText.trimmingCharacters(in: .whitespaces).isEmpty || radio.isStarting)
                .accessibilityLabel(Text("Ask for Music"))
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .background(Capsule().fill(Color(.systemGray5)))
            .opacity(radio.isStarting ? 0.6 : 1)
            if showsStatus {
                Text(verbatim: statusText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            foundSoFar
        }
        .frame(maxWidth: .infinity, alignment: .leading))
    }

    /// Mientras se prepara: las ultimas canciones que se han encontrado (van apareciendo).
    private var foundSoFar: AnyView {
        guard radio.isStarting, let found = radio.preparation?.found, !found.isEmpty else { return AnyView(EmptyView()) }
        return AnyView(VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(found.suffix(3).enumerated()), id: \.offset) { _, name in
                Label {
                    Text(verbatim: name).lineLimit(1)
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(SonarPalette.pink)
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
        })
    }

    private func searchingText(_ progress: RadioPreparation) -> String {
        String(format: NSLocalizedString("Searching %1$d of %2$d", comment: ""), min(progress.searched, progress.total), progress.total)
    }

    /// Solo se escribe una linea de estado cuando pasa algo (preparando, sin configurar o sin voz); si no, no ocupa sitio.
    private var showsStatus: Bool {
        radio.isStarting || voiceBlocked || !RadioSettings.isConfigured
    }

    /// Lo que se recorta si no cabe: las sugerencias (3, 2 o 1), las peticiones recientes y "Tu programa".
    private func idleExtras(recentsOn: Bool, program: Bool, suggestionCount: Int) -> AnyView {
        AnyView(VStack(alignment: .leading, spacing: 12) {
            let ideas = Array(suggestions.prefix(suggestionCount))
            if !ideas.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    sectionLabel("Suggestions")
                    ForEach(ideas, id: \.self) { text in
                        suggestionRow(text)
                    }
                }
            }
            if recentsOn, !recents.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    sectionLabel("Recent Requests")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(recents, id: \.self) { text in
                                recentChip(text)
                            }
                        }
                    }
                }
            }
            if program { programCard() }
        }
        .frame(maxWidth: .infinity, alignment: .leading))
    }

    private func suggestionRow(_ text: String) -> some View {
        Button {
            startOrChange(text)
        } label: {
            HStack(spacing: 10) {
                IconTile(symbol: "sparkles", color: SonarPalette.color(for: text), size: 28)
                Text(verbatim: text)
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 48)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(SonarPalette.color(for: text).opacity(0.16)))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(radio.isStarting)
    }

    /// "Tu programa": como va la radio (completa, sin secciones o solo musica) y la lista de secciones, con lo que es cada una.
    private func programCard() -> AnyView {
        let full = !musicOnly && sectionsOn
        let total = RadioSectionKind.allCases.count
        let on = RadioSectionKind.allCases.filter { sectionIsOn($0) }.count
        return AnyView(VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Your Program")
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 4)
                modeButton("Full", on: full) {
                    musicOnly = false
                    sectionsOn = true
                }
                modeButton("No Sections", on: !musicOnly && !sectionsOn) {
                    musicOnly = false
                    sectionsOn = false
                }
                modeButton("Music Only", on: musicOnly) { musicOnly = true }
            }
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                showProgram = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "list.bullet")
                        .foregroundStyle(SonarPalette.pink)
                    Text("Choose Sections")
                        .foregroundStyle(Color.primary)
                    Spacer(minLength: 4)
                    Text(verbatim: full ? String(format: NSLocalizedString("%1$d of %2$d on", comment: ""), on, total) : NSLocalizedString("Sections Off", comment: ""))
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 10)
                .frame(minHeight: 38)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.08)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(SonarPalette.slate.opacity(0.16))))
    }

    private func modeButton(_ title: LocalizedStringKey, on: Bool, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundColor(on ? Color.white : Color.secondary)
                .padding(.horizontal, 9)
                .frame(height: 30)
                .background(Capsule().fill(on ? SonarPalette.pink : Color.primary.opacity(0.08)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// "Solo musica" entre los chips de cambiar de ambiente: encendido va relleno y con marca; apagado, a rayas.
    private var musicOnlyChip: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            musicOnly.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: musicOnly ? "checkmark" : "speaker.slash")
                    .font(.footnote.weight(.bold))
                Text("Music Only")
                    .lineLimit(1)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundColor(musicOnly ? Color.white : Color.secondary)
            .padding(.horizontal, 14)
            .frame(minHeight: 38)
            .background(Capsule().fill(musicOnly ? SonarPalette.pink : Color.clear))
            .overlay {
                if !musicOnly {
                    Capsule().strokeBorder(Color.secondary.opacity(0.6), style: StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(musicOnly ? .isSelected : [])
    }

    private func sectionIsOn(_ kind: RadioSectionKind) -> Bool {
        !RadioSettings.disabledSections(from: sectionsOff).contains(kind.name)
    }

    // MARK: - Chips

    /// Una capsula pulsable con su color (sale del texto); "on" la pinta de color pleno y apagada es una pastilla tintada.
    private func chip(_ title: String, icon: String? = nil, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon)
                        .font(.footnote)
                }
                Text(verbatim: title)
                    .lineLimit(1)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundColor(on ? Color.white : Color.primary)
            .padding(.horizontal, 14)
            .frame(minHeight: 38)
            .background(Capsule().fill(on ? SonarPalette.color(for: title) : SonarPalette.color(for: title).opacity(0.22)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func recentChip(_ text: String) -> some View {
        chip(text) { startOrChange(text) }
            .disabled(radio.isStarting)
    }

    private func startOrChange(_ text: String) {
        guard !radio.isStarting else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if radio.isActive {
            changeVibe(text)
        } else {
            Task { await radio.begin(request: text) }
        }
    }

    private func sendTypedRequest() {
        let text = requestText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !radio.isStarting, !radio.isActive else { return }
        requestText = ""
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        Task { await radio.begin(request: text) }
    }

    /// Cambia el ambiente con la radio en el aire (sin pararla): `nil` = por voz.
    private func changeVibe(_ text: String?) {
        guard radio.isActive, !radio.isStarting else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        Task { await radio.changeVibe(text) }
    }

    private func loadSuggestions() async {
        let taste = await RadioPlanner.taste()
        suggestions = RadioPlanner.suggestions(artists: taste.artists)
    }

    // MARK: - Textos

    private func refresh() {
        recents = RadioRecents.all
        voiceBlocked = RadioVoice.exhaustedForDay
    }

    private var statusText: String {
        if radio.isStarting {
            guard let progress = radio.preparation else { return NSLocalizedString("Getting the radio ready…", comment: "") }
            if progress.total == 0 || progress.searched == 0 { return NSLocalizedString("Choosing songs…", comment: "") }
            return searchingText(progress)
        }
        if voiceBlocked {
            return NSLocalizedString("Voice limit reached: music only until the daily reset (9:00 in Spain).", comment: "")
        }
        if radio.isActive { return NSLocalizedString("On the Air", comment: "") + " · Sónar FM" }
        if !RadioSettings.isConfigured { return NSLocalizedString("Set up the radio in Settings > Radio.", comment: "") }
        return NSLocalizedString("Tell the hosts what you feel like hearing.", comment: "")
    }

    /// El gasto completo, para VoiceOver (a la vista solo hay un indicador pequeño).
    private var usageText: String {
        let voice = String(format: NSLocalizedString("Voice requests today: %d", comment: ""), RadioSettings.voiceRequestsToday)
        let cap = RadioSettings.dailyCap
        let spent = String(format: "%.3f €", RadioSettings.spentToday)
        let limit = cap > 0 ? String(format: "%.2f €", cap) : NSLocalizedString("No limit", comment: "")
        return voice + " · " + String(format: NSLocalizedString("Estimated spend today: %@", comment: ""), spent + " / " + limit)
    }

    private func tap() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        if radio.isActive {
            radio.stop(reason: "boton")
            PlaybackNotice.shared.show(NSLocalizedString("Radio stopped.", comment: ""), style: .radio)
            return
        }
        guard !radio.isStarting else { return }
        Task { await radio.begin() }
    }
}

// MARK: - Piezas de la pantalla

/// El punto que late cuando hay animaciones.
struct OnAirDot: View {
    let pulsing: Bool
    var color: Color = .red

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 12.0, paused: !pulsing)) { timeline in
            let pulse = pulsing ? 0.5 + 0.5 * sin(timeline.date.timeIntervalSinceReferenceDate * 4) : 1
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
                .opacity(pulsing ? 0.45 + 0.55 * pulse : 1)
        }
        .accessibilityHidden(true)
    }
}

/// El indicador de gasto: lo gastado hoy frente al tope diario (rojo al acercarse al tope). Sin tope, solo el gasto.
struct RadioFuelGauge: View {
    let spent: Double
    let cap: Double
    let accessibility: String

    private var fraction: Double { cap > 0 ? min(1, max(0, spent / cap)) : 0 }

    private var label: String {
        cap > 0 ? String(format: "%.2f / %.2f €", spent, cap) : String(format: "%.2f €", spent)
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            Text(verbatim: label)
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            if cap > 0 {
                Capsule()
                    .fill(Color.primary.opacity(0.15))
                    .frame(width: 62, height: 4)
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(fraction > 0.85 ? Color.red : Color.primary.opacity(0.8))
                            .frame(width: 62 * fraction, height: 4)
                    }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: accessibility))
    }
}
