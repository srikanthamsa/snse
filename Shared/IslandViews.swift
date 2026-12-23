import SwiftUI

/// Refined Dynamic Island & Lock Screen surfaces for local Stockfish analysis.
/// Dark glass, semantic accents (emerald winning, coral worse, gold check/mate),
/// crisp typography, advantage bar, and principal-variation line chips.
public enum Island {
    public static let moveSize: CGFloat = 32
    public static let whySize: CGFloat = 12
    public static let tileFill = Color.white.opacity(0.065)
    public static let tileStroke = Color.white.opacity(0.14)
}

// MARK: - State

public enum IslandPresentation {
    case move, pending, rejected

    public init(_ state: BestMoveAttributes.ContentState) {
        if !state.trusted { self = .rejected }
        else if state.san.isEmpty || state.uci == "----" { self = .pending }
        else { self = .move }
    }
}

public enum IslandPalette {
    public static let babyPink = Color(red: 1.0, green: 0.714, blue: 0.804)   // #FFB6CD
    public static let lavender = Color(red: 0.72, green: 0.65, blue: 0.96)
    public static let mint     = Color(red: 0.0, green: 0.961, blue: 0.627)   // #00F5A0
    public static let coral    = Color(red: 1.0, green: 0.271, blue: 0.388)   // #FF4563
    public static let skyChip  = Color(red: 0.28, green: 0.62, blue: 1.0)
    public static let amberChip = Color(red: 0.90, green: 0.60, blue: 0.28)
    public static let gold     = Color(red: 0.98, green: 0.74, blue: 0.20)
}

public enum IslandAccent {
    public static func resolve(_ state: BestMoveAttributes.ContentState) -> Color {
        if !state.trusted { return IslandPalette.coral }
        let san = state.san
        if san.contains("#") || san.contains("+") { return IslandPalette.gold }
        let f = advantageFraction(state.youEval)
        if f > 0.56 { return IslandPalette.mint }
        if f < 0.44 { return IslandPalette.coral }
        return IslandPalette.babyPink
    }
}

public func advantageFraction(_ text: String) -> Double {
    if text.hasPrefix("#") { return 1 }
    if text.hasPrefix("-#") { return 0 }
    let value = Double(text.replacingOccurrences(of: "+", with: "")) ?? 0
    return min(1.0, max(0.0, 0.5 + 0.5 * tanh(value / 2.6)))
}

public func advantageTint(_ text: String) -> Color {
    if text.hasPrefix("#") { return IslandPalette.gold }
    if text.hasPrefix("-#") { return IslandPalette.coral }
    let f = advantageFraction(text)
    if f > 0.56 { return IslandPalette.mint }
    if f < 0.44 { return IslandPalette.coral }
    return IslandPalette.babyPink
}

private struct IslandSquareChips: View {
    let uci: String

    var body: some View {
        if uci.count >= 4, uci != "----" {
            let from = String(uci.prefix(2))
            let to = String(uci.dropFirst(2).prefix(2))
            HStack(spacing: 4) {
                chip(from, border: IslandPalette.skyChip)
                Image(systemName: "arrow.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.45))
                chip(to, border: IslandPalette.amberChip)
            }
        }
    }

    private func chip(_ square: String, border: Color) -> some View {
        Text(square)
            .font(.system(size: 11, weight: .bold, design: .monospaced))
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color(red: 0.08, green: 0.08, blue: 0.12).opacity(0.82),
                        in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(border, lineWidth: 1.1)
            )
    }
}

private func hasEval(_ text: String) -> Bool { !text.isEmpty }

private func formatCoordinates(_ uci: String) -> String {
    guard uci.count >= 4, uci != "----" else { return "" }
    let from = uci.prefix(2)
    let to = uci.dropFirst(2).prefix(2)
    return "\(from) → \(to)"
}

private func shortEval(_ evalText: String) -> String {
    if evalText.hasPrefix("#") || evalText.hasPrefix("-#") { return evalText }
    let cleaned = evalText.replacingOccurrences(of: "+", with: "")
    guard let val = Double(cleaned) else { return evalText }
    return String(format: "%+.1f", val)
}

// MARK: - Piece Art

public struct IslandPiece: View {
    let symbol: String
    var size: CGFloat = 20
    var tint: Color = .white

