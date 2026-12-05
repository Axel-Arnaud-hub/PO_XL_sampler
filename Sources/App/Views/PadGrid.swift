import SwiftUI
import UIKit

/// Ce qu'affiche un pad.
struct PadCellInfo: Equatable {
    enum Fill: Equatable { case empty, filled, soft, accent, white, red }
    enum Border: Equatable { case normal, accent, white }
    var label: String
    var sub: String = ""
    var fill: Fill = .empty
    var border: Border = .normal
    var bright = false
}

/// Grille 4x4 en UIKit : vrai multitouch, déclenchement au contact,
/// et aucune interférence avec les gestes SwiftUI du reste de l'écran.
final class PadGridUIView: UIView {
    var onDown: ((Int, Float) -> Void)?
    var onUp: ((Int) -> Void)?
    private var cells: [PadCellView] = []
    private var touchPads: [ObjectIdentifier: Int] = [:]
    private var infos: [PadCellInfo] = []
    private var accent: UIColor = .white

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        for _ in 0..<16 {
            let cell = PadCellView()
            cell.isUserInteractionEnabled = false
            addSubview(cell)
            cells.append(cell)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) non utilisé") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let gap: CGFloat = 8
        let size = (min(bounds.width, bounds.height) - gap * 3) / 4
        for (i, cell) in cells.enumerated() {
            let row = CGFloat(i / 4), col = CGFloat(i % 4)
            cell.frame = CGRect(x: col * (size + gap), y: row * (size + gap), width: size, height: size)
        }
    }

    func update(infos newInfos: [PadCellInfo], accent newAccent: UIColor) {
        let accentChanged = newAccent != accent
        accent = newAccent
        for i in 0..<min(16, newInfos.count) {
            if accentChanged || i >= infos.count || infos[i] != newInfos[i] {
                cells[i].apply(newInfos[i], accent: accent)
            }
        }
        infos = newInfos
    }

    private func padAt(_ point: CGPoint) -> Int? {
        cells.firstIndex { $0.frame.insetBy(dx: -3, dy: -3).contains(point) }
    }

    private func isHeld(_ pad: Int) -> Bool { touchPads.values.contains(pad) }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let point = touch.location(in: self)
            guard let pad = padAt(point) else { continue }
            let alreadyHeld = isHeld(pad)
            touchPads[ObjectIdentifier(touch)] = pad
            cells[pad].setPressed(true, accent: accent)
            let cell = cells[pad].frame
            let y = Float((point.y - cell.minY) / max(1, cell.height))
            if !alreadyHeld { onDown?(pad, 1 - 0.7 * min(1, max(0, y))) }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { release(touches) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { release(touches) }

    private func release(_ touches: Set<UITouch>) {
        for touch in touches {
            guard let pad = touchPads.removeValue(forKey: ObjectIdentifier(touch)) else { continue }
            if !isHeld(pad) {
                cells[pad].setPressed(false, accent: accent)
                onUp?(pad)
            }
        }
    }
}

final class PadCellView: UIView {
    private let label = UILabel()
    private let sub = UILabel()
    private var info = PadCellInfo(label: "")
    private var pressed = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = 14
        layer.cornerCurve = .continuous
        label.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
        label.textAlignment = .center
        label.numberOfLines = 2
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.6
        sub.font = .monospacedSystemFont(ofSize: 9, weight: .regular)
        sub.textAlignment = .center
        addSubview(label)
        addSubview(sub)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) non utilisé") }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = bounds.insetBy(dx: 6, dy: 14)
        sub.frame = CGRect(x: 4, y: bounds.height - 18, width: bounds.width - 8, height: 12)
    }

    func apply(_ newInfo: PadCellInfo, accent: UIColor) {
        info = newInfo
        label.text = info.label
        sub.text = info.sub
        redraw(accent: accent)
    }

    func setPressed(_ on: Bool, accent: UIColor) {
        pressed = on
        redraw(accent: accent)
    }

    private func redraw(accent: UIColor) {
        var bg: UIColor
        var darkText = false
        switch info.fill {
        case .empty: bg = UIColor(white: 0.05, alpha: 1)
        case .filled: bg = UIColor(white: 0.11, alpha: 1)
        case .soft: bg = accent.withAlphaComponent(0.25)
        case .accent: bg = accent; darkText = true
        case .white: bg = UIColor(white: 0.9, alpha: 1); darkText = true
        case .red: bg = UIColor(red: 1, green: 0.23, blue: 0.19, alpha: 1); darkText = true
        }
        if pressed {
            bg = accent
            darkText = true
        }
        backgroundColor = bg
        switch info.border {
        case .normal:
            layer.borderColor = UIColor(white: 0.15, alpha: 1).cgColor
            layer.borderWidth = 1
        case .accent:
            layer.borderColor = accent.cgColor
            layer.borderWidth = 2
        case .white:
            layer.borderColor = UIColor(white: 0.9, alpha: 1).cgColor
            layer.borderWidth = 2
        }
        let textColor: UIColor = darkText ? .black : (info.bright ? UIColor(white: 0.94, alpha: 1) : UIColor(white: 0.42, alpha: 1))
        label.textColor = textColor
        sub.textColor = textColor.withAlphaComponent(0.7)
    }
}

