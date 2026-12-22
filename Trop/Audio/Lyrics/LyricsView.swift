//
//  LyricsView.swift
//  Trop
//
//  Created by 686udjie on 16/07/2026.
//

import SwiftUI
import UIKit

struct LyricsView<ProgressSlider: View>: View {
    private let np = NowPlaying.shared
    private let player = PlayerController.shared
    private let store = LyricsStore.shared
    @Environment(SettingsStore.self) private var settings
    @Environment(\.scenePhase) private var scenePhase

    @Binding var showLyrics: Bool
    let pendingRoute: Binding<DetailRoute?>
    @ViewBuilder var progressSlider: () -> ProgressSlider

    @State private var timeline = LyricTimeline([], showsGaps: false)
    /// La posicion (en `timeline.items`) de lo que suena.
    @State private var current: Int?
    @State private var clock = LyricClock()
    @State private var showSongMenu = false
    @State private var romanizedLines: [String?] = []
    /// El usuario esta mirando otra parte de la letra: no se le mueve.
    @State private var isBrowsing = false
    /// Leyendo hacia abajo: fuera la cabecera y los controles.
    @State private var controlsHidden = false
    @State private var dragStartOffset: CGFloat?
    @State private var scrollOffset: CGFloat = 0
    @State private var scrollProxy: ScrollViewProxy?

    /// La linea que suena se queda en el tercio de arriba.
    private let anchor = UnitPoint(x: 0.5, y: 0.3)

