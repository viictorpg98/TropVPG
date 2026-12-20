//
//  YearInReviewView.swift
//  Trop
//
//  "Tu año": la pantalla de entrada y el recorrido de tarjetas a pantalla completa (tocas a la derecha para avanzar y a la izquierda para volver;
//  cada tarjeta se puede compartir como imagen). Cada tarjeta es una vista pequena y propia, y el selector las devuelve como AnyView: una sola vista
//  enorme con todas dentro hizo que la app se cerrara (recursion al resolver el tipo del cuerpo, ver RadioScreenView).
//
//  El estilo sigue el del Recap de YouTube Music: fondos pastel de aerografo (manchas de color desenfocadas), cifras dentro de una estrella verde lima,
//  frases en cajas blancas con borde negro, estrellas cromadas, tableros de cuadros y rayos. Los colores son PROPIOS de cada tarjeta: nunca el color
//  de acento de la app, que puede ser blanco y dejaria el texto invisible.
//

import SwiftUI

// MARK: - Entorno y utilidades

private struct YearReviewStaticKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Verdadero al dibujar la tarjeta para compartirla como imagen: sin animaciones, con los numeros ya en su valor final.
    var yearReviewStatic: Bool {
        get { self[YearReviewStaticKey.self] }
        set { self[YearReviewStaticKey.self] = newValue }
    }
}

private func rgb(_ red: Double, _ green: Double, _ blue: Double) -> Color {
    Color(red: red, green: green, blue: blue)
}

private let lime = Color(red: 0.78, green: 0.95, blue: 0.24)
private let skyBlue = Color(red: 0.36, green: 0.74, blue: 1.0)
private let hotPink = Color(red: 1.0, green: 0.42, blue: 0.62)
private let tomato = Color(red: 1.0, green: 0.32, blue: 0.34)
private let lilac = Color(red: 0.72, green: 0.6, blue: 1.0)
private let peach = Color(red: 1.0, green: 0.72, blue: 0.5)
private let sunny = Color(red: 1.0, green: 0.86, blue: 0.3)

private func dateText(_ date: Date, _ format: String) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale.current
    formatter.setLocalizedDateFormatFromTemplate(format)
    return formatter.string(from: date)
}

private func localized(_ key: String, _ arguments: CVarArg...) -> String {
    String(format: NSLocalizedString(key, comment: ""), arguments: arguments)
}

private func coverImage(_ review: YearReview, _ url: String?) -> UIImage? {
    url.flatMap { review.covers[$0] }
}

/// El color dominante de una portada, subido de saturacion para que sirva de mancha en el fondo pastel.
private func vividColor(_ image: UIImage?) -> Color? {
    guard let base = image?.extractDominantColors().first else { return nil }
    var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
    UIColor(base).getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
    return Color(hue: Double(hue), saturation: Double(max(saturation, 0.55)), brightness: Double(min(max(brightness, 0.7), 0.95)))
}

private struct StoryAppear: ViewModifier {
    let delay: Double
    @Environment(\.yearReviewStatic) private var isStatic
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown || isStatic ? 1 : 0)
            .scaleEffect(shown || isStatic ? 1 : 0.85)
            .offset(y: shown || isStatic ? 0 : 24)
            .onAppear { withAnimation(.spring(response: 0.6, dampingFraction: 0.7).delay(delay)) { shown = true } }
    }
}

private extension View {
    func storyAppear(_ delay: Double) -> some View { modifier(StoryAppear(delay: delay)) }
}

/// Un numero que "rueda" hasta su valor al aparecer la tarjeta.
private struct CountingNumber: View {
    let target: Int
    var size: CGFloat = 64
    var color: Color = .black
    @Environment(\.yearReviewStatic) private var isStatic
    @State private var shown = 0