    public init(symbol: String, size: CGFloat = 20, tint: Color = .white) {
        self.symbol = symbol
        self.size = size
        self.tint = tint
    }

    public var body: some View {
        Group {
            if let asset = PieceAsset.name(for: symbol) {
                Image(asset)
                    .renderingMode(.template)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .foregroundStyle(tint)
            } else if symbol.isEmpty {
                Image(systemName: "checkerboard.rectangle")
                    .font(.system(size: size * 0.62, weight: .semibold))
                    .foregroundStyle(tint.opacity(0.85))
            } else {
                Text(symbol)
                    .font(.system(size: size * 0.78))
                    .foregroundStyle(tint)
            }
        }
        .frame(width: size, height: size)
    }
}

enum PieceAsset {
    static func name(for symbol: String) -> String? {
        if symbol.count >= 2, symbol.first == "w" || symbol.first == "b" {
            let kind = symbol.dropFirst().uppercased()
            return ["K", "Q", "R", "B", "N", "P"].contains(kind) ? String(symbol.prefix(1)) + kind : nil
        }
        guard symbol.unicodeScalars.count == 1, let scalar = symbol.unicodeScalars.first else { return nil }
        switch scalar.value {
        case 0x2654: return "wK"
        case 0x2655: return "wQ"
        case 0x2656: return "wR"
        case 0x2657: return "wB"
        case 0x2658: return "wN"
        case 0x2659: return "wP"
        case 0x265A: return "bK"
        case 0x265B: return "bQ"
        case 0x265C: return "bR"
        case 0x265D: return "bB"
        case 0x265E: return "bN"
        case 0x265F: return "bP"
        default: return nil
        }
    }
}

public struct PieceTile: View {
    let symbol: String
    let presentation: IslandPresentation
    var size: CGFloat = 42
    var showsTile: Bool = true
    var accent: Color = Theme.gold

    public init(symbol: String, presentation: IslandPresentation,
                size: CGFloat = 42, showsTile: Bool = true, accent: Color = Theme.gold) {
        self.symbol = symbol
        self.presentation = presentation
        self.size = size
        self.showsTile = showsTile
        self.accent = accent
    }

    private var cornerRadius: CGFloat {
        if size >= 36 { return 12 }
        if size >= 28 { return 10 }
        if size >= 20 { return 7 }
        return 5
    }

    public var body: some View {
        ZStack {
            if showsTile {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                accent.opacity(presentation == .move ? 0.20 : 0.08),
                                Color.white.opacity(0.03),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: size, height: size)
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        presentation == .rejected
                            ? Theme.bad.opacity(0.45)
                            : accent.opacity(presentation == .move ? 0.35 : 0.16),
                        lineWidth: 1
                    )
                    .frame(width: size, height: size)
            }
            content
        }
        .frame(width: size, height: size)
    }

    @ViewBuilder
    private var content: some View {
        switch presentation {
        case .move:
            IslandPiece(symbol: symbol,
                        size: size * (showsTile ? 0.64 : 0.88),
                        tint: .white)
        case .pending:
            IslandPiece(symbol: "bN",
                        size: size * (showsTile ? 0.58 : 0.86),
                        tint: Theme.gold.opacity(0.8))
        case .rejected:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: size * 0.38, weight: .semibold))
                .foregroundStyle(Theme.bad)
        }
    }
}

// MARK: - Shared Parts

public struct EvalPill: View {
    let evalText: String
    let trusted: Bool

    public init(evalText: String, trusted: Bool) {
        self.evalText = evalText
        self.trusted = trusted
    }

    private var isMate: Bool {
        evalText.hasPrefix("#") || evalText.hasPrefix("-#")
    }

    private var tint: Color {
        guard trusted else { return Color.white.opacity(0.5) }
        return advantageTint(evalText)
    }

    private var display: String {
        guard trusted else { return "—" }
        if isMate { return evalText }
        return evalText.hasPrefix("-") ? evalText : "+" + evalText.replacingOccurrences(of: "+", with: "")
    }

