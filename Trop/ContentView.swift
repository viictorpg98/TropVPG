//
//  ContentView.swift
//  Trop
//
//  Created by 686udjie on 28/06/2026.
//

import Combine
import SwiftUI

struct ContentView: View {
    @Environment(SettingsStore.self) private var settings
    @State private var nowPlaying = NowPlaying.shared
    @State private var selectedTab = SettingsStore.shared.defaultTab
    @State private var isExpanded = false
    @State private var scrollState = MiniPlayerScrollState()

    var body: some View {
        TabView(selection: tabSelection) {
            Tab("Home", systemImage: "music.note.house.fill", value: 0) {
                withMiniPlayer(tab: 0) { HomeScreenView() }
            }

            Tab("Radio", systemImage: "dot.radiowaves.left.and.right", value: 4) {
                withMiniPlayer(tab: 4) { RadioScreenView() }
            }

            Tab("Library", systemImage: "music.note.square.stack", value: 1) {
                withMiniPlayer(tab: 1) { LibraryView() }
            }

            Tab("Explore", systemImage: "flame", value: 2) {
                withMiniPlayer(tab: 2) { ExploreView() }
            }

            Tab("Search", systemImage: "magnifyingglass", value: 3) {
                withMiniPlayer(tab: 3) { SearchView() }
            }
        }
        .tabBarMinimizeBehavior(.never)
            .background {
                backgroundLayer
            }
            .overlay {
                if isExpanded {
                    FullPlayerView(onCollapse: {
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                            isExpanded = false
                        }
                    })
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            // Los avisos van encima de todo, tambien del reproductor grande (antes la barra solo se veia en las pestañas).
            .overlay(alignment: .top) { PlaybackNoticeCard() }
            .environment(scrollState)
        .onAppear {
            AppRouter.shared.selectedTabIndex = selectedTab
            UserActivity.shared.install()
        }
        .onChange(of: isExpanded) { _, expanded in
            DiagLog.event("nav", expanded ? "abre el reproductor grande" : "cierra el reproductor grande")
        }
        .onChange(of: selectedTab) { oldValue, newValue in
            let tabName = newValue == 4 ? "Radio" : ["Inicio", "Biblioteca", "Explorar", "Buscar"][min(max(newValue, 0), 3)]
            DiagLog.event("nav", "pestana: \(tabName)", important: true)
            MixFeedbackStore.shared.dismissForActivity()
            // El chip Dormir solo cuenta con el Inicio a la vista: en otra pestaña lo que se ponga no enciende la sesion de dormir.
            if newValue != 0 { SleepSession.shared.sleepChipOpen = false }
            AppRouter.shared.selectedTabIndex = newValue
            if newValue == 3 { AppRouter.shared.previousTabIndex = oldValue }
        }
        .onReceive(AppRouter.shared.$tabRequest) { request in
            guard let request else { return }
            selectedTab = request
            AppRouter.shared.tabRequest = nil
        }
        .onReceive(AppRouter.shared.$activeRoute) { route in
            // A detail page was opened from an overlay: collapse the player so
            // the pushed page is visible underneath.
            if route != nil {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                    isExpanded = false
                }
            }
        }
        .onReceive(AppRouter.shared.$playerExpandToken.dropFirst()) { _ in
            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                isExpanded = true
            }
        }
        .simultaneousGesture(backSwipeGesture)
        // Si el reproductor se vacia (al terminar la sesion de dormir), el grande se cierra.
        .onChange(of: nowPlaying.isBarPresented) { _, presented in
            if !presented {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                    isExpanded = false
                }
            }
        }
        // Deslizar por la app quita el aviso de valorar la mezcla del mini.
        .simultaneousGesture(
            DragGesture(minimumDistance: 12)
                .onChanged { _ in MixFeedbackStore.shared.dismissForActivity() }
        )
    }

    /// La pestaña elegida. Volver a tocar la que ya esta no cambia el valor, pero si pasa por aqui.
    private var tabSelection: Binding<Int> {
        Binding(
            get: { selectedTab },
            set: { newValue in
                // Con una pantalla abierta encima, el primer toque solo vuelve a la portada (lo hace el sistema).
                if newValue == 0, selectedTab == 0, AppRouter.shared.homePath.isEmpty {
                    AppRouter.shared.homeReselectToken += 1
                }
                selectedTab = newValue
            }
        )
    }

    /// Barra del mini reproductor: rectangular, a ancho completo y justo encima de la barra de pestanas.
    private func withMiniPlayer<Content: View>(tab: Int, @ViewBuilder _ content: () -> Content) -> some View {
        content().safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                OfflineBanner()
                // Solo la pestaña activa lleva el mini (antes habia uno vivo por pestaña, y los ocultos tambien se
                // redibujaban durante una mezcla).
                if nowPlaying.isBarPresented, selectedTab == tab {
                    // Tras una mezcla (solo si no te estabas moviendo por la app) la pregunta sale justo encima del mini, centrada.
                    // Es un elemento sin alto: no mueve nada, y el aviso se dibuja hacia arriba desde el borde del mini.
                    Color.clear
                        .frame(height: 0)
                        .overlay(alignment: .bottom) {
                            if MixFeedbackStore.shared.showInMini, MixFeedbackStore.shared.pending != nil {
                                MixFeedbackPill()
                                    .padding(.bottom, 8)
                                    .transition(.scale(scale: 0.8, anchor: .bottom).combined(with: .opacity))
                            }
                        }
                        .zIndex(1)
                        .animation(
                            .spring(response: 0.35, dampingFraction: 0.85),
                            value: MixFeedbackStore.shared.showInMini && MixFeedbackStore.shared.pending != nil
                        )
                    MiniPlayerBarView(onExpand: expandPlayer)
                }
            }
            // Altura de lo que hay fijo encima de la barra de pestanas: las listas la usan como margen final. Solo la mide
            // la pestaña activa (las ocultas no deben pisar el valor).
            .background {
                GeometryReader { proxy in
                    let height = proxy.size.height
                    Color.clear
                        .onAppear { if selectedTab == tab { scrollState.insetHeight = height } }
                        .onChange(of: height) { _, newValue in
                            if selectedTab == tab { scrollState.insetHeight = newValue }
                        }
                        .onChange(of: selectedTab) { _, newTab in
                            if newTab == tab { scrollState.insetHeight = height }
                        }
                }
            }
        }
    }

    private func expandPlayer() {
        // Dismiss the keyboard before expanding the player so the reveal is visible on the first tap.
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder),
            to: nil,
            from: nil,
            for: nil
        )
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
            isExpanded = true
        }
    }

    private var backSwipeGesture: some Gesture {
        DragGesture(minimumDistance: 20)
            .onEnded { value in
                let isHorizontal = abs(value.translation.width) > abs(value.translation.height)
                guard !isExpanded,
                      value.startLocation.x <= 28,
                      isHorizontal,
                      value.translation.width > 80 else { return }

                let router = AppRouter.shared
                let depth = router.activePathDepth
                guard depth > 0 else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    guard !isExpanded, router.activePathDepth == depth else { return }
                    router.popActiveRoute()
                }
            }
    }

    @ViewBuilder
    private var backgroundLayer: some View {
        if settings.playerBackgroundStyle == .solid {
            Color.black.ignoresSafeArea()
        } else if let accent = nowPlaying.accentColor {
            accent
                .opacity(0.06)
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 0.8), value: nowPlaying.accentColor)
        }
    }
}

#Preview {
    ContentView()
}