    var body: some View {
        Text(isStatic ? target : shown, format: .number)
            .font(.system(size: size, weight: .black, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(color)
            .minimumScaleFactor(0.4)
            .lineLimit(1)
            .contentTransition(.numericText(value: Double(shown)))
            .onAppear {
                withAnimation(.easeOut(duration: 1.5).delay(0.3)) { shown = target }
            }
    }
}

// MARK: - Piezas del estilo

/// Estrella de puntas afiladas: la "pegatina" verde lima donde van las cifras.
private struct Burst: Shape {
    var points = 12
    var depth: CGFloat = 0.2

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let outer = min(rect.width, rect.height) / 2
        let inner = outer * (1 - depth)
        for index in 0..<(points * 2) {
            let angle = Double(index) * Double.pi / Double(points) - Double.pi / 2
            let radius = index % 2 == 0 ? outer : inner
            let point = CGPoint(x: center.x + CGFloat(cos(angle)) * radius, y: center.y + CGFloat(sin(angle)) * radius)
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }
}

private struct BurstBadge<Content: View>: View {
    let size: CGFloat
    var color: Color = lime
    let content: Content

    init(size: CGFloat, color: Color = lime, @ViewBuilder content: () -> Content) {
        self.size = size
        self.color = color
        self.content = content()
    }

    var body: some View {
        ZStack {
            Burst().fill(color).shadow(color: .black.opacity(0.2), radius: 12, y: 8)
            content.padding(size * 0.16)
        }
        .frame(width: size, height: size)
    }
}

/// Rayos que salen del centro (el fondo de la portada).
private struct Rays: Shape {
    var count = 18

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = max(rect.width, rect.height) * 1.2
        let step = Double.pi * 2 / Double(count)
        for index in stride(from: 0, to: count, by: 2) {
            let start = Double(index) * step
            path.move(to: center)
            path.addLine(to: CGPoint(x: center.x + CGFloat(cos(start)) * radius, y: center.y + CGFloat(sin(start)) * radius))
            path.addLine(to: CGPoint(x: center.x + CGFloat(cos(start + step)) * radius, y: center.y + CGFloat(sin(start + step)) * radius))
            path.closeSubpath()
        }
        return path
    }
}

/// Tablero de cuadros de dos colores.
private struct Checker: View {
    var first: Color = hotPink
    var second: Color = .white
    var cell: CGFloat = 16

    var body: some View {
        Canvas { context, size in
            let columns = Int(size.width / cell) + 1
            let rows = Int(size.height / cell) + 1
            for row in 0..<rows {
                for column in 0..<columns {
                    let rect = CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell, height: cell)
                    context.fill(Path(rect), with: .color((row + column) % 2 == 0 ? first : second))
                }
            }
        }
    }
}

/// El fondo pastel de aerografo: una base y varias manchas de color desenfocadas que se mueven despacio.
private struct MeshBackground: View {
    let base: Color
    let blobs: [Color]
    var rays = false
    @Environment(\.yearReviewStatic) private var isStatic
    @State private var drift = false

    private let spots: [CGSize] = [
        CGSize(width: -110, height: -250), CGSize(width: 130, height: -60),
        CGSize(width: -100, height: 150), CGSize(width: 120, height: 290)
    ]

    var body: some View {
        ZStack {
            base
            if rays { Rays().fill(Color.white.opacity(0.5)) }
            ForEach(0..<blobs.count, id: \.self) { index in
                let spot = spots[index % spots.count]
                let shift: CGFloat = index % 2 == 0 ? 50 : -50
                Circle()
                    .fill(blobs[index])
                    .frame(width: 320, height: 320)
                    .blur(radius: 70)
                    .offset(x: spot.width + (drift ? shift : -shift), y: spot.height + (drift ? -shift : shift))
            }
        }
        .clipped()
        .onAppear {
            guard !isStatic else { return }
            withAnimation(.easeInOut(duration: 8).repeatForever(autoreverses: true)) { drift = true }
        }
    }
}

/// La caja blanca con borde negro donde van las frases.
private struct CaptionBox: View {
    let content: Text
    var size: CGFloat = 21

    init(_ key: LocalizedStringKey, size: CGFloat = 21) {
        self.content = Text(key)
        self.size = size
    }

    init(verbatim text: String, size: CGFloat = 21) {
        self.content = Text(text)
        self.size = size
    }

    var body: some View {
        content
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(.black)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .background(Color.white)
            .overlay(Rectangle().stroke(Color.black, lineWidth: 2.5))
    }
}

/// Un dato suelto con su icono, en una caja blanca con borde.
private struct InfoBox: View {
    let icon: String
    let text: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 15, weight: .heavy))
            Text(text).font(.system(size: 15, weight: .bold)).lineLimit(2).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.black)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.black, lineWidth: 2))
    }
}

/// Un simbolo plateado y brillante (la version barata de los objetos 3D cromados).
private struct ChromeSymbol: View {
    let name: String
    let size: CGFloat

