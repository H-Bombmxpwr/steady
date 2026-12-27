//
//  PrivacyShieldView.swift
//  75
//
//  Created by Hunter Baisden on 9/4/25.
//

import SwiftUI

/// The icon that's on the home screen, so opening the app looks like the icon
/// you tapped.
struct BrandMark: View {
    var size: CGFloat = 88
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.23, style: .continuous)
        Image(AppIconOption.preview(.current, dark: scheme == .dark))
            .resizable()
            .frame(width: size, height: size)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
    }
}

/// The launch and app-switcher backdrop, in the colours of the chosen app icon
/// rather than the accent. Optionally shows a progress bar.
struct BrandSplashView: View {
    var showProgress = false
    var progress: Double = 0

    private var accents: (Color, Color) { (AppIconOption.current?.palette ?? .emerald).accents }

    var body: some View {
        let gradient = LinearGradient(colors: [accents.0, accents.1], startPoint: .topLeading, endPoint: .bottomTrailing)
        ZStack {
            GeometryReader { geo in SkyBackdrop(horizon: geo.size.height * 0.68, accents: accents) }
                .ignoresSafeArea()

            VStack(spacing: 20) {
                BrandMark(size: 92)
                    .shadow(color: accents.1.opacity(0.35), radius: 24, y: 6)
                Text("Steady")
                    .font(Theme.readout(34))
                    .foregroundStyle(gradient)
                if showProgress {
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.surface2)
                        Capsule().fill(gradient)
                            .frame(width: 190 * max(0, min(1, progress)))
                    }
                    .frame(width: 190, height: 6)
                    .padding(.top, 4)
                }
            }
        }
    }
}

/// Cold-launch loading screen: the brand backdrop plus a progress bar that
/// fills while the store and first queries settle, then fades into the app.
struct LaunchLoadingView: View {
    var onDone: () -> Void
    @State private var progress: Double = 0

    var body: some View {
        BrandSplashView(showProgress: true, progress: progress)
            .task {
                withAnimation(.easeInOut(duration: 0.9)) { progress = 1 }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                onDone()
            }
    }
}

/// Shown over the app in the app switcher / when backgrounded, so nothing
/// private is readable in the multitasking preview. Deliberately NOT a lock
/// screen — it's the same branded cover as launch (the photo lock is the
/// only thing that actually locks).
struct PrivacyShieldView: View {
    var body: some View {
        BrandSplashView()
    }
}
