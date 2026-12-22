//
//  LyricsSweep.swift
//  Trop
//
//  La linea que se esta cantando: el reloj, el barrido palabra a palabra y los tres puntos de los tramos sin voz.
//  El dibujo del barrido esta adaptado de BitChord (github.com/bagumamartin/BitChord, GPL-3.0): LyricSweepRenderer.
//

import SwiftUI

/// El momento de la cancion para dibujar a 60 fotogramas: pregunta al reproductor 4 veces por segundo y entre medias lo calcula.
@MainActor
final class LyricClock {
    private var anchorTime: TimeInterval = 0
    private var anchorDate = Date.distantPast
    private var playing = false
    private var videoId: String?

    func reset() {
        anchorDate = .distantPast
    }

    func time(at date: Date) -> TimeInterval {
        let np = NowPlaying.shared
        let player = PlayerController.shared
        // La pantalla ya enseña la cancion elegida pero aun suena la anterior: la letra nueva no se mueve.
        if np.loadingTrackId != nil, let loaded = player.currentVideoId, loaded != np.videoId { return 0 }

        let elapsed = date.timeIntervalSince(anchorDate)
        let predicted = anchorTime + (playing ? elapsed : 0)
        guard elapsed >= 0.25 || elapsed < -0.1 || playing != np.isPlaying || videoId != np.videoId else { return predicted }

        let real = player.currentTime
        // Las correcciones minimas se ignoran para que el barrido no tiemble.
        let keep = playing && np.isPlaying && videoId == np.videoId && abs(real - predicted) < 0.08
        anchorTime = keep ? predicted : real
        anchorDate = date
        playing = np.isPlaying
        videoId = np.videoId
        return anchorTime
    }
}

/// El momento de una palabra, pegado a sus letras para el dibujo.
struct LyricWordTiming: TextAttribute {
    let start: TimeInterval
    let end: TimeInterval
}

/// Lo que falta por cantar, atenuado; lo cantado se enciende con un borde suave, cada palabra sube un par de puntos al llegarle
/// el turno y las notas largas brillan. Solo dibuja: el texto no se recoloca.
struct LyricSweepRenderer: TextRenderer {
    var time: TimeInterval
    var glow: Bool

    private static let unsungAlpha = 0.45
    private static let feather: CGFloat = 30
    private static let rise: CGFloat = 2
    private static let glowAlpha = 0.62
    private static let glowRadius: CGFloat = 6
    private static let heldNote: TimeInterval = 0.9

    var displayPadding: EdgeInsets {
        let room = Self.glowRadius * 2
        return EdgeInsets(top: room, leading: room, bottom: room, trailing: room)
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            for run in line {
                guard let timing = run[LyricWordTiming.self] else {
                    // Los espacios entre palabras.
                    var dim = context
                    dim.opacity = Self.unsungAlpha
                    dim.draw(run)
                    continue
                }
                draw(run, timing: timing, in: context)
            }
        }
    }

    private func draw(_ run: Text.Layout.Run, timing: LyricWordTiming, in base: GraphicsContext) {
        let span = max(0.001, timing.end - timing.start)
        let progress = min(1, max(0, (time - timing.start) / span))
        var context = base
        if progress > 0 {
            let lift = 1 - pow(1 - min(1, progress * 3), 3)
            context.translateBy(x: 0, y: -Self.rise * lift)
        }
        if progress >= 1 {
            context.draw(run)
            return
        }
        var dim = context
        dim.opacity = Self.unsungAlpha
        dim.draw(run)
        guard progress > 0 else { return }

        let rect = run.typographicBounds.rect
        if glow, span >= Self.heldNote {
            var halo = context
            halo.addFilter(.blur(radius: Self.glowRadius))
            halo.opacity = Self.glowAlpha * sin(Double.pi * progress)
            halo.draw(run)
        }

        let feather = Self.feather
        let travel = rect.width + feather
        let rightToLeft = run.layoutDirection == .rightToLeft
        let edge = rightToLeft ? rect.maxX + feather - progress * travel : rect.minX - feather + progress * travel
        let band = rect.insetBy(dx: -feather, dy: -Self.glowRadius)
        var lit = context
        lit.clipToLayer { mask in
            mask.fill(
                Path(band),
                with: .linearGradient(
                    Gradient(colors: [.white, .white.opacity(0)]),
                    startPoint: CGPoint(x: edge, y: band.midY),
                    endPoint: CGPoint(x: rightToLeft ? edge - feather : edge + feather, y: band.midY)
                )
            )
        }
        lit.draw(run)
    }
}