    var body: some View {
        Image(systemName: name)
            .font(.system(size: size, weight: .black))
            .foregroundStyle(
                LinearGradient(
                    colors: [.white, rgb(0.6, 0.65, 0.75), .white, rgb(0.48, 0.54, 0.66)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
            )
            .shadow(color: .black.opacity(0.28), radius: 6, y: 5)
    }
}

/// La etiqueta rosa de cuadros con el titulo de la tarjeta, ladeada como una pegatina.
private struct StickerLabel: View {
    let key: LocalizedStringKey
    var angle: Double = -4

    init(_ key: LocalizedStringKey, angle: Double = -4) {
        self.key = key
        self.angle = angle
    }

    var body: some View {
        Text(key)
            .font(.system(size: 22, weight: .black, design: .rounded))
            .textCase(.uppercase)
            .foregroundStyle(tomato)
            .shadow(color: .white, radius: 0, x: 1.5, y: 1.5)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(Checker(first: .white, second: hotPink.opacity(0.55), cell: 9))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(tomato, lineWidth: 3))
            .rotationEffect(.degrees(angle))
            .shadow(color: .black.opacity(0.18), radius: 8, y: 6)
    }
}

// MARK: - Tarjetas

enum YearCardKind: Hashable {
    case cover, hours, song, artists, nights, radio

    static func cards(for review: YearReview) -> [YearCardKind] {
        var kinds: [YearCardKind] = [.cover]
        guard review.hasData else { return kinds }
        kinds.append(.hours)
        if !review.topSongs.isEmpty { kinds.append(.song) }
        if review.topArtists.count >= 3 { kinds.append(.artists) }
        if review.nights >= 3 { kinds.append(.nights) }
        if review.counters.radioPlays >= 10 { kinds.append(.radio) }
        return kinds
    }
}

private struct CoverCard: View {
    let review: YearReview

    var body: some View {
        ZStack {
            MeshBackground(base: Color(red: 0.62, green: 0.84, blue: 1.0), blobs: [skyBlue, hotPink, tomato.opacity(0.7), .white], rays: true)
            VStack(spacing: 14) {
                Spacer()
                ChromeSymbol(name: "sparkles", size: 54).storyAppear(0.1)
                Text(review.label)
                    .font(.system(size: 112, weight: .black, design: .rounded))
                    .foregroundStyle(
                        LinearGradient(colors: [.white, rgb(0.62, 0.66, 0.78), .white, rgb(0.5, 0.56, 0.7)], startPoint: .top, endPoint: .bottom)
                    )
                    .shadow(color: .black, radius: 0, x: 4, y: 4)
                    .minimumScaleFactor(0.3)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .storyAppear(0.25)
                Text("SONAR")
                    .font(.system(size: 34, weight: .black, design: .rounded))
                    .tracking(3)
                    .foregroundStyle(.black)
                    .padding(.horizontal, 30)
                    .padding(.vertical, 12)
                    .background(Capsule().fill(Color.white))
                    .overlay(Capsule().stroke(Color.black, lineWidth: 3))
                    .rotationEffect(.degrees(-6))
                    .storyAppear(0.5)
                Spacer()
                Group {
                    if review.hasData, review.startsLate, let first = review.firstEvent {
                        CaptionBox(verbatim: localized("Your listening history starts on %@.", dateText(first, "dMMMM")), size: 17)
                    } else if !review.hasData {
                        CaptionBox("Not enough listening yet to build this.", size: 17)
                    } else {
                        CaptionBox("Your Year in Sonar", size: 21)
                    }
                }
                .padding(.horizontal, 28)
                .storyAppear(0.8)
                Spacer().frame(height: 32)
            }
        }
    }
}

private struct HoursCard: View {
    let review: YearReview

    private var weekdayName: String? {
        guard let index = review.strongestWeekday else { return nil }
        return Calendar.current.weekdaySymbols[(index + 1) % 7]
    }

