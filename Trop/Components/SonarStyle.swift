//
//  SonarStyle.swift
//  Trop
//
//  Las piezas de color que comparte toda la app: la paleta, el cuadradito con icono de color (Ajustes, accesos del Inicio...) y el degradado que
//  se saca de un color. Son colores PROPIOS, no el de acento: con el modo neutro (acento blanco o gris) el resto de la app sigue siendo neutra,
//  pero los iconos y las tarjetas conservan su color.
//

import SwiftUI

enum SonarPalette {
    static let pink = Color(red: 0.93, green: 0.30, blue: 0.50)
    static let blue = Color(red: 0.22, green: 0.52, blue: 0.95)
    static let green = Color(red: 0.12, green: 0.68, blue: 0.48)
    static let amber = Color(red: 0.93, green: 0.58, blue: 0.10)
    static let purple = Color(red: 0.45, green: 0.38, blue: 0.90)
    static let coral = Color(red: 0.92, green: 0.38, blue: 0.24)
    static let teal = Color(red: 0.10, green: 0.62, blue: 0.72)
    static let slate = Color(red: 0.42, green: 0.46, blue: 0.54)

    static let all: [Color] = [pink, blue, green, amber, purple, coral, teal]

    /// Un color estable para un texto (el mismo texto da siempre el mismo color, en cualquier arranque).
    static func color(for key: String) -> Color {
        var sum = 7
        for scalar in key.unicodeScalars {
            sum = (sum &* 31 &+ Int(scalar.value)) & 0x7fffffff
        }
        return all[sum % all.count]
    }

    /// Del color claro al color pleno: el relleno de los iconos y las tarjetas.
    static func gradient(_ color: Color) -> LinearGradient {
        LinearGradient(
            colors: [color.mix(with: .white, by: 0.16), color.mix(with: .black, by: 0.18)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

/// Un cuadradito redondeado de color con un icono blanco dentro (como los de los Ajustes de iOS).
struct IconTile: View {
    let symbol: String
    var color: Color
    var size: CGFloat = 30

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.52, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(SonarPalette.gradient(color), in: RoundedRectangle(cornerRadius: size * 0.27, style: .continuous))
    }
}

/// Una lunita morada junto a la cancion mientras la sesion de dormir esta en marcha (el mini reproductor y el grande). Apagada no ocupa nada.
struct SleepMoonBadge: View {
    /// En el reproductor grande, tocarla termina la sesion. En el mini no: ahi el toque abre el reproductor.
    private let endsSessionOnTap: Bool
    @ObservedObject private var session = SleepSession.shared

    init(endsSessionOnTap: Bool = false) {
        self.endsSessionOnTap = endsSessionOnTap
    }

    var body: some View {
        if session.isActive {
            if endsSessionOnTap {
                Button {
                    session.endAndClearPlayer(from: "luna del reproductor")
                } label: {
                    moon
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("End Sleep Session")
            } else {
                moon
                    .padding(.trailing, 6)
                    .accessibilityLabel("Sleep Session")
            }
        }
    }

    private var moon: some View {
        Image(systemName: "moon.stars.fill")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(Capsule().fill(SonarPalette.purple))
    }
}
