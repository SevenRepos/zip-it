import SwiftUI

/// Bank accent: amazing-button-component (EncryptButton) pattern rebuilt
/// native — scramble-build label, gradient glow, traveling gradient border.
/// Touch-driven instead of hover, per house integration notes.
struct ScrambleLabel: View {
    let text: String
    var active: Bool = false
    @State private var display: String = ""
    @State private var runID = 0

    private let glyphs = Array("!@#$%^&*():{};|,.<>/?ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")

    var body: some View {
        Text(display.isEmpty ? text : display)
            .font(.headline.monospaced())
            .onAppear { scramble() }
            .onChange(of: text) { _, _ in scramble() }
            .onChange(of: active) { _, _ in scramble() }
    }

    private func scramble() {
        runID += 1
        let id = runID
        let target = Array(text)
        Task {
            for step in 0...(target.count * 3) {
                guard id == runID else { return }
                let resolved = step / 3
                display = String(target.enumerated().map { index, char in
                    if index < resolved || char == " " { return char }
                    return glyphs.randomElement() ?? char
                })
                try? await Task.sleep(nanoseconds: 30_000_000)
            }
            display = text
        }
    }
}

struct FlexGlow: ViewModifier {
    @State private var rotate = false

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: 28)
                    .fill(LinearGradient(colors: [.blue, .purple, .cyan],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .blur(radius: 18)
                    .opacity(0.55)
                    .padding(2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 28)
                    .strokeBorder(
                        AngularGradient(colors: [.cyan, .purple, .blue, .cyan],
                                        center: .center,
                                        angle: .degrees(rotate ? 360 : 0)),
                        lineWidth: 1.5
                    )
                    .opacity(0.8)
            )
            .onAppear {
                withAnimation(.linear(duration: 6).repeatForever(autoreverses: false)) {
                    rotate = true
                }
            }
    }
}

extension View {
    func flexGlow() -> some View { modifier(FlexGlow()) }
}