    var body: some View {
        ZStack {
            MeshBackground(base: Color(red: 1.0, green: 0.82, blue: 0.86), blobs: [hotPink, skyBlue, tomato.opacity(0.8), lilac])
            VStack(spacing: 12) {
                Spacer().frame(height: 62)
                CaptionBox("You listened to", size: 20).padding(.horizontal, 36).storyAppear(0.1)
                BurstBadge(size: 250) {
                    VStack(spacing: 0) {
                        CountingNumber(target: review.hours, size: 74)
                        Text("hours").font(.system(size: 24, weight: .black, design: .rounded)).foregroundStyle(.black)
                    }
                }
                .storyAppear(0.3)
                Group {
                    if review.hours >= 24 {
                        Text(localized("That is %d full days of music.", review.hours / 24))
                    } else {
                        Text(localized("Across %d plays and %d different songs.", review.plays, review.distinctSongs))
                    }
                }
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(.black)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 30)
                .storyAppear(0.5)
                WeekBars(values: review.weekdaySeconds, highlight: review.strongestWeekday)
                    .frame(height: 96)
                    .padding(.horizontal, 28)
                    .storyAppear(0.7)
                VStack(spacing: 7) {
                    if let weekdayName {
                        InfoBox(icon: "calendar", text: localized("Your strongest day: %@.", weekdayName.capitalized))
                    }
                    if let hour = review.peakHour {
                        InfoBox(icon: "clock.fill", text: localized("Your peak hour: %@.", String(format: "%02d:00", hour)))
                    }
                    if review.longestStreak >= 3 {
                        InfoBox(icon: "flame.fill", text: localized("Longest streak: %d days in a row.", review.longestStreak))
                    }
                }
                .padding(.horizontal, 28)
                .storyAppear(0.9)
                Spacer(minLength: 12)
            }
        }
    }
}

private struct WeekBars: View {
    let values: [Double]
    let highlight: Int?

    var body: some View {
        let top = max(values.max() ?? 1, 1)
        let letters = Calendar.current.veryShortStandaloneWeekdaySymbols
        HStack(alignment: .bottom, spacing: 9) {
            ForEach(0..<7, id: \.self) { index in
                VStack(spacing: 6) {
                    Spacer(minLength: 0)
                    Capsule()
                        .fill(index == highlight ? lime : Color.white)
                        .overlay(Capsule().stroke(Color.black, lineWidth: 2))
                        .frame(height: max(12, 64 * values[index] / top))
                    Text(letters[(index + 1) % 7])
                        .font(.system(size: 13, weight: .heavy))
                        .foregroundStyle(.black)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

private struct SongCard: View {
    let review: YearReview
    private let image: UIImage?
    private let tint: Color

    init(review: YearReview) {
        self.review = review
        let image = coverImage(review, review.topSongs.first?.thumbnail)
        self.image = image
        self.tint = vividColor(image) ?? lilac
    }

    var body: some View {
        ZStack {
            MeshBackground(base: Color(red: 0.86, green: 0.8, blue: 1.0), blobs: [tint, hotPink, skyBlue, peach])
            if let song = review.topSongs.first {
                VStack(spacing: 10) {
                    Spacer().frame(height: 62)
                    StickerLabel("Your Top Song").storyAppear(0.1)
                    ZStack(alignment: .bottomTrailing) {
                        ZStack {
                            Checker(first: hotPink, second: .white, cell: 14)
                            Group {
                                if let image {
                                    Image(uiImage: image).resizable().scaledToFill()
                                } else {
                                    ZStack {
                                        Color.white.opacity(0.6)
                                        ChromeSymbol(name: "music.note", size: 80)
                                    }
                                }
                            }
                            .frame(width: 214, height: 214)
                            .clipped()
                            .overlay(Rectangle().stroke(Color.black, lineWidth: 3))
                        }
                        .frame(width: 250, height: 250)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.black, lineWidth: 3))
                        .shadow(color: .black.opacity(0.3), radius: 18, y: 12)
                        .rotationEffect(.degrees(-4))
                        BurstBadge(size: 124) {
                            VStack(spacing: 0) {
                                CountingNumber(target: song.plays, size: 34)
                                Text(localized("times")).font(.system(size: 14, weight: .black, design: .rounded)).foregroundStyle(.black)
                            }
                        }
                        .offset(x: 22, y: 26)
                    }
                    .padding(.top, 8)
                    .storyAppear(0.3)
                    Text(song.title)
                        .font(.system(size: 26, weight: .black, design: .rounded))
                        .foregroundStyle(.black)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                        .padding(.horizontal, 28)
                        .padding(.top, 26)
                        .storyAppear(0.5)
                    Text(song.artist)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.black.opacity(0.7))
                        .lineLimit(1)
                        .padding(.horizontal, 28)
                        .storyAppear(0.6)
                    Spacer()
                    if review.period == .thisYear {
                        CaptionBox(verbatim: localized("The first time was in %@.", dateText(song.firstPlay, "MMMM")), size: 16)
                            .padding(.horizontal, 28)
                            .storyAppear(0.9)
                    }
                    Spacer().frame(height: 28)
                }
            }
        }
    }
}

private struct ArtistsCard: View {
    let review: YearReview
    private let image: UIImage?
    private let tint: Color

    init(review: YearReview) {
        self.review = review
        let image = coverImage(review, review.topArtists.first?.thumbnail)
        self.image = image
        self.tint = vividColor(image) ?? skyBlue
    }

    var body: some View {
        ZStack {
            MeshBackground(base: Color(red: 0.9, green: 0.97, blue: 0.62), blobs: [lime, tint, skyBlue, hotPink.opacity(0.8)])
            VStack(spacing: 10) {
                Spacer().frame(height: 62)
                StickerLabel("Your Artists", angle: 3).storyAppear(0.1)
                if let first = review.topArtists.first {
                    HStack(spacing: 14) {
                        ArtistPhoto(image: image, size: 116)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(first.name)
                                .font(.system(size: 28, weight: .black, design: .rounded))
                                .foregroundStyle(.black)
                                .lineLimit(2)
                                .minimumScaleFactor(0.6)
                            Text(localized("%d plays", first.plays))
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(.black.opacity(0.7))
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 28)
                    .padding(.vertical, 6)
                    .storyAppear(0.3)
                }
                VStack(spacing: 8) {
                    ForEach(Array(review.topArtists.enumerated()).dropFirst(), id: \.offset) { index, artist in
                        ArtistRow(rank: index + 1, artist: artist, image: coverImage(review, artist.thumbnail))
                            .storyAppear(0.45 + Double(index) * 0.1)
                    }
                }
                .padding(.horizontal, 28)
                Spacer()
                if review.topArtistShare > 0.05 {
                    CaptionBox(
                        verbatim: localized("The five of them are %d%% of what you play.", Int((review.topArtistShare * 100).rounded())),
                        size: 16
                    )
                    .padding(.horizontal, 28)
                    .storyAppear(1.0)
                }
                Spacer().frame(height: 28)
            }
        }
    }
}

private struct ArtistPhoto: View {
    let image: UIImage?
    let size: CGFloat

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    Circle().fill(Color.white.opacity(0.7))
                    ChromeSymbol(name: "person.fill", size: size * 0.4)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().stroke(Color.black, lineWidth: 3))
        .shadow(color: .black.opacity(0.25), radius: 10, y: 6)
    }
}

