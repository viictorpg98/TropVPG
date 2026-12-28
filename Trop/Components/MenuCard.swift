//
//  MenuCard.swift
//  Trop
//
// Created by 686udjie on 12/09/2026.
//

import SwiftUI

/// Standard chrome for menu sheets: NavigationStack + padded card column on
/// the grouped background with medium/large detents and a drag indicator.
/// Content needing `navigationDestination` should wrap itself in a `Group`
/// carrying that modifier (it must live inside the NavigationStack).
struct SheetChrome<Content: View>: View {
    let content: Content
    /// Color de fondo (el de la carátula, oscurecido, en el menu de una cancion); sin el, el fondo normal.
    var tint: Color?

    init(tint: Color? = nil, @ViewBuilder content: () -> Content) {
        self.tint = tint
        self.content = content()
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    content
                }
                .padding(16)
            }
            .background(tint ?? Color(.systemBackground))
            .animation(.easeInOut(duration: 0.4), value: tint)
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

/// Colores de cada grupo de un menu (propios, no el de acento).
enum MenuColor {
    static let listen = SonarPalette.blue
    static let goTo = SonarPalette.purple
    static let adjust = SonarPalette.amber
    static let danger = SonarPalette.coral
}

/// Cabecera de una hoja de menu: caratula (o un icono de color), titulo y una linea debajo.
struct MenuHeader: View {
    var thumbnailUrl: String?
    var symbol: String?
    var symbolColor: Color = SonarPalette.purple
    let title: String
    let subtitle: String
    var round: Bool = false
    var loading: Bool = false

    var body: some View {
        HStack(spacing: 14) {
            if let symbol {
                IconTile(symbol: symbol, color: symbolColor, size: 60)
            } else {
                AsyncImageView(url: thumbnailUrl)
                    .frame(width: 60, height: 60)
                    .clipShape(RoundedRectangle(cornerRadius: round ? 30 : 10, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 3) {
                MarqueeText(text: title, font: .headline, frameHeight: 24, textColor: .primary)
                HStack(spacing: 6) {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if loading {
                        ProgressView()
                            .controlSize(.mini)
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.bottom, 4)
    }
}

/// Uno de los botones grandes de arriba (Me gusta, Descargar...). Encendido se rellena de su color.
struct MenuTile: View {
    let icon: String
    let label: String
    var color: Color
    var isOn: Bool = false
    var enabled: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(isOn ? Color.white : color)
                    .frame(height: 24)
                Text(LocalizedStringKey(label))
                    .font(.system(size: 11))
                    .foregroundStyle(isOn ? Color.white : Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(isOn ? color : Color.primary.opacity(0.08))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
    }
}

/// Grupo de filas del menu: una tarjeta redondeada, con su rotulo encima si lo tiene.
struct MenuCard<Content: View>: View {
    var title: String?
    let content: Content

    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title {
                Text(LocalizedStringKey(title))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
            }
            VStack(spacing: 0) {
                content
            }
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.primary.opacity(0.08))
            )
        }
    }
}

/// Tappable menu row: colored icon + title + optional subtitle.
struct MenuRow: View {
    let icon: String
    let title: String
    var subtitle: String?
    var destructive: Bool = false
    var color: Color?
    var busy: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            MenuRowLabel(icon: icon, title: title, subtitle: subtitle, destructive: destructive, color: color, busy: busy)
        }
        .buttonStyle(.plain)
    }
}

/// The label half of `MenuRow`, for rows embedded in a `NavigationLink`.
struct MenuRowLabel: View {
    @Environment(\.settingsStore) private var settings

    let icon: String
    let title: String
    var subtitle: String?
    var destructive: Bool = false
    var color: Color?
    var busy: Bool = false

    var body: some View {
        HStack(spacing: DesignTokens.menuRowSpacing) {
            if busy {
                ProgressView()
                    .frame(width: 26)
            } else {
                Image(systemName: icon)
                    .font(.system(size: 18))
                    .foregroundStyle(destructive ? Color.red : (color ?? settings.accentColor))
                    .frame(width: 26)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(LocalizedStringKey(title))
                    .font(.body)
                    .foregroundStyle(destructive ? Color.red : Color.primary)
                if let subtitle, !subtitle.isEmpty {
                    Text(LocalizedStringKey(subtitle))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer()
        }
        .padding(.horizontal, DesignTokens.screenHPadding)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }
}

/// "Iniciar radio", con el ajuste de la radio en un icono a la derecha.
struct MenuRadioRow: View {
    let start: () -> Void
    let customize: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            MenuRow(icon: "dot.radiowaves.left.and.right", title: "Start Radio", color: MenuColor.listen, action: start)
            Button(action: customize) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 17))
                    .foregroundStyle(.secondary)
                    .frame(width: 48, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Customize Radio")
            .padding(.trailing, 6)
        }
    }
}
