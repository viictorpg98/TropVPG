//
//  UpdateButton.swift
//  Trop
//
//  El icono de "version nueva" en la cabecera del Inicio (ver UpdateChecker) y lo que se abre al tocarlo.
//

import SwiftUI
import UIKit

struct UpdateButton: View {
    @State private var checker = UpdateChecker.shared
    @State private var showSheet = false

    var body: some View {
        // El contenedor esta siempre: de el cuelga la hoja.
        HStack(spacing: 0) {
            if checker.newBuild != nil {
                Button {
                    showSheet = true
                } label: {
                    Image(systemName: "arrow.down.circle")
                        .font(.title3)
                        .foregroundStyle(SonarPalette.green)
                        .overlay(alignment: .topTrailing) {
                            Circle()
                                .fill(SonarPalette.green)
                                .frame(width: 8, height: 8)
                                .offset(x: 2, y: -2)
                        }
                        .frame(minWidth: 36, minHeight: 32)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("New version available")
            }
        }
        .sheet(isPresented: $showSheet) {
            UpdateSheet()
        }
    }
}

private struct UpdateSheet: View {
    @State private var checker = UpdateChecker.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 40))
                .foregroundStyle(SonarPalette.green)
            VStack(spacing: 2) {
                Text(String(format: NSLocalizedString("Version %d is ready", comment: ""), checker.newBuild ?? 0))
                    .font(.headline)
                Text(String(format: NSLocalizedString("You have %d", comment: ""), checker.installedBuild))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Button {
                dismiss()
                checker.install()
            } label: {
                Text("Install")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity, minHeight: 28)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .tint(SonarPalette.green)
            Text("Sonar closes itself to install it. SideStore needs its VPN on, as usual.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .presentationDetents([.height(290)])
    }
}
