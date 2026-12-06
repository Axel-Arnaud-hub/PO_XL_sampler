import SwiftUI

/// Bonhomme ASCII de la barre du haut (5 lignes : tête, épaules et coudes, mains,
/// hanches et genoux, pieds). Il danse sur les temps, place parfois un pas spécial,
/// passe au hakken au-dessus de 160 BPM et cligne des yeux au repos.
struct DancerView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var live: LiveState

    @State private var frame = DancerView.idle
    @State private var grooveIndex = 0
    @State private var hakkenIndex = 0
    @State private var special: [[String]] = []
    @State private var specialIndex = 0
    @State private var jump: CGFloat = 0

    static let hakkenTempo: Float = 160

    private static let idle = [#"   O   "#, #"  /|\  "#, #" / | \ "#, #"  / \  "#, #" _| |_ "#]
    private static let blink = [#"   -   "#, #"  /|\  "#, #" / | \ "#, #"  / \  "#, #" _| |_ "#]
    private static let wave: [[String]] = [
        [#"   O / "#, #"  /|/  "#, #" / |   "#, #"  / \  "#, #" _| |_ "#],
        idle,
        [#"   O / "#, #"  /|/  "#, #" / |   "#, #"  / \  "#, #" _| |_ "#],
    ]
    private static let groove: [[String]] = [
        [#"   O / "#, #"  /|/  "#, #" / |   "#, #"  / \  "#, #" _|  \_"#],
        [#" \ O   "#, #"  \|\  "#, #"   | \ "#, #"  / \  "#, #" _/  |_"#],
        [#" \ O / "#, #"  \|/  "#, #"   |   "#, #"  / \  "#, #" _| |_ "#],
        [#"       "#, #"   O   "#, #" _/|\_ "#, #"  / \  "#, #" _\ /_ "#],
    ]
    private static let offbeat = [#"   O   "#, #"  /|\  "#, #" / | \ "#, #"  / >  "#, #" _|    "#]
    /// Hakken : talon-pointe en alternance, bras qui pompent.
    private static let hakken: [[String]] = [
        [#"   O   "#, #"  <|\  "#, #"   | \ "#, #"   |\  "#, #"  _|  >"#],
        [#"   o   "#, #"  <|>  "#, #"   |   "#, #"  / \  "#, #" <   > "#],
        [#"   O   "#, #"  /|>  "#, #" / |   "#, #"  /|   "#, #"<  |_  "#],
        [#"   o   "#, #"  <|>  "#, #"   |   "#, #"  / \  "#, #" <   > "#],
    ]
    private static let specials: [[[String]]] = [
        // pirouette
        [[#"   O   "#, #" --|-- "#, #"   |   "#, #"  / \  "#, #" _| |_ "#],
         [#"   @   "#, #"  /|\  "#, #" / | \ "#, #"  / \  "#, #" _| |_ "#],
         [#"   O   "#, #" --|-- "#, #"   |   "#, #"  / \  "#, #" _| |_ "#],
         idle],
        // headbang
        [[#"       "#, #"  _O_  "#, #" / | \ "#, #"  / \  "#, #" _| |_ "#],
         [#"   O   "#, #"  \|/  "#, #"   |   "#, #"  / \  "#, #" _| |_ "#],
         [#"       "#, #"  _O_  "#, #" / | \ "#, #"  / \  "#, #" _| |_ "#],
         [#"   O   "#, #"  \|/  "#, #"   |   "#, #"  / \  "#, #" _| |_ "#]],
        // robot
        [[#"  [O]  "#, #"  _|_  "#, #" | | | "#, #"  | |  "#, #" _| |_ "#],
         [#"  [O]  "#, #" __|__ "#, #"   |  |"#, #"  | |  "#, #" _| |_ "#],
         [#"  [O]  "#, #"  _|_  "#, #" | | | "#, #"  | |  "#, #" _| |_ "#],
         [#"  [O]  "#, #" __|__ "#, #" |  |  "#, #"  | |  "#, #" _| |_ "#]],
        // grand écart
        [[#" \ O / "#, #"  \|/  "#, #"   |   "#, #"  / \  "#, #" _| |_ "#],
         [#" \ O / "#, #"  \|/  "#, #"   |   "#, #" _/ \_ "#, #"       "#],
         [#" \ O / "#, #"  \|/  "#, #"   |   "#, #" _/ \_ "#, #"       "#],
         idle],
    ]

    var body: some View {
        VStack(spacing: -2.5) {
            ForEach(0..<5, id: \.self) { i in
                Text(frame[i])
            }
        }
        .font(Theme.mono(8, .bold))
        .foregroundStyle(state.accent.color)
        .fixedSize()
        .frame(width: 40, height: 44)
        .offset(y: jump)
        .accessibilityHidden(true)
        .onChange(of: live.currentStep) { _, step in onStep(step) }
        .task { await idleLoop() }
    }

    private func onStep(_ step: Int) {
        guard state.isPlaying, step >= 0 else {
            special = []
            frame = Self.idle
            return
        }
        // tempo rapide : hakken sur chaque croche
        if state.project.tempo >= Self.hakkenTempo {
            special = []
            if step % 2 == 0 {
                hakkenIndex = (hakkenIndex + 1) % Self.hakken.count
                frame = Self.hakken[hakkenIndex]
                if step % 4 == 0, live.peak > 0.9 { hop() }
            }
            return
        }
        if !special.isEmpty {
            frame = special[specialIndex]
            specialIndex += 1
            if specialIndex >= special.count { special = [] }
            return
        }
        if step % 16 == 0, Int.random(in: 0..<10) < 3 {
            special = Self.specials.randomElement() ?? []
            specialIndex = 0
            onStep(step)
            return
        }
        if step % 4 == 0 {
            grooveIndex = (grooveIndex + 1) % Self.groove.count
            frame = Self.groove[grooveIndex]
            if live.peak > 0.9 { hop() }
        } else if step % 4 == 2 {
            frame = Self.offbeat
        }
    }

    private func hop() {
        withAnimation(.easeOut(duration: 0.07)) { jump = -3 }
        withAnimation(.easeIn(duration: 0.1).delay(0.07)) { jump = 0 }
    }

    /// Au repos : clignement des yeux toutes les quelques secondes, parfois un coucou.
    private func idleLoop() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(Double.random(in: 2.5...5.0)))
            guard !state.isPlaying else { continue }
            if Int.random(in: 0..<5) == 0 {
                for f in Self.wave {
                    frame = f
                    try? await Task.sleep(for: .milliseconds(220))
                }
            } else {
                frame = Self.blink
                try? await Task.sleep(for: .milliseconds(150))
            }
            if !state.isPlaying { frame = Self.idle }
        }
    }
}
