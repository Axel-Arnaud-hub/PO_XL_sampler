import SwiftUI

/// Ce qu'affiche un pad selon le mode.
struct PadCellInfo {
    var label: String
    var sub: String = ""
    var color: Color
    var outlined = false
}

struct PadGridView: View {
    @EnvironmentObject private var state: AppState
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)

    var body: some View {
        // stepsVersion est lu pour redessiner quand les pas changent
        let _ = state.stepsVersion
        LazyVGrid(columns: columns, spacing: 8) {
            ForEach(0..<Layout.padsPerBank, id: \.self) { index in
                PadCell(info: info(index)) { velocity in
                    state.padDown(index, velocity: state.velocityByPosition ? velocity : 1)
                } onUp: {
                    state.padUp(index)
                }
            }
        }
    }

    private func info(_ index: Int) -> PadCellInfo {
        let pad = state.padIndex(index)
        let cfg = state.project.pads[pad]
        let sounding = state.activePads & (1 << UInt32(index)) != 0
        switch state.mode {
        case .play:
            if state.recordingPad == pad {
                return PadCellInfo(label: "● REC", color: .red, outlined: true)
            }
            let base: Color = cfg.sampleFile != nil ? Color(white: 0.24) : Color(white: 0.11)
            return PadCellInfo(label: cfg.sampleFile != nil ? cfg.name : "\(index + 1)",
                               sub: state.samplingArmed ? "maintenir" : "",
                               color: sounding ? Color.orange.opacity(0.55) : base,
                               outlined: pad == state.selectedPad)
        case .steps:
            let step = state.page * Layout.padsPerBank + index
            let inRange = step < state.patternLength
            let on = inRange && state.stepVelocity(pad: state.selectedPad, step: step) > 0
            let isCurrent = state.isPlaying && state.currentStep == step && state.playingPattern == state.pattern
            var color: Color = inRange ? Color(white: 0.13) : Color(white: 0.05)
            if on { color = Color.orange.opacity(0.85) }
            if isCurrent { color = on ? Color.yellow : Color(white: 0.4) }
            return PadCellInfo(label: "\(step + 1)", color: color, outlined: step % 4 == 0 && inRange)
        case .keys:
            let n = state.project.scaleType.intervals.count
            return PadCellInfo(label: state.keyLabel(index),
                               color: index % n == 0 ? Color.blue.opacity(0.55) : Color.blue.opacity(0.25))
        case .fx:
            return PadCellInfo(label: fxNames[index], color: Color.purple.opacity(0.3))
        case .mix:
            if cfg.soloed { return PadCellInfo(label: cfg.name.isEmpty ? "\(index + 1)" : cfg.name, sub: "SOLO", color: .yellow.opacity(0.6)) }
            if cfg.muted { return PadCellInfo(label: cfg.name.isEmpty ? "\(index + 1)" : cfg.name, sub: "MUTE", color: Color(white: 0.06)) }
            return PadCellInfo(label: cfg.name.isEmpty ? "\(index + 1)" : cfg.name,
                               color: sounding ? Color.green.opacity(0.6) : Color.green.opacity(cfg.sampleFile != nil ? 0.3 : 0.1))
        case .patterns:
            let inChain = state.project.chain.enumerated().filter { $0.element == index }.map { "\($0.offset + 1)" }
            let playing = state.isPlaying && state.playingPattern == index
            return PadCellInfo(label: "P\(index + 1)",
                               sub: inChain.isEmpty ? "" : "#" + inChain.joined(separator: ","),
                               color: playing ? Color.orange.opacity(0.7) : Color(white: 0.16),
                               outlined: state.pattern == index)
        }
    }
}

/// Un pad : se déclenche au contact du doigt (pas au relâchement).
/// La position verticale du toucher donne la vélocité (haut = fort).
struct PadCell: View {
    let info: PadCellInfo
    let onDown: (Float) -> Void
    let onUp: () -> Void
    @State private var pressed = false

    var body: some View {
        GeometryReader { geo in
            RoundedRectangle(cornerRadius: 10)
                .fill(pressed ? Color.orange : info.color)
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(info.outlined ? Color.white.opacity(0.8) : Color.clear, lineWidth: 2)
                )
                .overlay(
                    VStack(spacing: 2) {
                        Text(info.label)
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .lineLimit(2)
                            .minimumScaleFactor(0.6)
                            .multilineTextAlignment(.center)
                        if !info.sub.isEmpty {
                            Text(info.sub)
                                .font(.system(size: 9, design: .monospaced))
                                .opacity(0.7)
                        }
                    }
                    .padding(4)
                    .foregroundStyle(pressed ? Color.black : Color.white)
                )
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard !pressed else { return }
                            pressed = true
                            let y = Float(value.startLocation.y / max(1, geo.size.height))
                            onDown(1 - 0.7 * min(1, max(0, y)))
                        }
                        .onEnded { _ in
                            pressed = false
                            onUp()
                        }
                )
        }
        .aspectRatio(1, contentMode: .fit)
    }
}
