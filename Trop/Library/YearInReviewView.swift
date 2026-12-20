//
//  YearInReviewView.swift
//  Trop
//
//  "Tu año": la pantalla de entrada (periodo y resumen) y el recorrido de tarjetas a pantalla completa (tocas a la derecha para avanzar y a la
//  izquierda para volver; cada tarjeta se puede compartir como imagen). Cada tarjeta es una vista pequena y propia, y el selector las devuelve como
//  AnyView: una sola vista enorme con todas dentro hizo que la app se cerrara (recursion al resolver el tipo del cuerpo, ver RadioScreenView).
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

private struct StoryAppear: ViewModifier {
    let delay: Double
    @Environment(\.yearReviewStatic) private var isStatic
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown || isStatic ? 1 : 0)
            .offset(y: shown || isStatic ? 0 : 22)
            .onAppear { withAnimation(.easeOut(duration: 0.6).delay(delay)) { shown = true } }
    }
}

private extension View {
    func storyAppear(_ delay: Double) -> some View { modifier(StoryAppear(delay: delay)) }
}

/// Un numero grande que "rueda" hasta su valor al aparecer la tarjeta.
private struct CountingNumber: View {
    let target: Int
    var size: CGFloat = 96
    @Environment(\.yearReviewStatic) private var isStatic
    @State private var shown = 0

    var body: some View {
        Text(isStatic ? target : shown, format: .number)
            .font(.system(size: size, weight: .heavy, design: .rounded))
            .monospacedDigit()
            .minimumScaleFactor(0.5)
            .lineLimit(1)
            .contentTransition(.numericText(value: Double(shown)))
            .onAppear {
                withAnimation(.easeOut(duration: 1.4).delay(0.25)) { shown = target }
            }
    }
}

private struct StoryBackground: View {
    let color: Color