    var body: some View {
        VStack(spacing: 0) {
            if !controlsHidden {
                Color.clear.frame(height: 16)
                songInfoRow
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            lyricsBody
                .layoutPriority(1)

            if !controlsHidden {
                playbackControls
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .ignoresSafeArea(edges: .bottom)
        .simultaneousGesture(swipeBackGesture)
        .sheet(isPresented: $showSongMenu) {
            LyricsMenuSheet()
        }
        .task(id: np.videoId) {
            isBrowsing = false
            controlsHidden = false
            current = nil
            clock.reset()
            store.show(np.videoId)
            rebuild()
        }
        .onChange(of: store.document) { _, _ in rebuild() }
        .onChange(of: settings.showIntervalIndicator) { _, _ in rebuild() }
        .onChange(of: settings.romanizeCurrentTrack) { _, _ in
            Task { await rebuildRomanization() }
        }
        .task(id: scenePhase) { await follow() }
        .onAppear { keepScreenOn() }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .onChange(of: np.isPlaying) { _, _ in keepScreenOn() }
        .onChange(of: scenePhase) { _, _ in keepScreenOn() }
        .onChange(of: settings.lyricsKeepScreenOn) { _, _ in keepScreenOn() }
    }

    private func keepScreenOn() {
        UIApplication.shared.isIdleTimerDisabled = settings.lyricsKeepScreenOn && np.isPlaying && scenePhase == .active
    }

    private var swipeBackGesture: some Gesture {
        DragGesture(minimumDistance: 16)
            .onEnded { value in
                let isHorizontal = abs(value.translation.width) > abs(value.translation.height)
                guard value.startLocation.x <= 28,
                      isHorizontal,
                      value.translation.width > 80 else { return }
                withAnimation(.easeInOut(duration: 0.3)) {
                    showLyrics = false
                }
            }
    }

    // MARK: - Lyrics

    private var lyricsBody: some View {
        Group {
            if timeline.lines.isEmpty {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ZStack(alignment: .bottom) {
                    lyricsList
                    if isBrowsing && timeline.synced {
                        resyncButton
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if store.isAligning {
                        aligningBadge
                    }
                }
            }
        }
    }

    private var lyricsList: some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        Color.clear.frame(height: timeline.synced ? geo.size.height * 0.22 : 20)

                        ForEach(timeline.items.indices, id: \.self) { position in
                            row(at: position)
                                .id(position)
                        }

                        credit

                        Color.clear.frame(height: timeline.synced ? geo.size.height * 0.6 : 40)
                    }
                }
                .scrollIndicators(.hidden)
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .black, location: 0.07),
                            .init(color: .black, location: 0.86),
                            .init(color: .clear, location: 1)
                        ],
                        startPoint: .top, endPoint: .bottom
                    )
                )
                .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y }) { _, offset in
                    scrollOffset = offset
                    readingDrag(to: offset)
                }
                .onScrollPhaseChange { _, phase in
                    if phase == .tracking || phase == .interacting {
                        if dragStartOffset == nil { dragStartOffset = scrollOffset }
                        if !isBrowsing {
                            withAnimation(.easeInOut(duration: 0.3)) { isBrowsing = true }
                        }
                    } else {
                        dragStartOffset = nil
                    }
                }
                .onAppear {
                    scrollProxy = proxy
                    scrollToCurrent(animated: false)
                }
            }
        }
    }

    /// Arrastrar hacia arriba (leer lo que viene) esconde los controles; hacia abajo los devuelve.
    private func readingDrag(to offset: CGFloat) {
        guard let start = dragStartOffset else { return }
        if offset - start > 60, !controlsHidden {
            dragStartOffset = offset
            withAnimation(.easeInOut(duration: 0.3)) { controlsHidden = true }
        } else if start - offset > 50, controlsHidden {
            dragStartOffset = offset
            withAnimation(.easeInOut(duration: 0.3)) { controlsHidden = false }
        }
    }

    @ViewBuilder
    private func row(at position: Int) -> some View {
        let distance = current.map { abs(position - $0) } ?? 1
        if timeline.items.indices.contains(position) {
            switch timeline.items[position] {
            case .line(let index):
                lineRow(index: index, active: timeline.synced && position == current, distance: distance)
            case .gap(let start, let end):
                gapRow(start: start, end: end, open: position == current)
            }
        }
    }

    private func lineRow(index: Int, active: Bool, distance: Int) -> some View {
        let line = timeline.lines[index]
        let size = CGFloat(settings.lyricsFontSize)
        let alignment = line.oppositeSide ? opposite(settings.lyricsAlignment) : settings.lyricsAlignment
        let focused = active || isBrowsing || !timeline.synced
        let falloff: [Double] = [1, 0.74, 0.6, 0.48, 0.4, 0.34]
        let blurs: [CGFloat] = [0, 1, 1, 1.7, 2.4]
        let opacity: Double = !timeline.synced ? 0.92 : (active ? 1 : (isBrowsing ? 0.8 : falloff[min(distance, falloff.count - 1)]))
        let edge: UnitPoint = alignment.textAlignment == .leading ? .leading : alignment.textAlignment == .trailing ? .trailing : .center
        let plain = line.words.isEmpty ? line.text : line.words.map(\.text).joined(separator: " ")
        let romanized = settings.romanizeCurrentTrack && romanizedLines.indices.contains(index) ? romanizedLines[index] : nil

        return Button {
            seek(to: line)
        } label: {
            VStack(alignment: alignment.textAlignment.horizontal, spacing: 4) {
                Group {
                    if active && !line.words.isEmpty {
                        SweptLyricText(words: line.words, clock: clock, offset: settings.lyricsOffsetSeconds, playing: np.isPlaying)
                    } else {
                        Text(verbatim: plain.isEmpty ? "\u{266A}" : plain)
                    }
                }
                .font(.system(size: size, weight: .bold))
                .foregroundStyle(.white)

                if !line.backing.isEmpty {
                    Group {
                        if active {
                            SweptLyricText(
                                words: line.backing, clock: clock, offset: settings.lyricsOffsetSeconds,
                                playing: np.isPlaying, glow: false
                            )
                        } else {
                            Text(verbatim: line.backing.map(\.text).joined(separator: " "))
                        }
                    }
                    .font(.system(size: size * 0.68, weight: .bold))
                    .foregroundStyle(.white.opacity(0.72))
                }

                if let romanized, !romanized.isEmpty {
                    Text(romanized)
                        .font(.system(size: max(12, size * 0.5), weight: .medium))
                        .foregroundStyle(.white.opacity(0.65))
                }
            }
            .multilineTextAlignment(alignment.multilineTextAlignment)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: alignment.textAlignment)
            .padding(.horizontal, 24)
            .padding(.vertical, max(6, size * 0.28))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .scaleEffect(focused ? 1 : 0.98, anchor: edge)
        .opacity(opacity)
        .blur(radius: focused ? 0 : blurs[min(distance, blurs.count - 1)])
        .animation(.timingCurve(0.41, 0, 0.12, 0.99, duration: 0.4), value: distance)
        .animation(.easeInOut(duration: 0.3), value: isBrowsing)
    }

    /// Los tres puntos solo ocupan sitio mientras dura el tramo sin voz.
    private func gapRow(start: TimeInterval, end: TimeInterval, open: Bool) -> some View {
        let alignment = settings.lyricsAlignment.textAlignment
        return Group {
            if open {
                LyricGapDots(
                    start: start, end: end, clock: clock, offset: settings.lyricsOffsetSeconds, playing: np.isPlaying,
                    color: settings.playerBackgroundStyle == .solid ? settings.accentColor : .white
                )
                .frame(maxWidth: .infinity, alignment: alignment)
                .padding(.horizontal, 24)
                .padding(.vertical, 18)
                .transition(.opacity.combined(with: .scale(scale: 0.7)))
            } else {
                Color.clear.frame(height: 0)
            }
        }
        .animation(.timingCurve(0.41, 0, 0.12, 0.99, duration: 0.4), value: open)
    }

    private func opposite(_ alignment: LyricsAlignment) -> LyricsAlignment {
        alignment == .right ? .left : .right
    }

    private var credit: some View {
        VStack(spacing: 4) {
            if let provider = store.document?.provider {
                Text("Lyrics from \(provider)")
            }
            if store.document?.alignedOnDevice == true {
                Text("Word timing worked out on this iPhone")
            }
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.white.opacity(0.5))
        .frame(maxWidth: .infinity, alignment: settings.lyricsAlignment.textAlignment)
        .padding(.horizontal, 24)
        .padding(.top, 24)
    }

    private var aligningBadge: some View {
        HStack(spacing: 6) {
            ProgressView()
                .controlSize(.mini)
                .tint(.white)
            Text("Timing the words…")
                .font(.caption2.weight(.semibold))
        }
        .foregroundStyle(.white.opacity(0.85))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Capsule().fill(.black.opacity(0.35)))
        .padding(.trailing, 16)
        .padding(.top, 4)
    }

    // MARK: - Re-sync

    private var resyncButton: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.3)) { isBrowsing = false }
            scrollToCurrent(animated: true)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 14, weight: .semibold))
                Text("Re-sync")
                    .font(.system(size: 14, weight: .semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Capsule().fill(.white.opacity(0.15)))
        }
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .padding(.bottom, controlsHidden ? 40 : 16)
    }

    // MARK: - Following

    private func scrollToCurrent(animated: Bool) {
        guard let current else { return }
        if animated {
            withAnimation(.timingCurve(0.41, 0, 0.12, 0.99, duration: 0.5)) {
                scrollProxy?.scrollTo(current, anchor: anchor)
            }
        } else {
            scrollProxy?.scrollTo(current, anchor: anchor)
        }
    }

    private func seek(to line: LyricLine) {
        guard let start = line.startTime else { return }
        let target = max(0, start - settings.lyricsOffsetSeconds)
        player.seek(to: target)
        np.currentTime = target
        clock.reset()
        withAnimation(.easeInOut(duration: 0.3)) { isBrowsing = false }
    }

    /// Lo que toca ahora. Se adelanta un poco para que la linea este puesta cuando empieza a sonar.
    private func updateCurrent() {
        let position = timeline.current(at: clock.time(at: Date()) + settings.lyricsOffsetSeconds, lead: 0.35)
        guard position != current else { return }
        withAnimation(.timingCurve(0.41, 0, 0.12, 0.99, duration: 0.4)) { current = position }
        if !isBrowsing { scrollToCurrent(animated: true) }
    }

    private func follow() async {
        guard scenePhase == .active else { return }
        store.show(np.videoId)
        while !Task.isCancelled {
            updateCurrent()
            try? await Task.sleep(for: .milliseconds(np.isPlaying ? 60 : 300))
        }
    }

    /// La letra ha cambiado (otra cancion, o ha llegado una mejor de la misma): se rehace sin animar.
    private func rebuild() {
        let lines = store.lines(for: np.videoId)
        timeline = LyricTimeline(lines, showsGaps: settings.showIntervalIndicator)
        current = timeline.current(at: clock.time(at: Date()) + settings.lyricsOffsetSeconds, lead: 0.35)
        if !isBrowsing {
            Task {
                // Las filas nuevas todavia no estan colocadas.
                await Task.yield()
                scrollToCurrent(animated: false)
            }
        }
        Task { await rebuildRomanization() }
    }

    // MARK: - Romanization

    /// Transliterates lines off the main actor when the toggle is on.
    private func rebuildRomanization() async {
        guard settings.romanizeCurrentTrack, !timeline.lines.isEmpty else {
            romanizedLines = []
            return
        }
        let texts = timeline.lines.map(\.text)
        romanizedLines = await Task.detached(priority: .userInitiated) {
            texts.map { LyricsRomanizer.romanize($0) }
        }.value
    }

    // MARK: - Shared Song Info Row

    private var songInfoRow: some View {
        HStack(spacing: 12) {
            // Tocar la foto o el titulo vuelve a la carátula (como en la cola).
            HStack(spacing: 12) {
                if let uiImage = np.thumbnailUIImage {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 64, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                } else {
                    Image(systemName: "music.note")
                        .font(.title2)
                        .foregroundStyle(.white.opacity(0.4))
                        .frame(width: 64, height: 64)
                }

                PlayerTitleBlock(title: np.title, artist: np.displayArtist, videoId: np.videoId)

                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.easeInOut(duration: 0.3)) {
                    showLyrics = false
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Close lyrics")

            if np.queueSongs.indices.contains(np.queueIndex) {
                PlayerOptionsButton(color: .white.opacity(0.6)) {
                    showSongMenu = true
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 12)
    }

    private var playbackControls: some View {
        VStack(spacing: 6) {
            progressSlider()

            PlaybackControlsRow(
                isPlaying: np.isPlaying,
                hasPrevious: np.hasPrevious,
                hasNext: np.hasNext,
                onPrevious: { np.playPrevious() },
                onPlayPause: { player.togglePlayPause() },
                onNext: { AutoMixEngine.shared.skipToNext() },
                showsModes: true
            )
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: np.isPlaying)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 12)
        .padding(.bottom, 20)
    }
}
