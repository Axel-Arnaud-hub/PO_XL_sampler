import SwiftUI
import UIKit

/// Ce qu'affiche un pad.
struct PadCellInfo: Equatable {
    enum Fill: Equatable { case empty, filled, soft, accent, white, red }
    enum Border: Equatable { case normal, accent, white }
    var label: String
    var sub: String = ""
    var tag: String = ""
    var fill: Fill = .empty
    var border: Border = .normal
    var bright = false
    var poly = 1     // pad polyphonique : nombre de points affichés
    var voices = 0   // points allumés = voix qui sonnent
    var level: Float? = nil  // fx à intensité réglable : jauge (0…1)
}

/// Grille 4x4 en UIKit : vrai multitouch, déclenchement au contact,
/// et aucune interférence avec les gestes SwiftUI du reste de l'écran.
final class PadGridUIView: UIView {
    var onDown: ((Int, Float) -> Void)?
    var onUp: ((Int) -> Void)?
    /// Mode pas : le tap se déclenche au relâché, et un appui long ouvre les réglages du pas.
    var onLongPress: ((Int) -> Void)?
    var tapOnRelease = false
    var hapticsOn = true
    /// Pads dont l'intensité se règle en glissant le doigt (mode fx).
    var dragPads: Set<Int> = []
    var levelFor: ((Int) -> Float)?
    var onLevel: ((Int, Float, Bool) -> Void)?
    private struct Drag { let pad: Int; let startY: CGFloat; let start: Float; var value: Float }
    private var drags: [ObjectIdentifier: Drag] = [:]
    private let tick = UISelectionFeedbackGenerator()
    private var pressTimers: [ObjectIdentifier: Timer] = [:]
    private var longPressed: Set<ObjectIdentifier> = []
    private var downVelocity: [ObjectIdentifier: Float] = [:]
    private let haptic = UIImpactFeedbackGenerator(style: .rigid)
    private var cells: [PadCellView] = []
    private var touchPads: [ObjectIdentifier: Int] = [:]
    private var infos: [PadCellInfo] = []
    private var accent: UIColor = .white

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        haptic.prepare()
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
        let gap: CGFloat = 6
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
            let velocity = 1 - 0.7 * min(1, max(0, y))
            if tapOnRelease {
                let key = ObjectIdentifier(touch)
                downVelocity[key] = velocity
                let timer = Timer(timeInterval: 0.4, repeats: false) { [weak self] _ in
                    guard let self, self.touchPads[key] == pad else { return }
                    self.longPressed.insert(key)
                    if self.hapticsOn { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
                    self.onLongPress?(pad)
                }
                RunLoop.main.add(timer, forMode: .common)
                pressTimers[key] = timer
                continue
            }
            if dragPads.contains(pad) {
                let start = levelFor?(pad) ?? 0.5
                drags[ObjectIdentifier(touch)] = Drag(pad: pad, startY: point.y, start: start, value: start)
                cells[pad].setLevel(start, dragging: true, accent: accent)
                tick.prepare()
            }
            if !alreadyHeld {
                onDown?(pad, velocity)
                if hapticsOn {
                    haptic.impactOccurred(intensity: CGFloat(0.45 + 0.55 * velocity))
                    haptic.prepare()
                }
            }
        }
    }

    /// Glisser vers le haut : plus d'effet (filtres : coupure plus haute). Toute la course = 1,4 hauteur de pad.
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let key = ObjectIdentifier(touch)
            guard var d = drags[key] else { continue }
            let h = max(1, cells[d.pad].frame.height)
            let y = touch.location(in: self).y
            let v = Float(min(1, max(0, CGFloat(d.start) + (d.startY - y) / (h * 1.4))))
            guard v != d.value else { continue }
            if hapticsOn, (v == 0 || v == 1) { tick.selectionChanged() }
            d.value = v
            drags[key] = d
            cells[d.pad].setLevel(v, dragging: true, accent: accent)
            onLevel?(d.pad, v, false)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { release(touches) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { release(touches, cancelled: true) }

    private func release(_ touches: Set<UITouch>, cancelled: Bool = false) {
        for touch in touches {
            let key = ObjectIdentifier(touch)
            guard let pad = touchPads.removeValue(forKey: key) else { continue }
            pressTimers.removeValue(forKey: key)?.invalidate()
            let wasLong = longPressed.remove(key) != nil
            let vel = downVelocity.removeValue(forKey: key) ?? 1
            if let d = drags.removeValue(forKey: key) {
                onLevel?(d.pad, d.value, true)
                cells[pad].setLevel(d.value, dragging: false, accent: accent)
            }
            if tapOnRelease {
                cells[pad].setPressed(false, accent: accent)
                if !wasLong && !cancelled {
                    onDown?(pad, vel)
                    onUp?(pad)
                    if hapticsOn {
                        haptic.impactOccurred(intensity: CGFloat(0.45 + 0.55 * vel))
                        haptic.prepare()
                    }
                }
                continue
            }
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
    private let tagLabel = UILabel()
    private var dots: [CALayer] = []
    private let gauge = CALayer()
    private let gaugeLine = CALayer()
    private var gaugeValue: Float?
    private var dragging = false
    private var info = PadCellInfo(label: "")
    private var pressed = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = 0
        label.font = .monospacedSystemFont(ofSize: 12, weight: .bold)
        label.textAlignment = .left
        label.numberOfLines = 2
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.6
        sub.font = .monospacedSystemFont(ofSize: 9, weight: .regular)
        sub.textAlignment = .right
        tagLabel.font = .monospacedSystemFont(ofSize: 9, weight: .regular)
        gauge.isHidden = true
        gaugeLine.isHidden = true
        layer.addSublayer(gauge)
        layer.addSublayer(gaugeLine)
        addSubview(label)
        addSubview(sub)
        addSubview(tagLabel)
        for _ in 0..<8 {
            let d = CALayer()
            d.isHidden = true
            layer.addSublayer(d)
            dots.append(d)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) non utilisé") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width, h = bounds.height
        if info.tag.isEmpty {
            // grille de pas : numéro centré, détail en bas
            label.textAlignment = .center
            label.frame = bounds.insetBy(dx: 6, dy: 14)
            sub.textAlignment = .center
            sub.frame = CGRect(x: 4, y: h - 18, width: w - 8, height: 12)
        } else {
            label.textAlignment = .left
            label.frame = CGRect(x: 7, y: h * 0.45, width: w - 12, height: h * 0.55 - 6)
            sub.textAlignment = .right
            sub.frame = CGRect(x: w / 2, y: 6, width: w / 2 - 7, height: 12)
        }
        tagLabel.frame = CGRect(x: 7, y: 6, width: w / 2, height: 12)
        layoutDots()
        layoutGauge()
    }

    /// Rangée de points en haut du pad : un par voix possible.
    private func layoutDots() {
        let n = info.poly
        let size: CGFloat = n > 4 ? 4 : 5
        let gap: CGFloat = n > 4 ? 3 : 4
        let width = CGFloat(n) * size + CGFloat(n - 1) * gap
        var x = info.tag.isEmpty ? (bounds.width - width) / 2 : 7
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, d) in dots.enumerated() {
            d.isHidden = n < 2 || i >= n
            d.frame = CGRect(x: x, y: info.tag.isEmpty ? 7 : 22, width: size, height: size)
            d.cornerRadius = 0
            x += size + gap
        }
        CATransaction.commit()
    }

    /// Jauge d'intensité : remplissage depuis le bas jusqu'au niveau, trait de 2 px au niveau.
    private func layoutGauge() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let v = gaugeValue {
            let h = bounds.height * CGFloat(v)
            gauge.isHidden = false
            gaugeLine.isHidden = false
            gauge.frame = CGRect(x: 0, y: bounds.height - h, width: bounds.width, height: h)
            gaugeLine.frame = CGRect(x: 0, y: max(0, bounds.height - h - 1), width: bounds.width, height: 2)
        } else {
            gauge.isHidden = true
            gaugeLine.isHidden = true
        }
        CATransaction.commit()
    }

    func setLevel(_ v: Float, dragging on: Bool, accent: UIColor) {
        gaugeValue = v
        dragging = on
        sub.text = on ? String(format: "%d", Int((v * 100).rounded())) : info.sub
        layoutGauge()
        redraw(accent: accent)
    }

    func apply(_ newInfo: PadCellInfo, accent: UIColor) {
        let relayout = newInfo.poly != info.poly || newInfo.tag.isEmpty != info.tag.isEmpty
        info = newInfo
        label.text = info.label
        if !dragging {
            sub.text = info.sub
            gaugeValue = info.level
            layoutGauge()
        }
        tagLabel.text = info.tag
        if relayout { setNeedsLayout() }
        redraw(accent: accent)
    }

    func setPressed(_ on: Bool, accent: UIColor) {
        pressed = on
        redraw(accent: accent)
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if previous?.userInterfaceStyle != traitCollection.userInterfaceStyle { redraw(accent: lastAccent) }
    }

    private var lastAccent: UIColor = .white

    private func redraw(accent dynAccent: UIColor) {
        lastAccent = dynAccent
        let tc = traitCollection
        let accent = dynAccent.resolvedColor(with: tc)
        func r(_ c: UIColor) -> UIColor { c.resolvedColor(with: tc) }
        var bg: UIColor
        var onAccent = false
        switch info.fill {
        case .empty: bg = r(Theme.uiBackground)
        case .filled: bg = r(Theme.uiSurface)
        case .soft: bg = accent.withAlphaComponent(0.22)
        case .accent: bg = accent; onAccent = true
        case .white: bg = r(Theme.uiText); onAccent = true
        case .red: bg = UIColor(red: 1, green: 0.23, blue: 0.19, alpha: 1); onAccent = true
        }
        if pressed {
            bg = accent
            onAccent = true
        }
        backgroundColor = bg
        switch info.border {
        case .normal:
            layer.borderColor = r(Theme.uiLine).cgColor
            layer.borderWidth = 1
        case .accent:
            layer.borderColor = accent.cgColor
            layer.borderWidth = 1.5
        case .white:
            layer.borderColor = r(Theme.uiText).cgColor
            layer.borderWidth = 2
        }
        let ink = r(Theme.uiOnAccent)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let gaugeInk = onAccent ? ink : accent
        gauge.backgroundColor = gaugeInk.withAlphaComponent(onAccent ? 0.18 : 0.12).cgColor
        gaugeLine.backgroundColor = gaugeInk.withAlphaComponent(onAccent ? 0.9 : 0.6).cgColor
        CATransaction.commit()
        let textColor: UIColor = onAccent ? (info.fill == .white && !pressed ? r(Theme.uiBackground) : ink)
                                          : (info.bright ? r(Theme.uiText) : r(Theme.uiFaint))
        label.textColor = textColor
        sub.textColor = textColor.withAlphaComponent(0.7)
        tagLabel.textColor = textColor.withAlphaComponent(0.6)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, d) in dots.enumerated() where i < info.poly {
            let lit = i < info.voices
            d.backgroundColor = (onAccent ? (lit ? textColor : textColor.withAlphaComponent(0.25))
                                          : (lit ? accent : r(Theme.uiLineStrong))).cgColor
        }
        CATransaction.commit()
    }
}