struct PadGrid: UIViewRepresentable {
    let infos: [PadCellInfo]
    let accent: UIColor
    let onDown: (Int, Float) -> Void
    let onUp: (Int) -> Void

    func makeUIView(context: Context) -> PadGridUIView {
        PadGridUIView(frame: .zero)
    }

    func updateUIView(_ view: PadGridUIView, context: Context) {
        view.onDown = onDown
        view.onUp = onUp
        view.update(infos: infos, accent: accent)
    }
}

/// Calcule l'affichage des 16 pads selon le mode. Seule vue qui observe l'état "live".
struct PadGridContainer: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var live: LiveState

    var body: some View {
        PadGrid(infos: (0..<16).map { info($0) }, accent: state.accent.uiColor) { index, velocity in
            state.padDown(index, velocity: velocity)
        } onUp: { index in
            state.padUp(index)
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private func info(_ index: Int) -> PadCellInfo {
        _ = state.stepsVersion
        _ = live.stepsTick
        let pad = state.padIndex(index)
        let cfg = state.project.pads[pad]
        let sounding = live.activeMask & (1 << UInt32(index)) != 0
        switch state.mode {
        case .sounds:
            if state.recordingPad == pad { return PadCellInfo(label: "● rec", fill: .red) }
            let has = cfg.hasContent
            return PadCellInfo(label: has ? cfg.name : "\(index + 1)",
                               sub: cfg.bass != nil ? "basse" : (cfg.kick != nil ? "kick" : (cfg.kind == .drum ? "▪︎ batterie" : "♪")),
                               fill: sounding ? .soft : (has ? .filled : .empty),
                               border: pad == state.selectedPad ? .accent : .normal,
                               bright: has)
        case .play:
            let sel = state.selected
            if sel.kind == .drum {
                let n = max(1, sel.slices.count)
                return PadCellInfo(label: "\(index % n + 1)", sub: index < n ? "chop" : "",
                                   fill: index < n ? .filled : .empty, bright: index < n)
            }
            let semis = state.keySemitones(index)
            let isRoot = (semis - state.project.scaleRoot) % 12 == 0
            return PadCellInfo(label: state.noteLabel(semis), fill: isRoot ? .soft : .filled, bright: true)
        case .steps:
            let step = state.page * Layout.padsPerBank + index
            let inRange = step < state.patternLength
            let on = inRange && state.stepVelocity(pad: state.selectedPad, step: step) > 0
            let isCurrent = state.isPlaying && live.currentStep == step && live.playingPattern == state.pattern
            var sub = ""
            if on {
                let note = state.stepNote(pad: state.selectedPad, step: step)
                sub = state.selected.kind == .drum ? "chop \(note + 1)" : state.noteLabel(note)
            }
            var cell = PadCellInfo(label: "\(step + 1)", sub: sub,
                                   fill: on ? .accent : (inRange ? .filled : .empty),
                                   bright: inRange && step % 4 == 0)
            if isCurrent { cell.border = .white; if !on { cell.fill = .soft } }
            return cell
        case .fx:
            return PadCellInfo(label: fxNames[index], fill: .filled, bright: true)
        case .mix:
            let name = cfg.hasContent ? cfg.name : "\(index + 1)"
            if cfg.soloed { return PadCellInfo(label: name, sub: "solo", fill: .accent) }
            if cfg.muted { return PadCellInfo(label: name, sub: "mute", fill: .empty) }
            return PadCellInfo(label: name, fill: sounding ? .soft : (cfg.hasContent ? .filled : .empty),
                               bright: cfg.hasContent)
        case .patterns:
            let order = state.project.chain.enumerated().filter { $0.element == index }.map { "\($0.offset + 1)" }
            let playing = state.isPlaying && live.playingPattern == index
            return PadCellInfo(label: "p\(index + 1)",
                               sub: order.isEmpty ? "" : "#" + order.joined(separator: " "),
                               fill: playing ? .soft : .filled,
                               border: state.pattern == index ? .accent : .normal,
                               bright: true)
        }
    }
}
