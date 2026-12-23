import SwiftUI

/// The line the user has explored on top of the read position.
@MainActor
final class BoardSession: ObservableObject {
    @Published var history: [String] = []
    @Published var redoStack: [String] = []
    @Published var selected: Int?
    @Published var rejected: Bool = false
    @Published var flipped: Bool = false

    private var rejectResetTask: Task<Void, Never>?

    var current: String? { history.last }
    var canUndo: Bool { !history.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var isModified: Bool { !history.isEmpty }

    func reset() {
        rejectResetTask?.cancel()
        history = []
        redoStack = []
        selected = nil
        rejected = false
    }

    func undo() {
        guard let previous = history.popLast() else { return }
        redoStack.append(previous)
        selected = nil
        rejected = false
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        history.append(next)
        selected = nil
        rejected = false
    }

    func play(_ fen: String) {
        rejectResetTask?.cancel()
        history.append(fen)
        redoStack.removeAll()
        selected = nil
        rejected = false
    }

    func flashRejected() {
        rejectResetTask?.cancel()
        rejected = true
        selected = nil
        rejectResetTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            self?.rejected = false
        }
    }
}

/// Serene, atmospheric chessboard with cool ivory & mist-slate squares,
/// outer coordinate labels, and a delicate sky-blue glowing selection & move arrow.
struct LiveBoard: View {
    let fen: String
    var highlight: [Int] = []
    var arrow: (from: Int, to: Int)? = nil
    var isPlaceholder: Bool = false
    var onMoveChanged: ((String) -> Void)? = nil
    @ObservedObject var session: BoardSession
    var isDarkMode: Bool = false

    private var lightSquare: Color {
        isDarkMode
            ? Color.white.opacity(0.17)
            : Color.white.opacity(0.66)
    }
    private var darkSquare: Color {
        isDarkMode
            ? Color.black.opacity(0.40)
            : Color(red: 0.56, green: 0.62, blue: 0.76).opacity(0.38)
    }
    private var highlightTint: Color {
        isDarkMode
            ? Color(red: 1.0, green: 0.714, blue: 0.804) // Baby Pink #FFB6CD
            : Color(red: 0.357, green: 0.710, blue: 1.0)  // Sky Blue #5BB5FF
    }
    @State private var marqueeOffset: CGFloat = 0
    @State private var movingAsset: String?
    @State private var movingFrom: Int?
    @State private var movingTo: Int?
    @State private var moveProgress: CGFloat = 1.0
    @State private var moveAnimToken: UUID = UUID()

    private let marqueeColors: [Color] = [
        Color(red: 0.039, green: 0.518, blue: 1.0),   // #0a84ff
        Color(red: 1.0, green: 0.420, blue: 0.239),   // #ff6b3d
        Color(red: 0.188, green: 0.820, blue: 0.345), // #30d158
        Color(red: 1.0, green: 0.216, blue: 0.373),   // #ff375f
        Color(red: 1.0, green: 0.839, blue: 0.039),   // #ffd60a
        Color(red: 0.749, green: 0.353, blue: 0.949), // #bf5af2
    ]

    private var flipped: Bool { session.flipped }
    private var currentFEN: String { session.current ?? fen }

    private var position: ChessPosition? {
        ChessPosition(fen: currentFEN)
    }

    private var cells: [(asset: String, light: Bool)] {
        let board = currentFEN.split(separator: " ").first.map(String.init) ?? currentFEN
        var symbols: [Character] = []
        symbols.reserveCapacity(64)
        for character in board {
            if character == "/" { continue }
            if let digit = character.wholeNumberValue {
                symbols.append(contentsOf: Array(repeating: ".", count: digit))
            } else {
                symbols.append(character)
            }
        }
        guard symbols.count == 64 else { return [] }
        return symbols.enumerated().map { index, symbol in
            let light = (index / 8 + index % 8) % 2 == 0
            return (Self.assetName(symbol), light)
        }
    }

    private var legalTargets: Set<Int> {
        guard let selected = session.selected, let position else { return [] }
        return Set(
            MoveGenerator.legalMoves(in: position)
                .filter { $0.from == selected }
                .map(\.to)
        )
    }