    var body: some View {
        ZStack {
            color
            LinearGradient(colors: [.white.opacity(0.16), .clear, .black.opacity(0.5)], startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
    }
}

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

private func dominantColor(_ image: UIImage?) -> Color? {
    image?.extractDominantColors().first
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
    let accent: Color

    var body: some View {
        ZStack {
            StoryBackground(color: accent)
            VStack(alignment: .leading, spacing: 10) {
                Spacer()
                Text("Your Year in Sonar")
                    .font(.system(size: 18, weight: .semibold))
                    .opacity(0.85)
                    .storyAppear(0.1)
                Text(review.label)
                    .font(.system(size: 78, weight: .heavy, design: .rounded))
                    .minimumScaleFactor(0.4)
                    .lineLimit(2)
                    .storyAppear(0.25)
                if review.hasData, review.startsLate, let first = review.firstEvent {
                    Text(localized("Your listening history starts on %@.", dateText(first, "dMMMM")))
                        .font(.system(size: 16))
                        .opacity(0.8)
                        .storyAppear(0.5)
                } else if !review.hasData {
                    Text("Not enough listening yet to build this.")
                        .font(.system(size: 16))
                        .opacity(0.8)
                        .storyAppear(0.5)
                }
                Spacer()
                Spacer()
            }
            .padding(.horizontal, 30)
            .foregroundStyle(.white)
        }
    }
}

private struct HoursCard: View {
    let review: YearReview
    let accent: Color

    private var weekdayName: String? {
        guard let index = review.strongestWeekday else { return nil }
        let symbols = Calendar.current.weekdaySymbols
        return symbols[(index + 1) % 7]
    }

    private var peakText: String? {
        guard let hour = review.peakHour else { return nil }
        return String(format: "%02d:00", hour)
    }

    var body: some View {
        ZStack {
            StoryBackground(color: accent)
            VStack(alignment: .leading, spacing: 8) {
                Spacer().frame(height: 70)
                Text("You listened to")
                    .font(.system(size: 20, weight: .medium))
                    .opacity(0.9)
                    .storyAppear(0.1)
                CountingNumber(target: review.hours, size: 120)
                Text("hours")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .storyAppear(0.4)
                Group {
                    if review.hours >= 24 {
                        Text(localized("That is %d full days of music.", review.hours / 24))
                    } else {
                        Text(localized("Across %d plays and %d different songs.", review.plays, review.distinctSongs))
                    }
                }
                .font(.system(size: 17))
                .opacity(0.9)
                .padding(.top, 6)
                .storyAppear(0.6)
                Spacer()
                WeekBars(values: review.weekdaySeconds, highlight: review.strongestWeekday)
                    .frame(height: 96)
                    .storyAppear(0.8)
                VStack(alignment: .leading, spacing: 4) {
                    if let weekdayName { Text(localized("Your strongest day: %@.", weekdayName.capitalized)) }
                    if let peakText { Text(localized("Your peak hour: %@.", peakText)) }
                    if review.longestStreak >= 3 { Text(localized("Longest streak: %d days in a row.", review.longestStreak)) }
                }
                .font(.system(size: 16, weight: .medium))
                .storyAppear(1.0)
                Spacer().frame(height: 60)
            }
            .padding(.horizontal, 30)
            .foregroundStyle(.white)
        }
    }
}

private struct WeekBars: View {
    let values: [Double]
    let highlight: Int?

    var body: some View {
        let top = max(values.max() ?? 1, 1)
        let letters = Calendar.current.veryShortStandaloneWeekdaySymbols
        HStack(alignment: .bottom, spacing: 8) {
            ForEach(0..<7, id: \.self) { index in
                VStack(spacing: 6) {
                    Capsule()
                        .fill(.white.opacity(index == highlight ? 1 : 0.4))
                        .frame(height: max(6, 70 * values[index] / top))
                    Text(letters[(index + 1) % 7])
                        .font(.system(size: 12, weight: .semibold))
                        .opacity(0.85)
                }
                .frame(maxWidth: .infinity, alignment: .bottom)
            }
        }
    }
}

private struct SongCard: View {
    let review: YearReview
    let fallback: Color
    private let image: UIImage?
    private let tint: Color

    init(review: YearReview, fallback: Color) {
        self.review = review
        self.fallback = fallback
        let image = coverImage(review, review.topSongs.first?.thumbnail)
        self.image = image
        self.tint = dominantColor(image) ?? fallback
    }

    var body: some View {
        ZStack {
            StoryBackground(color: tint)
            if let song = review.topSongs.first {
                VStack(alignment: .leading, spacing: 8) {
                    Spacer().frame(height: 70)
                    Text("Your Top Song")
                        .font(.system(size: 20, weight: .semibold))
                        .storyAppear(0.1)
                    Group {
                        if let image {
                            Image(uiImage: image).resizable().aspectRatio(1, contentMode: .fill)
                        } else {
                            ZStack {
                                Rectangle().fill(.white.opacity(0.18))
                                Image(systemName: "music.note").font(.system(size: 60)).opacity(0.8)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .aspectRatio(1, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .padding(.vertical, 8)
                    .storyAppear(0.3)
                    Text(song.title)
                        .font(.system(size: 26, weight: .bold))
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                        .storyAppear(0.5)
                    Text(song.artist)
                        .font(.system(size: 18))
                        .opacity(0.85)
                        .lineLimit(1)
                        .storyAppear(0.6)
                    Spacer()
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        CountingNumber(target: song.plays, size: 64)
                        Text(localized("times"))
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                    }
                    if review.period == .thisYear {
                        Text(localized("The first time was in %@.", dateText(song.firstPlay, "MMMM")))
                            .font(.system(size: 16))
                            .opacity(0.85)
                            .storyAppear(1.0)
                    }
                    Spacer().frame(height: 60)
                }
                .padding(.horizontal, 30)
                .foregroundStyle(.white)
            }
        }
    }
}

private struct ArtistsCard: View {
    let review: YearReview
    let fallback: Color
    private let tint: Color

    init(review: YearReview, fallback: Color) {
        self.review = review
        self.fallback = fallback
        self.tint = dominantColor(coverImage(review, review.topArtists.first?.thumbnail)) ?? fallback
    }

    var body: some View {
        ZStack {
            StoryBackground(color: tint)
            VStack(alignment: .leading, spacing: 14) {
                Spacer().frame(height: 70)
                Text("Your Artists")
                    .font(.system(size: 20, weight: .semibold))
                    .storyAppear(0.1)
                ForEach(Array(review.topArtists.enumerated()), id: \.offset) { index, artist in
                    ArtistRow(rank: index + 1, artist: artist, image: coverImage(review, artist.thumbnail))
                        .storyAppear(0.25 + Double(index) * 0.12)
                }
                Spacer()
                if review.topArtistShare > 0.05 {
                    Text(localized("The five of them are %d%% of what you play.", Int((review.topArtistShare * 100).rounded())))
                        .font(.system(size: 16, weight: .medium))
                        .storyAppear(1.0)
                }
                Spacer().frame(height: 60)
            }
            .padding(.horizontal, 30)
            .foregroundStyle(.white)
        }
    }
}

private struct ArtistRow: View {
    let rank: Int
    let artist: YearReviewArtist
    let image: UIImage?

    var body: some View {
        HStack(spacing: 14) {
            Text("\(rank)")
                .font(.system(size: rank == 1 ? 44 : 28, weight: .heavy, design: .rounded))
                .frame(width: 40, alignment: .center)
            Group {
                if let image {
                    Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Circle().fill(.white.opacity(0.22))
                }
            }
            .frame(width: rank == 1 ? 74 : 52, height: rank == 1 ? 74 : 52)
            .clipShape(Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(artist.name)
                    .font(.system(size: rank == 1 ? 24 : 18, weight: .bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(localized("%d plays", artist.plays))
                    .font(.system(size: 14))
                    .opacity(0.8)
            }
            Spacer(minLength: 0)
        }
    }
}

private struct NightsCard: View {
    let review: YearReview
    let accent: Color

    var body: some View {
        ZStack {
            StoryBackground(color: accent)
            VStack(alignment: .leading, spacing: 8) {
                Spacer().frame(height: 70)
                Text("Your Nights")
                    .font(.system(size: 20, weight: .semibold))
                    .storyAppear(0.1)
                CountingNumber(target: review.nights, size: 120)
                Text("nights falling asleep to music")
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .storyAppear(0.5)
                if let title = review.sleepTopTitle {
                    Text(localized("What you put on most to sleep: %@", title))
                        .font(.system(size: 17))
                        .opacity(0.9)
                        .padding(.top, 8)
                        .lineLimit(3)
                        .storyAppear(0.8)
                }
                Spacer()
                Image(systemName: "moon.stars.fill")
                    .font(.system(size: 64))
                    .opacity(0.9)
                    .storyAppear(1.0)
                Spacer().frame(height: 70)
            }
            .padding(.horizontal, 30)
            .foregroundStyle(.white)
        }
    }
}

private struct RadioCard: View {
    let review: YearReview
    let accent: Color

    private var skipPercent: Int {
        let plays = max(review.counters.radioPlays, 1)
        return Int((Double(review.counters.radioSkips) / Double(plays) * 100).rounded())
    }

    var body: some View {
        ZStack {
            StoryBackground(color: accent)
            VStack(alignment: .leading, spacing: 8) {
                Spacer().frame(height: 70)
                Text("Sónar FM")
                    .font(.system(size: 20, weight: .semibold))
                    .storyAppear(0.1)
                let hours = review.counters.radioSeconds / 3600
                if hours >= 1 {
                    CountingNumber(target: Int(hours.rounded()), size: 110)
                    Text("hours of radio")
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .storyAppear(0.4)
                } else {
                    CountingNumber(target: review.counters.radioPlays, size: 110)
                    Text("songs on the radio")
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .storyAppear(0.4)
                }
                Text(localized("%d%% of the radio songs, skipped", skipPercent))
                    .font(.system(size: 17, weight: .medium))
                    .padding(.top, 10)
                    .storyAppear(0.7)
                if let request = review.topRequest {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Your favorite request:")
                            .font(.system(size: 15))
                            .opacity(0.85)
                        Text("“\(request)”")
                            .font(.system(size: 22, weight: .bold))
                            .lineLimit(3)
                    }
                    .padding(.top, 16)
                    .storyAppear(0.9)
                }
                Spacer()
                if let since = review.countersSince {
                    Text(localized("Counted since %@.", dateText(since, "dMMMM")))
                        .font(.system(size: 13))
                        .opacity(0.75)
                        .storyAppear(1.1)
                }
                Spacer().frame(height: 60)
            }
            .padding(.horizontal, 30)
            .foregroundStyle(.white)
        }
    }
}

// MARK: - Recorrido

struct YearStoryView: View {
    let review: YearReview
    @Environment(\.dismiss) private var dismiss
    @Environment(SettingsStore.self) private var settings
    @State private var index = 0
    @State private var shareImage: UIImage?

    private var kinds: [YearCardKind] { YearCardKind.cards(for: review) }

    var body: some View {
        GeometryReader { geometry in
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
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 40, height: 40)
                                .background(.black.opacity(0.25), in: Circle())
                        }
                        .accessibilityLabel("Close")
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    Spacer()
                    if let image = shareImage {
                        ShareLink(item: Image(uiImage: image), preview: SharePreview("Your Year in Sonar", image: Image(uiImage: image))) {
                            Label("Share", systemImage: "square.and.arrow.up")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 20)
                                .frame(height: 44)
                                .background(.black.opacity(0.3), in: Capsule())
                        }
                        .padding(.bottom, 24)
                    }
                }
                .padding(.top, max(geometry.safeAreaInsets.top, 54))
            }
            .gesture(
                DragGesture(minimumDistance: 40).onEnded { value in
                    if value.translation.height > 120 { dismiss() }
                }
            )
        }
        .ignoresSafeArea()
        .background(Color.black)
        .preferredColorScheme(.dark)
        .statusBarHidden()
        .onAppear { renderShare() }
        .onChange(of: index) { _, _ in renderShare() }
    }

    private var progressBars: some View {
        HStack(spacing: 4) {
            ForEach(0..<kinds.count, id: \.self) { position in
                Capsule()
                    .fill(.white.opacity(position <= index ? 0.95 : 0.3))
                    .frame(height: 3)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private func step(_ delta: Int) {
        let next = index + delta
        guard next >= 0 else { return }
        guard next < kinds.count else { dismiss(); return }
        withAnimation(.easeInOut(duration: 0.3)) { index = next }
    }

    /// El selector de tarjetas: cada una es su propia vista y aqui se devuelven borradas de tipo (ver la nota de arriba).
    private func cardView(_ kind: YearCardKind) -> AnyView {
        let accent = settings.accentColor
        switch kind {
        case .cover: return AnyView(CoverCard(review: review, accent: accent))
        case .hours: return AnyView(HoursCard(review: review, accent: Color(red: 0.86, green: 0.36, blue: 0.2)))
        case .song: return AnyView(SongCard(review: review, fallback: Color(red: 0.32, green: 0.28, blue: 0.7)))
        case .artists: return AnyView(ArtistsCard(review: review, fallback: Color(red: 0.6, green: 0.2, blue: 0.35)))
        case .nights: return AnyView(NightsCard(review: review, accent: Color(red: 0.1, green: 0.25, blue: 0.5)))
        case .radio: return AnyView(RadioCard(review: review, accent: Color(red: 0.72, green: 0.48, blue: 0.08)))
        }
    }

    /// La tarjeta que se ve ahora, como imagen para compartir (con los numeros ya en su valor final).
    private func renderShare() {
        let content = cardView(kinds[min(index, kinds.count - 1)])
            .environment(\.yearReviewStatic, true)
            .frame(width: 390, height: 780)
            .preferredColorScheme(.dark)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 3
        shareImage = renderer.uiImage
    }
}

// MARK: - Pantalla de entrada

struct YearReviewScreen: View {
    @Environment(SettingsStore.self) private var settings
    @State private var period: YearReviewPeriod = .thisYear
    @State private var review: YearReview?
    @State private var loading = true
    @State private var showStory = false

    var body: some View {
        List {
            Section {
                Picker("Period", selection: $period) {
                    ForEach(YearReviewPeriod.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }

            Section {
                if loading {
                    HStack { Spacer(); ProgressView(); Spacer() }
                } else if let review, review.hasData {
                    LabeledContent("Hours", value: "\(review.hours)")
                    LabeledContent("Plays", value: "\(review.plays)")
                    LabeledContent("Different Songs", value: "\(review.distinctSongs)")
                    Button { showStory = true } label: {
                        Label("See Your Year", systemImage: "sparkles").frame(maxWidth: .infinity, minHeight: 28)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(settings.accentColor)
                } else {
                    Text("Not enough listening yet to build this.")
                        .foregroundStyle(.secondary)
                }
            } footer: {
                if let first = review?.firstEvent {
                    Text(localized("Your listening history starts on %@.", dateText(first, "dMMMMy")))
                }
            }

            Section {
                NavigationLink(value: DetailRoute.tasteProfile) {
                    Label("What the Radio Knows About You", systemImage: "waveform.badge.magnifyingglass")
                }
            }
        }
        .sonarSettingsList()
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
