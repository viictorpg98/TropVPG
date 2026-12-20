//
//  PlaybackNotice.swift
//  Trop
//

import Observation
import SwiftUI

/// Aviso breve cuando algo no se puede reproducir. Antes un fallo solo quedaba en el registro y,
/// para quien usa la app, parecia que "no pasaba nada" al pulsar.
@Observable
@MainActor
final class PlaybackNotice {
    static let shared = PlaybackNotice()

    private(set) var message: String?
    private(set) var style: Style = .info

    /// El tipo de aviso: decide el icono y su color.
    enum Style {
        case info, error, success, sleep, radio

        var symbol: String {
            switch self {
            case .info: "info.circle.fill"
            case .error: "exclamationmark.triangle.fill"
            case .success: "checkmark.circle.fill"
            case .sleep: "moon.stars.fill"
            case .radio: "dot.radiowaves.left.and.right"
            }
        }

        var color: Color {
            switch self {
            case .info: SonarPalette.blue
            case .error: SonarPalette.coral
            case .success: SonarPalette.green
            case .sleep: SonarPalette.purple
            case .radio: SonarPalette.pink
            }
        }
    }
    /// Texto del boton del aviso (por ejemplo "Go to Downloads"); `nil` si no lleva boton.
    private(set) var actionTitle: String?
    @ObservationIgnored private var action: (() -> Void)?
    @ObservationIgnored private var hideTask: Task<Void, Never>?

    private init() {}

    func show(_ text: String, style: Style = .info, actionTitle: String? = nil, duration: Double = 6, action: (() -> Void)? = nil) {
        message = text
        self.style = style
        self.actionTitle = actionTitle
        self.action = action
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            self?.message = nil
            self?.actionTitle = nil
            self?.action = nil
        }
    }

    func dismiss() {
        hideTask?.cancel()
        message = nil
        actionTitle = nil
        action = nil
    }

    /// Se pulso el boton del aviso: se cierra y se hace lo que proponia.
    func performAction() {
        let pending = action
        dismiss()
        pending?()
    }
}

/// La tarjeta del aviso: flota arriba, por encima de todo (tambien del reproductor grande), con el icono y el color de su tipo.
/// Se quita tocandola o deslizandola hacia arriba.
struct PlaybackNoticeCard: View {
    @State private var notice = PlaybackNotice.shared
    @State private var drag: CGFloat = 0

    var body: some View {
        Group {
            if let message = notice.message {
                let tint = notice.style.color
                HStack(spacing: 12) {
                    IconTile(symbol: notice.style.symbol, color: tint, size: 34)
                    Text(message)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let actionTitle = notice.actionTitle {
                        Button(action: { notice.performAction() }, label: {
                            Text(LocalizedStringKey(actionTitle))
                                .font(.footnote.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(Capsule().fill(tint))
                        })
                        .buttonStyle(PressableButtonStyle())
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(tint.opacity(0.35), lineWidth: 1))
                .shadow(color: .black.opacity(0.28), radius: 14, y: 6)
                .padding(.horizontal, 14)
                .padding(.top, 6)
                .offset(y: drag)
                .contentShape(Rectangle())
                .onTapGesture { notice.dismiss() }
                .gesture(
                    DragGesture(minimumDistance: 8)
                        .onChanged { drag = min(0, $0.translation.height) }
                        .onEnded { value in
                            if value.translation.height < -20 { notice.dismiss() }
                            drag = 0
                        }
                )
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.38, dampingFraction: 0.82), value: notice.message)
        .onChange(of: notice.message) { _, new in
            if new != nil { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        }
    }
}