    private static func assetName(_ symbol: Character) -> String {
        let kind: String
        switch symbol.lowercased() {
        case "p": kind = "P"
        case "n": kind = "N"
        case "b": kind = "B"
        case "r": kind = "R"
        case "q": kind = "Q"
        case "k": kind = "K"
        default: return ""
        }
        return (symbol.isUppercase ? "w" : "b") + kind
    }

    var body: some View {
        GeometryReader { geo in
            let cardPad: CGFloat = 10
            let side = max(60, min(geo.size.width, geo.size.height) - cardPad * 2)
            let square = side / 8

            ZStack {
                // Soft living color marquee behind the Liquid Glass rim (clipped strictly to board width)
                VStack(spacing: 10) {
                    marqueeRow(shift: 0, reverse: false)
                    marqueeRow(shift: 3, reverse: true)
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
                .opacity(isDarkMode ? 0.32 : 0.42)
                .blur(radius: 16)
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: .black, location: 0.14),
                            .init(color: .black, location: 0.86),
                            .init(color: .clear, location: 1.0),
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .allowsHitTesting(false)

                // Frosted glass chessboard with crisp borders & inner coordinates
                ZStack {
                    VStack(spacing: 0) {
                        ForEach(0..<8, id: \.self) { row in
                            HStack(spacing: 0) {
                                ForEach(0..<8, id: \.self) { column in
                                    let index = flipped ? 63 - (row * 8 + column) : row * 8 + column
                                    cellView(index: index, viewRow: row, viewCol: column, square: square)
                                }
                            }
                        }
                    }

                    if let arrow {
                        arrowOverlay(from: arrow.from, to: arrow.to, square: square)
                            .allowsHitTesting(false)
                            .transition(.opacity)
                    }

                    // Smooth deliberate sliding traversal piece overlay
                    if let asset = movingAsset, let from = movingFrom, let to = movingTo {
                        let p0 = centerPoint(for: from, square: square)
                        let p1 = centerPoint(for: to, square: square)
                        let cx = p0.x + (p1.x - p0.x) * moveProgress
                        let cy = p0.y + (p1.y - p0.y) * moveProgress
                        let lift = sin(Double(moveProgress) * .pi)
                        Image(asset)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .frame(width: square * 0.88, height: square * 0.88)
                            .scaleEffect(1.0 + 0.12 * lift)
                            .position(x: cx, y: cy)
                            .shadow(
                                color: Color.black.opacity(0.18 + 0.18 * lift),
                                radius: 3 + 7 * lift,
                                y: 2 + 5 * lift
                            )
                            .zIndex(50)
                            .allowsHitTesting(false)
                    }
                }
                .frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(
                            Color.white.opacity(isDarkMode ? 0.24 : 0.72),
                            lineWidth: 1.0
                        )
                )
                .padding(cardPad)
                .lgGlass(
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous),
                    interactive: false,
                    isDarkMode: isDarkMode
                )
                .shadow(color: Color.black.opacity(isDarkMode ? 0.45 : 0.12), radius: 22, y: 10)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            withAnimation(.linear(duration: 28).repeatForever(autoreverses: false)) {
                marqueeOffset = -560
            }
        }
        .opacity(isPlaceholder && !session.isModified ? 0.85 : 1)
        .animation(.snappy(duration: 0.25), value: isPlaceholder)
        .onChange(of: fen) { oldValue, newValue in
            if oldValue != newValue {
                session.reset()
            }
        }
    }

    private func marqueeRow(shift: Int, reverse: Bool) -> some View {
        let pills = (0..<12).map { marqueeColors[($0 + shift) % marqueeColors.count] }
        let offset = reverse ? -marqueeOffset - 560 : marqueeOffset
        return HStack(spacing: 12) {
            ForEach(0..<2, id: \.self) { _ in
                HStack(spacing: 12) {
                    ForEach(Array(pills.enumerated()), id: \.offset) { _, color in
                        Capsule()
                            .fill(color)
                            .frame(width: 82, height: 38)
                    }
                }
            }
        }
        .offset(x: offset)
        .fixedSize()
    }

    private func centerPoint(for index: Int, square: CGFloat) -> CGPoint {
        let boardRow = index / 8
        let boardCol = index % 8
        let viewRow = flipped ? 7 - boardRow : boardRow
        let viewCol = flipped ? 7 - boardCol : boardCol
        return CGPoint(
            x: (CGFloat(viewCol) + 0.5) * square,
            y: (CGFloat(viewRow) + 0.5) * square
        )
    }

    private func arrowOverlay(from: Int, to: Int, square: CGFloat) -> some View {
        let start = centerPoint(for: from, square: square)
        let end = centerPoint(for: to, square: square)
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        let ux = length > 0 ? dx / length : 0
        let uy = length > 0 ? dy / length : 0

        let headLength = square * 0.34
        let headWidth = square * 0.22
        let shaftWidth = max(4.5, square * 0.13)
        let shaftStart = CGPoint(x: start.x + ux * (square * 0.12), y: start.y + uy * (square * 0.12))
        let shaftEnd = CGPoint(x: end.x - ux * headLength * 0.78, y: end.y - uy * headLength * 0.78)

        let leftWing = CGPoint(
            x: end.x - ux * headLength - uy * headWidth,
            y: end.y - uy * headLength + ux * headWidth
        )
        let rightWing = CGPoint(
            x: end.x - ux * headLength + uy * headWidth,
            y: end.y - uy * headLength - ux * headWidth
        )

        return Canvas { context, _ in
            guard length > 4 else { return }

            // High-contrast crisp solid arrow (pure white in Dark, deep cobalt navy in Light)
            let arrowColor = isDarkMode
                ? Color.white.opacity(0.92)
                : Color(red: 0.07, green: 0.22, blue: 0.56).opacity(0.88)

            var line = Path()
            line.move(to: shaftStart)
            line.addLine(to: shaftEnd)
            context.stroke(
                line,
                with: .color(arrowColor),
                style: StrokeStyle(lineWidth: shaftWidth, lineCap: .round)
            )

            var head = Path()
            head.move(to: end)
            head.addLine(to: leftWing)
            head.addLine(to: rightWing)
            head.closeSubpath()
            context.fill(head, with: .color(arrowColor))
        }
    }

    private func tap(_ index: Int) {
        guard let position else { return }

        if let from = session.selected, from != index {
            let candidates = MoveGenerator.legalMoves(in: position)
                .filter { $0.from == from && $0.to == index }
            if let move = candidates.first {
                let next = position.applying(move)
                let asset: String = {
                    if case let .piece(kind, colour) = position.board[from] {
                        let k: String
                        switch kind {
                        case .pawn: k = "P"
                        case .knight: k = "N"
                        case .bishop: k = "B"
                        case .rook: k = "R"
                        case .queen: k = "Q"
                        case .king: k = "K"
                        }
                        return (colour == .white ? "w" : "b") + k
                    }
                    return ""
                }()

                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                let token = UUID()
                moveAnimToken = token
                if !asset.isEmpty {
                    var tx = Transaction()
                    tx.disablesAnimations = true
                    withTransaction(tx) {
                        movingAsset = asset
                        movingFrom = from
                        movingTo = index
                        moveProgress = 0.0
                    }
                }
                session.play(next.fen)

                // Start the glide on the next runloop tick so SwiftUI never coalesces 0 -> 1.
                DispatchQueue.main.async {
                    guard moveAnimToken == token else { return }
                    withAnimation(.timingCurve(0.20, 0.90, 0.25, 1.0, duration: 0.42)) {
                        moveProgress = 1.0
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.46) {
                    guard moveAnimToken == token else { return }
                    movingAsset = nil
                    movingFrom = nil
                    movingTo = nil
                }
                onMoveChanged?(next.fen)
                return
            }
            if case let .piece(_, colour) = position.board[index], colour == position.sideToMove {
                UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                withAnimation(.spring(response: 0.24, dampingFraction: 0.70)) {
                    session.selected = index
                    session.rejected = false
                }
                return
            }
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            withAnimation(.easeOut(duration: 0.16)) {
                session.flashRejected()
            }
            return
        }

        guard case let .piece(_, colour) = position.board[index], colour == position.sideToMove else {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.75)) { session.selected = nil }
            return
        }
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        withAnimation(.spring(response: 0.24, dampingFraction: 0.70)) {
            session.selected = session.selected == index ? nil : index
            session.rejected = false
        }
    }

    @ViewBuilder
    private func cellView(index: Int, viewRow: Int, viewCol: Int, square: CGFloat) -> some View {
        let cell = cells.indices.contains(index) ? cells[index] : nil
        let isLight = cell?.light ?? ((index / 8 + index % 8) % 2 == 0)
        let marked = highlight.contains(index)
        let isSelected = session.selected == index
        let isTarget = legalTargets.contains(index)
        let hasPiece = !(cell?.asset.isEmpty ?? true)

        let hideDuringSlide = (movingAsset != nil && movingTo == index)
        let isKingInCheck: Bool = {
            guard let pos = position, pos.isInCheck else { return false }
            if case let .piece(kind, color) = pos.board[index] {
                return kind == .king && color == pos.sideToMove
            }
            return false
        }()
        let coordColor = isLight
            ? (isDarkMode ? Color.white.opacity(0.55) : Color(red: 0.28, green: 0.30, blue: 0.42).opacity(0.68))
            : (isDarkMode ? Color.white.opacity(0.45) : Color.white.opacity(0.78))

        ZStack {
            Rectangle()
                .fill(isLight ? lightSquare : darkSquare)
                .overlay(
                    Rectangle().strokeBorder(
                        Color.white.opacity(isDarkMode ? 0.06 : 0.20),
                        lineWidth: 0.5
                    )
                )

            if isKingInCheck {
                Rectangle()
                    .fill(
                        RadialGradient(
                            colors: [
                                Color(red: 1.0, green: 0.22, blue: 0.34).opacity(0.72),
                                Color(red: 1.0, green: 0.22, blue: 0.34).opacity(0.18),
                            ],
                            center: .center,
                            startRadius: 2,
                            endRadius: square * 0.56
                        )
                    )
            }

            // Coordinates tucked inside the outer squares (ranks on left column, files on bottom row)
            if viewCol == 0 {
                Text("\(flipped ? viewRow + 1 : 8 - viewRow)")
                    .font(.system(size: max(8, square * 0.18), weight: .semibold, design: .monospaced))
                    .foregroundStyle(coordColor)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.top, 2)
                    .padding(.leading, 3)
            }
            if viewRow == 7 {
                let fileIdx = flipped ? 7 - viewCol : viewCol
                Text(String(UnicodeScalar(UInt8(97 + fileIdx))))
                    .font(.system(size: max(8, square * 0.18), weight: .semibold, design: .monospaced))
                    .foregroundStyle(coordColor)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.bottom, 1.5)
                    .padding(.trailing, 3)
            }

            if marked || isSelected {
                Rectangle()
                    .fill(highlightTint.opacity(isSelected ? 0.26 : 0.16))
            }

            if let cell, !cell.asset.isEmpty, !hideDuringSlide {
                Image(cell.asset)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .padding(square * 0.06)
                    .scaleEffect(isSelected ? 1.06 : 1.0)
                    .animation(.spring(response: 0.22, dampingFraction: 0.76), value: isSelected)
            }

            if isTarget {
                let indicatorColor = isDarkMode ? Color.white.opacity(0.32) : Color.black.opacity(0.22)
                if hasPiece {
                    // Minimal subtle capture ring
                    Circle()
                        .strokeBorder(indicatorColor, lineWidth: max(2.2, square * 0.07))
                        .padding(square * 0.06)
                        .transition(.opacity)
                } else {
                    // Minimal plain dot for legal moves
                    Circle()
                        .fill(indicatorColor)
                        .frame(width: square * 0.24, height: square * 0.24)
                        .transition(.opacity)
                }
            }
        }
        .animation(.easeOut(duration: 0.16), value: isTarget)
        .animation(.easeOut(duration: 0.14), value: isSelected)
        .frame(width: square, height: square)
        .contentShape(Rectangle())
        .onTapGesture { tap(index) }
    }
}
