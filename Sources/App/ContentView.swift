import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var audio: AudioEngine

    private let labels = ["KICK", "SNARE", "HAT", "OPEN",
                          "A1", "C2", "D2", "E2",
                          "G2", "A2", "C3", "D3",
                          "E3", "G3", "A3", "C4"]
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 4)

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Text("SAMPLER").font(.system(.title2, design: .monospaced)).bold()
                Spacer()
                Text(String(format: "%.0f Hz · %.1f ms", audio.sampleRate, audio.bufferMs))
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            if let error = audio.errorMessage {
                Text(error).font(.caption).foregroundStyle(.red)
            }
            Spacer()
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(0..<16, id: \.self) { index in
                    PadView(label: labels[index], isDrum: index < 4) {
                        audio.trigger(pad: index)
                    }
                }
            }
        }
        .padding()
    }
}

/// Un pad qui se déclenche dès le contact du doigt, pas au relâchement.
struct PadView: View {
    let label: String
    let isDrum: Bool
    let action: () -> Void
    @State private var isPressed = false

    var body: some View {
        RoundedRectangle(cornerRadius: 10)
            .fill(isPressed ? Color.orange : (isDrum ? Color(white: 0.22) : Color(white: 0.15)))
            .aspectRatio(1, contentMode: .fit)
            .overlay(
                Text(label)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(isPressed ? .black : .white)
            )
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        if !isPressed {
                            isPressed = true
                            action()
                        }
                    }
                    .onEnded { _ in isPressed = false }
            )
    }
}