/// Las palabras como un solo texto (asi parte las lineas igual que sin barrido), cada una con su momento.
func lyricSweptText(_ words: [LyricWord]) -> Text {
    var text = Text(verbatim: "")
    for (index, word) in words.enumerated() {
        let piece = Text(verbatim: word.text).customAttribute(LyricWordTiming(start: word.start, end: word.end))
        text = index == 0 ? piece : Text("\(text) \(piece)")
    }
    return text
}

/// Una linea que se ilumina segun se canta.
struct SweptLyricText: View {
    let words: [LyricWord]
    let clock: LyricClock
    let offset: TimeInterval
    let playing: Bool
    var glow = true

    var body: some View {
        let text = lyricSweptText(words)
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !playing)) { timeline in
            text.textRenderer(LyricSweepRenderer(time: clock.time(at: timeline.date) + offset, glow: glow))
        }
    }
}

/// Tres puntos que se van llenando durante un tramo sin voz.
struct LyricGapDots: View {
    let start: TimeInterval
    let end: TimeInterval
    let clock: LyricClock
    let offset: TimeInterval
    let playing: Bool
    var color: Color = .white
    var size: CGFloat = 13

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !playing)) { timeline in
            let now = clock.time(at: timeline.date) + offset
            let through = min(1, max(0, (now - start) / max(0.001, end - start)))
            HStack(spacing: size * 0.4) {
                ForEach(0..<3, id: \.self) { index in
                    let lit = min(1, max(0, through * 3 - Double(index)))
                    Circle()
                        .fill(color.opacity(0.25 + 0.75 * lit))
                        .frame(width: size, height: size)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Que hay en cada momento de la cancion: una linea o un tramo sin voz.
struct LyricTimeline: Equatable {
    enum Item: Equatable {
        case line(Int)
        case gap(start: TimeInterval, end: TimeInterval)
    }

    /// Un hueco mas corto que esto no se cuenta como tramo sin voz.
    private static let minimumGap: TimeInterval = 4.5

    /// Las lineas cantadas (sin las marcas en blanco).
    let lines: [LyricLine]
    let items: [Item]
    let synced: Bool

    init(_ all: [LyricLine], showsGaps: Bool) {
        let sung = all.filter { !$0.isInstrumentalMarker }
        let lines = sung.isEmpty ? all : sung
        self.lines = lines
        synced = lines.contains { $0.startTime != nil }

        // Cuando acaba de cantarse cada linea, si se sabe: una marca en blanco detras, o el final de su ultima palabra.
        var markers: [TimeInterval?] = []
        var intro: TimeInterval?
        for line in all {
            if line.isInstrumentalMarker, !sung.isEmpty {
                if markers.isEmpty {
                    intro = intro ?? line.startTime
                } else if markers[markers.count - 1] == nil {
                    markers[markers.count - 1] = line.startTime
                }
            } else {
                markers.append(nil)
            }
        }

        var items: [Item] = []
        for (index, line) in lines.enumerated() {
            if showsGaps, index == 0, let start = line.startTime, start > Self.minimumGap {
                items.append(.gap(start: intro.map { min($0, start) } ?? 0, end: start))
            }
            items.append(.line(index))
            guard showsGaps, index + 1 < lines.count, let next = lines[index + 1].startTime else { continue }
            let marker = markers.indices.contains(index) ? markers[index] : nil
            guard let end = marker ?? (line.words.isEmpty ? nil : line.endTime ?? line.words.last?.end) else { continue }
            if next - end > Self.minimumGap {
                items.append(.gap(start: end, end: next))
            }
        }
        self.items = items
    }

    /// Como `current(at:)`, adelantandose `lead` segundos, salvo que la linea que suena aun se este cantando.
    func current(at time: TimeInterval, lead: TimeInterval) -> Int? {
        if let now = current(at: time), case .line(let index) = items[now], let last = lines[index].words.last, time < last.end {
            return now
        }
        return current(at: time + lead)
    }

    /// El elemento que toca en `time`; `nil` antes de que empiece nada.
    func current(at time: TimeInterval) -> Int? {
        guard synced else { return nil }
        var found: Int?
        for (position, item) in items.enumerated() {
            let start: TimeInterval?
            switch item {
            case .line(let index): start = lines[index].startTime
            case .gap(let from, _): start = from
            }
            guard let start else { continue }
            if start <= time {
                found = position
            } else {
                break
            }
        }
        return found
    }
}