struct PadGrid: UIViewRepresentable {
    let infos: [PadCellInfo]
    let accent: UIColor
    var haptics = true
    let onDown: (Int, Float) -> Void
    let onUp: (Int) -> Void
    var tapOnRelease = false
    var onLongPress: ((Int) -> Void)? = nil
    var dragPads: Set<Int> = []
    var levelFor: ((Int) -> Float)? = nil
    var onLevel: ((Int, Float, Bool) -> Void)? = nil

    func makeUIView(context: Context) -> PadGridUIView {
        PadGridUIView(frame: .zero)
    }

    func updateUIView(_ view: PadGridUIView, context: Context) {
        view.onDown = onDown
        view.onUp = onUp
        view.hapticsOn = haptics
        view.tapOnRelease = tapOnRelease
        view.onLongPress = onLongPress
        view.dragPads = dragPads
        view.levelFor = levelFor
        view.onLevel = onLevel
        view.update(infos: infos, accent: accent)
    }
}

/// Calcule l'affichage des 16 pads selon le mode. Seule vue qui observe l'état "live".
struct PadGridContainer: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var live: LiveState

    var body: some View {
        PadGrid(infos: (0..<16).map { info($0) }, accent: state.accent.uiColor, haptics: state.haptics,
                onDown: { index, velocity in state.padDown(index, velocity: velocity) },
                onUp: { index in state.padUp(index) },
                tapOnRelease: state.mode == .steps,
                onLongPress: { index in state.longPressStep(index) },
                dragPads: state.mode == .fx && !state.fxEditMode ? state.fxDragCells : [],
                levelFor: { cell in state.fxIndex(cell).map { state.fxLevel($0) } ?? 0.5 },
                onLevel: { cell, v, commit in if let fx = state.fxIndex(cell) { state.setFxLevel(fx, v, commit: commit) } })
        .aspectRatio(1, contentMode: .fit)
    }

    private func info(_ index: Int) -> PadCellInfo {
        _ = state.stepsVersion
        _ = state.muteVersion
        _ = live.stepsTick
        let pad = state.padIndex(index)
        let cfg = state.project.pads[pad]
        let sounding = live.activeMask & (1 << UInt32(index)) != 0
        switch state.mode {
        case .sounds:
            if state.recordingPad == pad { return PadCellInfo(label: "● rec", fill: .red) }
            let has = cfg.hasContent
            return PadCellInfo(label: has ? cfg.name : "",
                               sub: cfg.bass != nil ? "bass" : (cfg.kick != nil ? "kick" : (cfg.kind == .drum ? "drum" : "mel")),
                               tag: String(format: "%02d", index + 1),
                               fill: sounding ? .soft : (has ? .filled : .empty),
                               border: pad == state.selectedPad ? .accent : .normal,
                               bright: has, poly: has ? cfg.poly : 1, voices: live.voiceCounts[index])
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
            let inRange = step < state.trackLength
            let on = inRange && state.stepVelocity(pad: state.selectedPad, step: step) > 0
            let isCurrent = state.isPlaying && live.trackStep == step && live.playingPattern == state.pattern
            var sub = ""
            var count = 1
            if on {
                let note = state.stepNote(pad: state.selectedPad, step: step)
                count = 1 + state.chordAt(Int32(state.pattern), Int32(state.selectedPad), Int32(step)).count
                sub = state.selected.kind == .drum ? "chop \(note + 1)" : state.noteLabel(note)
                let r = Int(sc_get_step_retrigger(state.core, Int32(state.pattern), Int32(state.selectedPad), Int32(step)))
                if r > 1 { sub += " ×\(r)" }
            }
            var cell = PadCellInfo(label: "\(step + 1)", sub: sub,
                                   fill: on ? .accent : (inRange ? .filled : .empty),
                                   bright: inRange && step % 4 == 0)
            if count > 1 { cell.poly = count; cell.voices = count }
            if isCurrent { cell.border = .white; if !on { cell.fill = .soft } }
            return cell
        case .fx:
            let editing = state.fxEditMode
            guard let fx = state.fxIndex(index) else {
                return PadCellInfo(label: editing ? "+" : "", fill: .empty, border: editing ? .accent : .normal)
            }
            var cell = PadCellInfo(label: fxNames[fx], fill: .filled, border: editing ? .accent : .normal, bright: true)
            if editing { return cell }
            if AppState.fxWithAmount.contains(fx) { cell.level = state.fxLevels[fx] }
            return cell
        case .mix:
            let name = cfg.hasContent ? cfg.name : ""
            let tag = String(format: "%02d", index + 1)
            if cfg.soloed { return PadCellInfo(label: name, sub: "solo", tag: tag, fill: .accent) }
            if state.isMuted(pad) { return PadCellInfo(label: name, sub: "mute", tag: tag, fill: .empty) }
            return PadCellInfo(label: name, tag: tag, fill: sounding ? .soft : (cfg.hasContent ? .filled : .empty),
                               bright: cfg.hasContent, poly: cfg.hasContent ? cfg.poly : 1,
                               voices: live.voiceCounts[index])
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
