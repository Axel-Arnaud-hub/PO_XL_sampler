import SwiftUI
import UIKit

/// Visualiseur plein écran (appui long sur la mascotte). Rien d'autre que l'image tant qu'on ne
/// touche pas l'écran ; un tap fait apparaître le choix du visualiseur et ✕, qui disparaissent seuls.
struct VisualizerView: View {
    @EnvironmentObject private var state: AppState
    @AppStorage("visKind") private var kindRaw = VisKind.face.rawValue
    @State private var showUI = false
    @State private var hideToken = 0

    var body: some View {
        let kind = VisKind(rawValue: kindRaw) ?? .face
        ZStack {
            Color.black.ignoresSafeArea()
            VisCanvas(core: state.core, sampleRate: state.audio.sampleRate, kind: kind, tint: tint,
                      tempo: Double(state.project.tempo))
                .ignoresSafeArea()
            Color.clear
                .contentShape(Rectangle())
                .ignoresSafeArea()
                .onTapGesture { setUI(!showUI) }
            if showUI { controls(kind) }
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .preferredColorScheme(.dark)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private func controls(_ kind: VisKind) -> some View {
        VStack {
            HStack {
                Spacer()
                Button { state.showVisualizer = false } label: {
                    Text("✕")
                        .font(Theme.mono(15, .semibold))
                        .foregroundStyle(Color.white)
                        .frame(width: 44, height: 44)
                        .background(Color.black)
                        .termBox(Color.white.opacity(0.35))
                }
                .buttonStyle(.plain)
            }
            Spacer()
            HStack(spacing: 6) {
                ForEach(VisKind.allCases) { k in
                    let on = k == kind
                    Button {
                        kindRaw = k.rawValue
                        setUI(true)
                    } label: {
                        Text(k.rawValue)
                            .font(Theme.mono(13, .semibold))
                            .foregroundStyle(on ? Color.black : Color.white)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(on ? state.accent.color : Color.black)
                            .termBox(on ? state.accent.color : Color.white.opacity(0.35))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(16)
        .transition(.opacity)
    }

    /// Affiche ou cache les commandes ; elles se cachent seules après 3 s.
    private func setUI(_ on: Bool) {
        withAnimation(.easeOut(duration: 0.2)) { showUI = on }
        hideToken += 1
        let token = hideToken
        guard on else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            if token == hideToken { withAnimation(.easeOut(duration: 0.3)) { showUI = false } }
        }
    }

    /// Couleur d'accent du thème (version sombre : le visualiseur est toujours sur fond noir).
    private var tint: VisColor {
        let c = state.accent.uiColor.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        return VisColor(Double(r) * 255, Double(g) * 255, Double(b) * 255)
    }
}

/// Pont SwiftUI -> vue UIKit qui dessine à chaque rafraîchissement d'écran.
struct VisCanvas: UIViewRepresentable {
    let core: OpaquePointer
    let sampleRate: Double
    let kind: VisKind
    let tint: VisColor
    let tempo: Double

    func makeUIView(context: Context) -> VisRenderView {
        let v = VisRenderView(frame: .zero)
        v.core = core
        v.sampleRate = sampleRate
        v.kind = kind
        v.tint = tint
        v.tempo = tempo
        return v
    }

    func updateUIView(_ v: VisRenderView, context: Context) {
        v.kind = kind
        v.tint = tint
        v.tempo = tempo
    }
}

/// Cible faible pour CADisplayLink (qui garde sa cible) : évite de retenir la vue.
private final class VisLinkProxy: NSObject {
    weak var view: VisRenderView?
    init(_ view: VisRenderView) { self.view = view }
    @objc func tick() { view?.tick() }
}

final class VisRenderView: UIView {
    var core: OpaquePointer?
    var sampleRate: Double = 48_000
    var kind: VisKind = .face {
        didSet { if kind != oldValue { scene = nil } }
    }
    var tint = VisColor(214, 255, 61)
    var tempo: Double = 120

    private var link: CADisplayLink?
    private var raster: VisRaster?
    private var scene: VisScene?
    private var analyzer: VisAnalyzer?
    private let start = CACurrentMediaTime()
    private var lastT = 0.0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isUserInteractionEnabled = false
        layer.contentsGravity = .resizeAspectFill
        layer.magnificationFilter = .linear
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) non utilisé") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            guard link == nil else { return }
            let l = CADisplayLink(target: VisLinkProxy(self), selector: #selector(VisLinkProxy.tick))
            l.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            l.add(to: .main, forMode: .common)
            link = l
        } else {
            link?.invalidate()
            link = nil
        }
    }

    deinit { link?.invalidate() }

    func tick() {
        guard let core, bounds.width > 10, bounds.height > 10 else { return }
        // rendu à 1,5 × la taille en points (assez fin pour les points, assez léger pour 60 i/s)
        let W = Int(bounds.width * 1.5), H = Int(bounds.height * 1.5)
        if raster == nil || raster!.w != max(16, W) || raster!.h != max(16, H) {
            raster = VisRaster(w: W, h: H)
            scene = nil
        }
        guard let raster else { return }
        if scene == nil { scene = kind.make(w: raster.w, h: raster.h, core: core) }
        if let m = scene as? VisMascotScene { m.tempo = tempo }
        if analyzer == nil { analyzer = VisAnalyzer(sampleRate: sampleRate) }
        guard let scene, let analyzer else { return }
        let t = CACurrentMediaTime() - start
        let dt = min(0.05, max(0.001, t - lastT))
        lastT = t
        let F = analyzer.listen(core: core, t: t, dt: dt)
        scene.draw(F, raster, tint)
        layer.contents = raster.image()
    }
}
