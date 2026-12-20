//
//  HomeHeroView.swift
//  Trop
//
//  La parte de color del Inicio: la tarjeta grande de "Para ti" (la mezcla de siempre, con su radio) y cuatro accesos
//  (Mezclar tus Me gusta, Dormir, Radio, Tu año). Va encima de las secciones de YouTube Music, que se quedan como estaban.
//

import SwiftUI

struct HomeHeroView: View {
    @ObservedObject private var router = AppRouter.shared
    @State private var starting = false
    @ObservedObject private var sleep = SleepSession.shared
    /// "Dormir" abre el chip Dormir del Inicio (el de las canciones de dormir y sus radios), no la lista de la sesion.
    var onSleep: () -> Void = {}

    var body: some View {
        VStack(spacing: 10) {
            forYouCard
            HStack(spacing: 10) {
                shortcut("Shuffle", symbol: "shuffle", color: SonarPalette.pink) {
                    Task { _ = await SonarMix.playLiked() }
                }
                shortcut("Sleep", symbol: "moon.stars.fill", color: SonarPalette.purple, active: sleep.isActive) {
                    onSleep()
                }
                shortcut("Radio", symbol: "dot.radiowaves.left.and.right", color: SonarPalette.blue) {
                    router.tabRequest = 4
                }
                shortcut("Your Year", symbol: "sparkles", color: SonarPalette.amber) {
                    router.homePath.append(DetailRoute.yearInReview)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 10)
    }

    private var forYouCard: some View {
        Button {
            guard !starting else { return }
            starting = true
            Task {
                _ = await SonarMix.start()
                starting = false
            }
        } label: {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("For You")
                        .font(.system(size: 28, weight: .black, design: .rounded))
                    Text("Your mix and its radio")
                        .font(.subheadline.weight(.medium))
                        .opacity(0.9)
                }
                Spacer(minLength: 8)
                ZStack {
                    Circle().fill(Color.white)
                    if starting {
                        ProgressView().tint(SonarPalette.purple)
                    } else {
                        Image(systemName: "play.fill")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(SonarPalette.purple)
                            .offset(x: 2)
                    }
                }
                .frame(width: 56, height: 56)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 20)
            .padding(.vertical, 22)
            // Los circulos van en un overlay del degradado: asi no cambian el tamano de la tarjeta (antes la hacian mas alta que su contenido).
            .background(
                LinearGradient(
                    colors: [SonarPalette.purple, SonarPalette.pink, SonarPalette.coral],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
                .overlay {
                    ZStack {
                        Circle().fill(Color.white.opacity(0.16)).frame(width: 180, height: 180).offset(x: 110, y: -50)
                        Circle().fill(Color.white.opacity(0.10)).frame(width: 120, height: 120).offset(x: -150, y: 60)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            )
        }
        .buttonStyle(PressableButtonStyle())
    }

    /// `active`: el acceso esta "encendido" (la sesion de dormir en marcha): se rellena de color y pone "On".
    private func shortcut(_ title: LocalizedStringKey, symbol: String, color: Color, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                if active {
                    Image(systemName: symbol)
                        .font(.system(size: 23, weight: .semibold))
                        .foregroundStyle(color)
                        .frame(width: 44, height: 44)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else {
                    IconTile(symbol: symbol, color: color, size: 44)
                }
                Text(active ? "On" : title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(active ? Color.white : Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(active ? AnyShapeStyle(SonarPalette.gradient(color)) : AnyShapeStyle(color.opacity(0.14)))
            )
        }
        .buttonStyle(PressableButtonStyle())
    }
}