    public var body: some View {
        if trusted && !hasEval(evalText) {
            EmptyView()
        } else {
            Text(display)
                .font(.system(size: 14, weight: .bold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(tint)
                .contentTransition(.numericText())
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(tint.opacity(0.14), in: Capsule())
                .overlay(Capsule().strokeBorder(tint.opacity(0.32), lineWidth: 1))
                .accessibilityLabel(trusted ? "Evaluation \(display)" : "No reliable evaluation")
        }
    }
}

private struct IslandAdvantageBar: View {
    let evalText: String
    let accent: Color

    var body: some View {
        let fraction = advantageFraction(evalText)
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.10))
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [accent.opacity(0.75), accent],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(8, geo.size.width * fraction))
            }
        }
        .frame(height: 4)
    }
}

private struct PVStrip: View {
    let line: String
    let accent: Color

    private var moves: [String] {
        line.split(separator: " ").prefix(5).map(String.init)
    }

    var body: some View {
        if !moves.isEmpty {
            HStack(spacing: 5) {
                ForEach(Array(moves.enumerated()), id: \.offset) { idx, san in
                    Text(san)
                        .font(.system(size: 10.5, weight: idx == 0 ? .bold : .medium, design: .monospaced))
                        .foregroundStyle(idx == 0 ? accent : Color.white.opacity(0.68))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(
                            idx == 0 ? accent.opacity(0.15) : Color.white.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                        )
                }
            }
        }
    }
}

// MARK: - Compact

public struct IslandCompactLeading: View {
    let move: String
    let trusted: Bool
    let accent: Color
    let presentation: IslandPresentation
    var symbol: String = ""

    public init(move: String, trusted: Bool, accent: Color,
                presentation: IslandPresentation, symbol: String = "") {
        self.move = move
        self.trusted = trusted
        self.accent = accent
        self.presentation = presentation
        self.symbol = symbol
    }

    public var body: some View {
        ZStack {
            Circle()
                .fill(accent.opacity(presentation == .move ? 0.22 : 0.08))
                .frame(width: 22, height: 22)
            PieceTile(symbol: symbol, presentation: presentation,
                      size: 16, showsTile: false, accent: accent)
        }
        .accessibilityHidden(true)
    }
}

public struct IslandCompactTrailing: View {
    let move: String
    let trusted: Bool
    let accent: Color
    let evalText: String
    let presentation: IslandPresentation

    public init(move: String, trusted: Bool, accent: Color,
                evalText: String, presentation: IslandPresentation) {
        self.move = move
        self.trusted = trusted
        self.accent = accent
        self.evalText = evalText
        self.presentation = presentation
    }