private struct ArtistRow: View {
    let rank: Int
    let artist: YearReviewArtist
    let image: UIImage?

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Burst(points: 9, depth: 0.22).fill(lime)
                Text("\(rank)").font(.system(size: 15, weight: .black, design: .rounded)).foregroundStyle(.black)
            }
            .frame(width: 34, height: 34)
            ArtistPhoto(image: image, size: 42)
            VStack(alignment: .leading, spacing: 0) {
                Text(artist.name)
                    .font(.system(size: 17, weight: .black, design: .rounded))
                    .foregroundStyle(.black)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(localized("%d plays", artist.plays))
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.black.opacity(0.65))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.black, lineWidth: 2))
    }
}

private struct NightsCard: View {
    let review: YearReview

    var body: some View {
        ZStack {
            MeshBackground(base: Color(red: 0.7, green: 0.68, blue: 1.0), blobs: [lilac, skyBlue, hotPink.opacity(0.8), rgb(0.3, 0.3, 0.9)])
            Stars()
            VStack(spacing: 12) {
                Spacer().frame(height: 62)
                CaptionBox("Your Nights", size: 20).padding(.horizontal, 60).storyAppear(0.1)
                BurstBadge(size: 250) {
                    VStack(spacing: 0) {
                        CountingNumber(target: review.nights, size: 74)
                        Text("nights falling asleep to music")
                            .font(.system(size: 15, weight: .black, design: .rounded))
                            .foregroundStyle(.black)
                            .multilineTextAlignment(.center)
                            .minimumScaleFactor(0.7)
                    }
                }
                .storyAppear(0.3)
                ChromeSymbol(name: "moon.stars.fill", size: 76).storyAppear(0.6)
                Spacer()
                if let title = review.sleepTopTitle {
                    InfoBox(icon: "music.note", text: localized("What you put on most to sleep: %@", title))
                        .padding(.horizontal, 28)
                        .storyAppear(0.9)
                }
                Spacer().frame(height: 28)
            }
        }
    }
}

