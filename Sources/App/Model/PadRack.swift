import Foundation

/// Effets d'insert d'un pad, dans l'ordre du moteur (eq → drive → lofi → comp → ott → chorus → res → sends → sidechain).
enum PadFx: String, CaseIterable, Identifiable {
    case eq, drive, lofi, comp, ott, chorus, res, sends, sidechain
    var id: String { rawValue }
}

extension PadConfig {
    /// Effets présents dans le rack, dans l'ordre du moteur. Un ancien projet (sans rack) part des
    /// effets déjà réglés.
    var rack: [PadFx] {
        if let r = fxRack { return PadFx.allCases.filter { r.contains($0.rawValue) } }
        var out: [PadFx] = []
        if driveType > 0 { out.append(.drive) }
        if lofiBits < 23.5 || lofiRate < 47_900 { out.append(.lofi) }
        if reverb > 0 || delay > 0 { out.append(.sends) }
        if scDepth > 0 { out.append(.sidechain) }
        return out
    }

    func inRack(_ fx: PadFx) -> Bool { rack.contains(fx) }
    func bypassed(_ fx: PadFx) -> Bool { fxBypass.contains(fx.rawValue) }
    /// L'effet joue : dans le rack et pas coupé.
    func fxOn(_ fx: PadFx) -> Bool { inRack(fx) && !bypassed(fx) }

    mutating func addFx(_ fx: PadFx) {
        var r = rack.map(\.rawValue)
        if !r.contains(fx.rawValue) { r.append(fx.rawValue) }
        fxRack = r
        fxBypass.removeAll { $0 == fx.rawValue }
        switch fx {   // valeurs de départ audibles
        case .drive: if driveType == 0 { driveType = 1 }
        case .lofi: if lofiBits >= 23.5 && lofiRate >= 47_900 { lofiBits = 10; lofiRate = 11_025 }
        case .sends: if reverb == 0 && delay == 0 { reverb = 0.2 }
        case .sidechain: if scDepth == 0 { scDepth = 0.6 }
        default: break
        }
    }

    mutating func removeFx(_ fx: PadFx) {
        fxRack = rack.map(\.rawValue).filter { $0 != fx.rawValue }
        fxBypass.removeAll { $0 == fx.rawValue }
    }

    mutating func toggleBypass(_ fx: PadFx) {
        if fxBypass.contains(fx.rawValue) { fxBypass.removeAll { $0 == fx.rawValue } } else { fxBypass.append(fx.rawValue) }
    }

    /// Résumé court d'un effet (en-tête de sa carte).
    func fxSummary(_ fx: PadFx) -> String {
        switch fx {
        case .eq: return String(format: "%+.0f / %+.0f / %+.0f", eqLow, eqMid, eqHigh)
        case .drive: return (DriveType(rawValue: driveType)?.title ?? "") + String(format: " %.0f%%", drive * 100)
        case .lofi: return lofiBits >= 23.5 && lofiRate >= 47_900 ? "off" : String(format: "%.0fb %.0fk", min(lofiBits, 24), lofiRate / 1000)
        case .comp: return String(format: "%.0f%%", comp * 100)
        case .ott: return String(format: "%.0f%%", ott * 100)
        case .chorus: return String(format: "%.0f%%", chorus * 100)
        case .res: return String(format: "%.0f%%", res * 100)
        case .sends: return String(format: "rev %.0f%% · dly %.0f%%", reverb * 100, delay * 100)
        case .sidechain: return String(format: "%.0f%%", scDepth * 100)
        }
    }
}

extension ScaleType {
    /// Tierce et quinte de la gamme (demi-tons) pour le résonateur.
    var resonatorIntervals: (Int, Int) {
        let iv = intervals
        let third = iv.first { $0 == 3 || $0 == 4 } ?? 4
        let fifth = iv.contains(7) ? 7 : (iv.first { $0 == 6 || $0 == 8 } ?? 7)
        return (third, fifth)
    }
}