    public var body: some View {
        switch presentation {
        case .move:
            HStack(spacing: 4) {
                Text(move)
                    .font(.system(size: 12.5, weight: .black).width(.expanded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .contentTransition(.numericText())
                if hasEval(evalText) {
                    Text(shortEval(evalText))
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(accent)
                        .lineLimit(1)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Best move \(move), \(evalText)")
        case .pending:
            HStack(spacing: 4) {
                Circle().fill(IslandPalette.babyPink).frame(width: 5.5, height: 5.5)
                Text("SF11")
                    .font(.system(size: 10, weight: .black, design: .monospaced))
                    .foregroundStyle(IslandPalette.babyPink)
            }
            .accessibilityLabel("Waiting for board")
        case .rejected:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.bad)
                .accessibilityLabel("Couldn't read board")
        }
    }
}

public struct IslandMinimal: View {
    let move: String
    let presentation: IslandPresentation
    let symbol: String
    let accent: Color

    public init(move: String, presentation: IslandPresentation, symbol: String, accent: Color) {
        self.move = move
        self.presentation = presentation
        self.symbol = symbol
        self.accent = accent
    }

    private var spoken: String {
        switch presentation {
        case .move: return "Best move \(move)"
        case .pending: return "Waiting for board"
        case .rejected: return "Couldn't read board"
        }
    }

    public var body: some View {
        ZStack {
            Circle()
                .fill(accent.opacity(0.20))
                .frame(width: 20, height: 20)
            PieceTile(symbol: symbol, presentation: presentation,
                      size: 14, showsTile: false, accent: accent)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }
}

// MARK: - Expanded

public struct IslandExpandedCard: View {
    let state: BestMoveAttributes.ContentState

    public init(state: BestMoveAttributes.ContentState) { self.state = state }

    private var presentation: IslandPresentation { IslandPresentation(state) }
    private var accent: Color { IslandAccent.resolve(state) }

    private var title: String {
        switch presentation {
        case .move: return state.displayMove
        case .pending: return "Ready"
        case .rejected: return "Couldn't read"
        }
    }

    private var coords: String {
        presentation == .move ? formatCoordinates(state.uci) : ""
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 11) {
                PieceTile(symbol: state.pieceSymbol, presentation: presentation,
                          size: 40, accent: accent)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.system(size: presentation == .move ? 26 : 19, weight: .black).width(.expanded))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.55)
                        .contentTransition(.numericText())

                    if presentation == .move && !coords.isEmpty {
                        IslandSquareChips(uci: state.uci)
                    } else if presentation == .pending {
                        Text("CHECKMATE · READY")
                            .font(.system(size: 10, weight: .black, design: .monospaced))
                            .tracking(0.6)
                            .foregroundStyle(IslandPalette.babyPink.opacity(0.9))
                    }
                }

                Spacer(minLength: 6)

                if presentation == .move {
                    EvalPill(evalText: state.youEval, trusted: state.trusted)
                }
            }

            if presentation == .move && hasEval(state.youEval) {
                IslandAdvantageBar(evalText: state.youEval, accent: accent)
            }

            if presentation == .move && !state.principalVariation.isEmpty {
                PVStrip(line: state.principalVariation, accent: accent)
            } else if presentation == .rejected {
                Text(state.why.isEmpty ? "Frame the full 8×8 board and try again." : state.why)
                    .font(.system(size: Island.whySize, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.72))
                    .lineLimit(2)
            } else if !state.tip.isEmpty {
                Text(state.tip)
                    .font(.system(size: Island.whySize, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.68))
                    .lineLimit(2)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Lock Screen

public struct LockScreenCard: View {
    let state: BestMoveAttributes.ContentState
    public init(state: BestMoveAttributes.ContentState) { self.state = state }

    private var presentation: IslandPresentation { IslandPresentation(state) }
    private var accent: Color { IslandAccent.resolve(state) }

    private var title: String {
        switch presentation {
        case .move: return state.displayMove
        case .pending: return "Ready for position"
        case .rejected: return "Couldn't read board"
        }
    }

    private var coords: String {
        presentation == .move ? formatCoordinates(state.uci) : ""
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .center, spacing: 12) {
                PieceTile(symbol: state.pieceSymbol, presentation: presentation,
                          size: 44, accent: accent)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.system(size: presentation == .move ? 24 : 18, weight: .black).width(.expanded))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.55)

                    HStack(spacing: 8) {
                        if presentation == .move && !coords.isEmpty {
                            IslandSquareChips(uci: state.uci)
                        }
                        if !state.provenance.isEmpty {
                            Text(state.provenance.uppercased())
                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(Color.white.opacity(0.45))
                                .lineLimit(1)
                        }
                    }
                }

                Spacer(minLength: 8)

                if presentation == .move {
                    EvalPill(evalText: state.youEval, trusted: state.trusted)
                }
            }

            if presentation == .move && hasEval(state.youEval) {
                IslandAdvantageBar(evalText: state.youEval, accent: accent)
            }

            if presentation == .move && !state.principalVariation.isEmpty {
                PVStrip(line: state.principalVariation, accent: accent)
            } else if presentation == .rejected {
                Text(state.why.isEmpty ? "Frame the full 8×8 board and try again." : state.why)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.72))
                    .lineLimit(2)
            } else if !state.tip.isEmpty {
                Text(state.tip)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.72))
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(
            ZStack {
                Color(red: 0.032, green: 0.032, blue: 0.048)
                RadialGradient(
                    colors: [IslandPalette.babyPink.opacity(0.24), Color.clear],
                    center: .topLeading,
                    startRadius: 4,
                    endRadius: 210
                )
                RadialGradient(
                    colors: [IslandPalette.lavender.opacity(0.18), Color.clear],
                    center: .bottomTrailing,
                    startRadius: 4,
                    endRadius: 220
                )
            }
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.28), IslandPalette.babyPink.opacity(0.22), Color.white.opacity(0.06)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
        .accessibilityElement(children: .combine)
    }
}