/// Estrellas sueltas en posiciones fijas (siempre las mismas, para que la imagen de compartir salga igual).
private struct Stars: View {
    var body: some View {
        GeometryReader { geometry in
            ForEach(0..<18, id: \.self) { index in
                let seed = Double(index)
                Image(systemName: "sparkle")
                    .font(.system(size: 10 + 12 * abs(sin(seed * 2.3))))
                    .foregroundStyle(.white.opacity(0.55 + 0.4 * abs(sin(seed * 1.7))))
                    .position(x: geometry.size.width * abs(sin(seed * 12.9898)), y: geometry.size.height * abs(sin(seed * 78.233)))
            }
        }
    }
}

private struct RadioCard: View {
    let review: YearReview

    private var skipFraction: Double {
        let plays = max(review.counters.radioPlays, 1)
        return min(max(Double(review.counters.radioSkips) / Double(plays), 0), 1)
    }

    var body: some View {
        ZStack {
            MeshBackground(base: Color(red: 1.0, green: 0.88, blue: 0.6), blobs: [sunny, tomato.opacity(0.85), hotPink, peach])
            VStack(spacing: 12) {
                Spacer().frame(height: 62)
                CaptionBox(verbatim: "Sónar FM", size: 20).padding(.horizontal, 60).storyAppear(0.1)
                BurstBadge(size: 240) {
                    VStack(spacing: 0) {
                        let hours = review.counters.radioSeconds / 3600
                        if hours >= 1 {
                            CountingNumber(target: Int(hours.rounded()), size: 70)
                            Text("hours of radio").font(.system(size: 16, weight: .black, design: .rounded)).foregroundStyle(.black)
                        } else {
                            CountingNumber(target: review.counters.radioPlays, size: 70)
                            Text("songs on the radio").font(.system(size: 16, weight: .black, design: .rounded)).foregroundStyle(.black)
                        }
                    }
                }
                .storyAppear(0.3)
                HStack(spacing: 14) {
                    ZStack {
                        Circle().fill(Color.white)
                        Circle().stroke(Color.black.opacity(0.12), lineWidth: 10).padding(9)
                        Circle()
                            .trim(from: 0, to: skipFraction)
                            .stroke(tomato, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .padding(9)
                        Text("\(Int((skipFraction * 100).rounded()))%")
                            .font(.system(size: 22, weight: .black, design: .rounded))
                            .foregroundStyle(.black)
                    }
                    .frame(width: 96, height: 96)
                    .overlay(Circle().stroke(Color.black, lineWidth: 2.5))
                    Text(localized("%d%% of the radio songs, skipped", Int((skipFraction * 100).rounded())))
                        .font(.system(size: 17, weight: .black, design: .rounded))
                        .foregroundStyle(.black)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 28)
                .storyAppear(0.6)
                if let request = review.topRequest {
                    VStack(spacing: 6) {
                        Text("Your favorite request:")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.black.opacity(0.7))
                        CaptionBox(verbatim: "“\(request)”", size: 19)
                    }
                    .padding(.horizontal, 28)
                    .storyAppear(0.9)
                }
                Spacer()
                if let since = review.countersSince {
                    Text(localized("Counted since %@.", dateText(since, "dMMMM")))
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.black.opacity(0.65))
                }
                Spacer().frame(height: 20)
            }
        }
    }
}

// MARK: - Recorrido

struct YearStoryView: View {
    let review: YearReview
    @Environment(\.dismiss) private var dismiss
    @State private var index = 0
    @State private var shareImage: UIImage?

    private var kinds: [YearCardKind] { YearCardKind.cards(for: review) }

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                ZStack {
                    cardView(kinds[min(index, kinds.count - 1)])
                        .id(index)
                        .transition(.opacity)
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { location in
                            if location.x < geometry.size.width / 3 { step(-1) } else { step(1) }
                        }
                    VStack(spacing: 0) {
                        progressBars
                        HStack {
                            Spacer()
                            Button { dismiss() } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 18, weight: .heavy))
                                    .foregroundStyle(.black)
                                    .frame(width: 40, height: 40)
                            }
                            .accessibilityLabel("Close")
                        }
                        .padding(.horizontal, 12)
                        Spacer()
                    }
                    .padding(.top, max(geometry.safeAreaInsets.top, 54))
                }
                .clipped()
                bottomBar(bottomInset: geometry.safeAreaInsets.bottom)
            }
            .background(Color.black)
        }
        .ignoresSafeArea()
        .statusBarHidden()
        .onAppear { renderShare() }
        .onChange(of: index) { _, _ in renderShare() }
    }

    private func bottomBar(bottomInset: CGFloat) -> some View {
        HStack {
            if let image = shareImage {
                ShareLink(item: Image(uiImage: image), preview: SharePreview("Your Year in Sonar", image: Image(uiImage: image))) {
                    Label("Share", systemImage: "arrowshape.turn.up.right")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .overlay(Capsule().stroke(Color.white.opacity(0.7), lineWidth: 1.5))
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .frame(height: 74 + max(bottomInset, 12), alignment: .top)
        .background(Color.black)
    }

    private var progressBars: some View {
        HStack(spacing: 4) {
            ForEach(0..<kinds.count, id: \.self) { position in
                Capsule()
                    .fill(Color.black.opacity(position <= index ? 0.85 : 0.2))
                    .frame(height: 3)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
    }

    private func step(_ delta: Int) {
        let next = index + delta
        guard next >= 0 else { return }
        guard next < kinds.count else { dismiss(); return }
        withAnimation(.easeInOut(duration: 0.3)) { index = next }
    }

    /// El selector de tarjetas: cada una es su propia vista y aqui se devuelven borradas de tipo (ver la nota de arriba).
    private func cardView(_ kind: YearCardKind) -> AnyView {
        switch kind {
        case .cover: return AnyView(CoverCard(review: review))
        case .hours: return AnyView(HoursCard(review: review))
        case .song: return AnyView(SongCard(review: review))
        case .artists: return AnyView(ArtistsCard(review: review))
        case .nights: return AnyView(NightsCard(review: review))
        case .radio: return AnyView(RadioCard(review: review))
        }
    }

    /// La tarjeta que se ve ahora, como imagen para compartir (con los numeros ya en su valor final).
    private func renderShare() {
        let content = cardView(kinds[min(index, kinds.count - 1)])
            .environment(\.yearReviewStatic, true)
            .frame(width: 390, height: 700)
            .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 3
        shareImage = renderer.uiImage
    }
}

// MARK: - Pantalla de entrada

struct YearReviewScreen: View {
    @State private var period: YearReviewPeriod = .thisYear
    @State private var review: YearReview?
    @State private var loading = true
    @State private var showStory = false

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                periodChips
                heroCard
                NavigationLink(value: DetailRoute.tasteProfile) {
                    HStack(spacing: 14) {
                        Image(systemName: "waveform.badge.magnifyingglass")
                            .font(.system(size: 20, weight: .semibold))
                            .frame(width: 44, height: 44)
                            .background(Color.primary.opacity(0.1), in: Circle())
                        Text("What the Radio Knows About You")
                            .font(.system(size: 17, weight: .semibold))
                            .multilineTextAlignment(.leading)
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 14, weight: .bold)).foregroundStyle(.secondary)
                    }
                    .padding(14)
                    .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 22))
                }
                .buttonStyle(.plain)
                if let first = review?.firstEvent {
                    Text(localized("Your listening history starts on %@.", dateText(first, "dMMMMy")))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .navigationTitle("Your Year")
        .navigationBarTitleDisplayMode(.inline)
        .miniPlayerTracksScroll()
        .task(id: period) {
            loading = true
            review = await YearReviewBuilder.build(period: period)
            loading = false
        }
        .fullScreenCover(isPresented: $showStory) {
            if let review { YearStoryView(review: review) }
        }
    }

    private var periodChips: some View {
        HStack(spacing: 8) {
            ForEach(YearReviewPeriod.allCases) { option in
                Button { period = option } label: {
                    Text(option.title)
                        .font(.system(size: 15, weight: .bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .foregroundStyle(period == option ? Color.black : Color.primary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                        .background(period == option ? lime : Color.primary.opacity(0.1), in: Capsule())
                        .overlay(Capsule().stroke(period == option ? Color.black : Color.clear, lineWidth: 2))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var heroCard: some View {
        ZStack {
            MeshBackground(base: Color(red: 0.62, green: 0.84, blue: 1.0), blobs: [skyBlue, hotPink, tomato.opacity(0.7), .white], rays: true)
            VStack(spacing: 12) {
                Text("Your Year in Sonar")
                    .font(.system(size: 20, weight: .black, design: .rounded))
                    .foregroundStyle(.black)
                Text(period.label)
                    .font(.system(size: 60, weight: .black, design: .rounded))
                    .foregroundStyle(
                        LinearGradient(colors: [.white, rgb(0.62, 0.66, 0.78), .white, rgb(0.5, 0.56, 0.7)], startPoint: .top, endPoint: .bottom)
                    )
                    .shadow(color: .black, radius: 0, x: 3, y: 3)
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if loading {
                    ProgressView().tint(.black)
                } else if let review, review.hasData {
                    HStack(spacing: 8) {
                        statBox(value: review.hours, label: "Hours")
                        statBox(value: review.plays, label: "Plays")
                        statBox(value: review.distinctSongs, label: "Different Songs")
                    }
                    Button { showStory = true } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "play.fill")
                            Text("See Your Year")
                        }
                        .font(.system(size: 17, weight: .black))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(Color.black, in: Capsule())
                    }
                    .buttonStyle(.plain)
                } else {
                    CaptionBox("Not enough listening yet to build this.", size: 16)
                }
            }
            .padding(20)
        }
        .frame(height: 340)
        .clipShape(RoundedRectangle(cornerRadius: 30))
        .overlay(RoundedRectangle(cornerRadius: 30).stroke(Color.black, lineWidth: 2.5))
        .shadow(color: hotPink.opacity(0.4), radius: 22, y: 12)
    }

    private func statBox(value: Int, label: LocalizedStringKey) -> some View {
        VStack(spacing: 2) {
            Text(value, format: .number)
                .font(.system(size: 24, weight: .black, design: .rounded))
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            Text(label)
                .font(.system(size: 10, weight: .heavy))
                .textCase(.uppercase)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
        }
        .foregroundStyle(.black)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.black, lineWidth: 2))
    }
}

// MARK: - Lo que sabe la radio de ti

struct TasteProfileView: View {
    private struct Row: Identifiable {
        let id: String
        let name: String
        let total: Double
        let learned: Double
    }

    @State private var likes: [Row] = []
    @State private var avoids: [Row] = []

    var body: some View {
        List {
            Section {
                if likes.isEmpty {
                    Text("Nothing learned yet.").foregroundStyle(.secondary)
                }
                ForEach(likes) { row in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(row.name)
                        ProgressView(value: min(max(row.total / 2.6, 0), 1))
                    }
                    .swipeActions(edge: .trailing) { forgetButton(row) }
                }
            } header: {
                Text("You Like")
            }

            if !avoids.isEmpty {
                Section {
                    ForEach(avoids) { row in
                        Text(row.name).swipeActions(edge: .trailing) { forgetButton(row) }
                    }
                } header: {
                    Text("It Avoids")
                } footer: {
                    Text("Artists you skip a lot. Swipe to make the radio forget what it learned about one.")
                }
            }
        }
        .sonarSettingsList()
        .navigationTitle("What the Radio Knows About You")
        .navigationBarTitleDisplayMode(.inline)
        .miniPlayerTracksScroll()
        .onAppear { reload() }
    }

    @ViewBuilder
    private func forgetButton(_ row: Row) -> some View {
        if abs(row.learned) > 0.05 {
            Button("Forget") {
                TasteMemory.shared.forget(artistKey: row.id)
                reload()
            }
            .tint(.orange)
        }
    }

    private func reload() {
        let all = TasteMemory.shared.artistOverview()
        func row(_ entry: (key: String, total: Double, learned: Double)) -> Row {
            Row(id: entry.key, name: entry.key.capitalized, total: entry.total, learned: entry.learned)
        }
        likes = all.filter { $0.total > 0.3 }.sorted { $0.total > $1.total }.prefix(15).map(row)
        avoids = all.filter { $0.learned <= -1.0 }.sorted { $0.learned < $1.learned }.prefix(15).map(row)
    }
}
