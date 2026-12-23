import PhotosUI
import SwiftUI
import UserNotifications

/// Checkmate — Dreamy pastel chess companion (Light & Velvet Dark mode)
/// with a real native iOS Liquid Glass floating tab bar and only two focused tabs:
/// Board (interactive + screenshot analysis) and Live (real-time broadcast banners).
struct ContentView: View {
    private let store = CalibrationStore()

    private enum PickIntent { case calibrate, analyse }
    private enum AppTab: String, CaseIterable {
        case board = "Board"
        case live = "Live"

        var icon: String {
            switch self {
            case .board: return "checkerboard.rectangle"
            case .live: return "dot.radiowaves.left.and.right"
            }
        }
    }

    private let startFEN = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"

    @AppStorage("checkmate.darkMode") private var isDarkMode = false

    // MARK: Dreamy Pastel Palette (Light + Velvet Dark)

    private var topColor: Color {
        isDarkMode
            ? Color(red: 0.027, green: 0.027, blue: 0.039)  // True OLED Obsidian #07070A
            : Color(red: 1.0, green: 0.714, blue: 0.835)    // Bubblegum Pink
    }
    private var midColor: Color {
        isDarkMode
            ? Color(red: 0.043, green: 0.043, blue: 0.067)  // Deep Carbon #0B0B11
            : Color(red: 0.847, green: 0.780, blue: 0.969)  // Soft Lavender
    }
    private var bottomColor: Color {
        isDarkMode
            ? Color(red: 0.016, green: 0.016, blue: 0.024)  // Pure Pitch Black #040406
            : Color(red: 0.624, green: 0.847, blue: 1.0)    // Pastel Sky Blue
    }
    private var accent: Color {
        isDarkMode
            ? Color(red: 1.0, green: 0.714, blue: 0.804)    // Baby Pink #FFB6CD
            : Color(red: 0.910, green: 0.310, blue: 0.560)
    }
    private var accentForeground: Color {
        isDarkMode
            ? Color(red: 0.07, green: 0.05, blue: 0.09)     // Crisp obsidian on Baby Pink
            : .white
    }
    private var ink: Color {
        isDarkMode
            ? Color.white
            : Color(red: 0.118, green: 0.106, blue: 0.165)
    }
    private var subtleInk: Color {
        isDarkMode
            ? Color(red: 0.620, green: 0.620, blue: 0.702)  // Crisp Silver #9E9EB3
            : Color(red: 0.250, green: 0.220, blue: 0.320).opacity(0.80)
    }
    private var hairline: Color {
        isDarkMode ? Color.white.opacity(0.11) : Color.white.opacity(0.65)
    }
    private var glassFill: Color {
        isDarkMode ? Color(red: 0.078, green: 0.078, blue: 0.110) : Color.white.opacity(0.42)
    }
    private var mint: Color {
        isDarkMode
            ? Color(red: 0.0, green: 0.961, blue: 0.627)    // Electric Mint #00F5A0
            : Color(red: 0.08, green: 0.62, blue: 0.48)
    }
    private var rose: Color {
        isDarkMode
            ? Color(red: 1.0, green: 0.271, blue: 0.388)    // Neon Coral #FF4563
            : Color(red: 0.85, green: 0.18, blue: 0.38)
    }

    // MARK: State

    @State private var tab: AppTab = .board
    @State private var calibrationItem: PhotosPickerItem?
    @State private var analysisItem: PhotosPickerItem?

    @State private var busy = false
    @State private var tracking = false
    @State private var engineDepth = LocalStockfishBackend.storedDepth
    @State private var trackedFEN: String?
    @State private var notificationsGranted = false
    @State private var notificationsDenied = false
    @State private var broadcastTriggerCount = 0
    @State private var isBroadcasting = false

    @State private var bestMoveSAN: String?
    @State private var bestMoveUCI: String?
    @State private var evalText: String?
    @State private var pvMoves: [String] = []
    @State private var matchedBoard = ""
    @State private var plainHint = ""
    @State private var moveWhy = ""
    @State private var gameOverBanner: String?
    @State private var needsCalibration = false

    @State private var showSettings = false
    @State private var appeared = false
    @State private var pulsePhase = false
    @State private var breathe = false
    @State private var autoAnalyzeTask: Task<Void, Never>?
    @Namespace private var glassNavNS
    @StateObject private var session = BoardSession()
    @ObservedObject private var pip = LivePiPController.shared

    // MARK: Body

    var body: some View {
        ZStack(alignment: .top) {
            atmosphericBackdrop.ignoresSafeArea()

            // Full-bleed chess render starting at the very top edge down to 3/4 on Live tab
            if tab == .live {
                liveTopHeroBackdrop
                    .transition(.opacity)
            }

            VStack(spacing: 0) {
                topHeader
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 8)
                    .opacity(appeared ? 1 : 0)
                    .offset(y: appeared ? 0 : -10)

                Group {
                    switch tab {
                    case .board:
                        boardStage
                            .transition(.asymmetric(
                                insertion: .opacity.combined(with: .scale(scale: 0.97)),
                                removal: .opacity.combined(with: .scale(scale: 1.02))
                            ))
                    case .live:
                        liveStage
                            .transition(.asymmetric(
                                insertion: .opacity.combined(with: .scale(scale: 0.97)),
                                removal: .opacity.combined(with: .scale(scale: 1.02))
                            ))
                    }
                }
                .animation(.spring(response: 0.40, dampingFraction: 0.84), value: tab)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .opacity(appeared ? 1 : 0)
                .offset(y: appeared ? 0 : 12)
            }
        }
        .animation(.easeInOut(duration: 0.35), value: tab)
        .overlay(alignment: .bottom) {
            liquidGlassTabBar
                .padding(.horizontal, 24)
                .padding(.bottom, 10)
                .opacity(appeared ? 1 : 0)
                .offset(y: appeared ? 0 : 18)
        }
        .preferredColorScheme(isDarkMode ? .dark : .light)
        .sheet(isPresented: $showSettings) {
            SettingsSheet(store: store, tracking: $tracking, onRefresh: refresh)
        }
        .onAppear {
            refresh()
            applyDemoIfRequested()
            requestNotificationPermission()
            isBroadcasting = UIScreen.main.isCaptured
            withAnimation(.spring(response: 0.60, dampingFraction: 0.84)) {
                appeared = true
            }
            withAnimation(.easeInOut(duration: 2.4).repeatForever(autoreverses: true)) {
                pulsePhase = true
            }
            withAnimation(.easeInOut(duration: 6.0).repeatForever(autoreverses: true)) {
                breathe = true
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIScreen.capturedDidChangeNotification)) { _ in
            withAnimation(.spring(response: 0.35, dampingFraction: 0.78)) {
                isBroadcasting = UIScreen.main.isCaptured
            }
        }
        .onChange(of: calibrationItem) { _, item in
            guard let item else { return }
            Task { await handle(item, intent: .calibrate) }
        }
        .onChange(of: analysisItem) { _, item in
            guard let item else { return }
            Task { await handle(item, intent: .analyse) }
        }
    }

    // MARK: - Backdrop

    private var atmosphericBackdrop: some View {
        LivingBlobBackdrop(isDarkMode: isDarkMode)
    }

    // MARK: - Header (clean, minimal, zero redundant controls)

    private var topHeader: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 1) {
                Text("CHECKMATE")
                    .font(.system(size: 22, weight: .black).width(.expanded))
                    .tracking(-0.8)
                    .foregroundStyle(tab == .live ? Color.white : ink)
                Text(matchedBoard.isEmpty ? "LOCAL SF11 · d\(engineDepth)" : "\(matchedBoard.uppercased()) · d\(engineDepth)")
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(tab == .live ? Color.white.opacity(0.76) : subtleInk)
            }

            Spacer()

            HStack(spacing: 8) {
                LGButton(size: .md, material: .clear, isDarkMode: tab == .live ? true : isDarkMode, iconOnly: true) {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                        isDarkMode.toggle()
                    }
                } label: {
                    Image(systemName: isDarkMode ? "sun.max.fill" : "moon.fill")
                        .font(.system(size: 14, weight: .semibold))
                }
                .accessibilityLabel(isDarkMode ? "Light mode" : "Dark mode")

                LGButton(size: .md, material: .clear, isDarkMode: tab == .live ? true : isDarkMode, iconOnly: true) {
                    showSettings = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 14, weight: .semibold))
                }
                .accessibilityLabel("Settings")
            }
        }
    }

    // MARK: - Board Stage

    private var boardStage: some View {
        ScrollView {
            VStack(spacing: 14) {
                LiveBoard(
                    fen: trackedFEN ?? startFEN,
                    highlight: highlightSquares,
                    arrow: bestMoveArrow,
                    isPlaceholder: trackedFEN == nil,
                    onMoveChanged: { newFEN in
                        triggerAutoAnalyze(fen: newFEN)
                    },
                    session: session,
                    isDarkMode: isDarkMode
                )
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .overlay {
                    if let banner = gameOverBanner {
                        VStack(spacing: 8) {
                            Image(banner == "CHECKMATE" ? "BadgeMate" : "BadgeBalanced")
                                .resizable()
                                .interpolation(.high)
                                .scaledToFit()
                                .frame(width: 48, height: 48)
                            Text(banner)
                                .font(.system(size: 24, weight: .black).width(.expanded))
                                .tracking(0.6)
                                .foregroundStyle(.white)
                            Text(moveWhy)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.85))
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 18)
                        }
                        .padding(.vertical, 20)
                        .padding(.horizontal, 22)
                        .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
                        )
                        .shadow(color: .black.opacity(0.45), radius: 22, y: 10)
                        .transition(.scale(scale: 0.88).combined(with: .opacity))
                        .allowsHitTesting(false)
                    }
                }
                .animation(.spring(response: 0.36, dampingFraction: 0.72), value: gameOverBanner)
                .padding(.horizontal, 10)

                // Liquid GlassButtonGroup (Undo · Redo · Flip — best moves update automatically)
                HStack(spacing: 10) {
                    LGButtonGroup(isDarkMode: isDarkMode, height: 40) {
                        LGButtonGroupItem(
                            icon: "arrow.uturn.backward",
                            accessibilityLabel: "Undo",
                            isDarkMode: isDarkMode,
                            isDisabled: !session.canUndo
                        ) {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.74)) { session.undo() }
                            triggerAutoAnalyze(fen: session.current ?? trackedFEN ?? startFEN)
                        }
                        LGButtonGroupSeparator(isDarkMode: isDarkMode)
                        LGButtonGroupItem(
                            icon: "arrow.uturn.forward",
                            accessibilityLabel: "Redo",
                            isDarkMode: isDarkMode,
                            isDisabled: !session.canRedo
                        ) {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.74)) { session.redo() }
                            triggerAutoAnalyze(fen: session.current ?? trackedFEN ?? startFEN)
                        }
                        LGButtonGroupSeparator(isDarkMode: isDarkMode)
                        LGButtonGroupItem(
                            icon: "arrow.up.arrow.down",
                            accessibilityLabel: "Flip board",
                            isDarkMode: isDarkMode
                        ) {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.74)) { session.flipped.toggle() }
                        }
                    }

                    Spacer()

                    if busy {
                        HStack(spacing: 6) {
                            ProgressView().tint(accent).scaleEffect(0.78)
                            Text("THINKING")
                                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(subtleInk)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .lgGlass(in: Capsule(), interactive: false, isDarkMode: isDarkMode)
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))
                    }
                }
                .padding(.horizontal, 20)

                // Editorial Game Review analysis section on an almost-translucent Liquid Glass surface
                VStack(alignment: .leading, spacing: 10) {
                    if let move = bestMoveSAN {
                        let mood = moveMood(for: evalText)

                        // High-contrast crisp evaluation bar (White advantage vs Deep Charcoal track)
                        GeometryReader { barGeo in
                            let ratio = evalBarFraction(for: evalText)
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(Color(red: 0.08, green: 0.08, blue: 0.12).opacity(isDarkMode ? 0.85 : 0.68))
                                Capsule()
                                    .fill(Color.white)
                                    .frame(width: max(10, barGeo.size.width * ratio))
                                    .animation(.spring(response: 0.45, dampingFraction: 0.78), value: ratio)
                            }
                            .overlay(
                                Capsule().strokeBorder(Color.white.opacity(isDarkMode ? 0.24 : 0.45), lineWidth: 0.7)
                            )
                        }
                        .frame(height: 6)

                        HStack(spacing: 10) {
                            Image(mood.asset)
                                .resizable()
                                .interpolation(.high)
                                .scaledToFit()
                                .frame(width: 34, height: 34)
                                .shadow(color: mood.color.opacity(0.45), radius: 8, y: 2)

                            VStack(alignment: .leading, spacing: 0) {
                                Text(move)
                                    .font(.system(size: 21, weight: .black).width(.expanded))
                                    .foregroundStyle(ink)
                                    .contentTransition(.numericText())
                                Text(mood.label)
                                    .font(.system(size: 9.5, weight: .black, design: .monospaced))
                                    .tracking(0.8)
                                    .foregroundStyle(mood.color)
                            }

                            Spacer()

                            if let eval = evalText {
                                LGBadge(
                                    text: eval,
                                    tint: mood.color.opacity(0.22),
                                    textColor: isDarkMode ? .white : ink,
                                    isDarkMode: isDarkMode
                                )
                            }

                            LGBadge(
                                text: "d\(engineDepth)",
                                tint: nil,
                                textColor: subtleInk,
                                isDarkMode: isDarkMode
                            )
                        }

                        if !moveWhy.isEmpty {
                            takeTakeTakeText(moveWhy, baseColor: ink.opacity(isDarkMode ? 0.94 : 0.90))
                                .lineSpacing(6)
                                .fixedSize(horizontal: false, vertical: true)
                        } else if !plainHint.isEmpty {
                            takeTakeTakeText(plainHint, baseColor: ink.opacity(isDarkMode ? 0.94 : 0.90))
                                .lineSpacing(6)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else if busy {
                        HStack(spacing: 10) {
                            ProgressView().tint(accent)
                            Text("Finding best move…")
                                .font(.system(size: 14.5, weight: .medium))
                                .foregroundStyle(subtleInk)
                        }
                    } else {
                        Text("Tap a piece to explore moves or import a screenshot — Stockfish explains the best reply in plain English.")
                            .font(.system(size: 14.5, weight: .regular))
                            .foregroundStyle(subtleInk)
                            .lineSpacing(4)
                    }

                    if !pvMoves.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 7) {
                                ForEach(Array(pvMoves.enumerated()), id: \.offset) { idx, san in
                                    Text(san)
                                        .font(.system(size: 11.5, weight: idx == 0 ? .bold : .medium, design: .monospaced))
                                        .foregroundStyle(idx == 0 ? ink : subtleInk)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(
                                            idx == 0 ? accent.opacity(isDarkMode ? 0.24 : 0.18) : glassFill.opacity(0.6),
                                            in: Capsule()
                                        )
                                        .overlay(
                                            Capsule().strokeBorder(
                                                idx == 0 ? accent.opacity(0.6) : hairline,
                                                lineWidth: 0.7
                                            )
                                        )
                                }
                            }
                        }
                        .padding(.top, 2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18)
                .padding(.top, 2)

                if needsCalibration {
                    PhotosPicker(selection: $calibrationItem, matching: .images) {
                        LGButtonLabel(size: .md, material: .clear, isDarkMode: isDarkMode) {
                            Text("CALIBRATE THEME")
                                .font(.system(size: 11.5, weight: .black, design: .monospaced))
                                .tracking(0.8)
                                .foregroundStyle(accent)
                        }
                    }
                    .buttonStyle(LGPressedButtonStyle())
                }

                // Clear bottom spacing so floating Liquid Glass bar never overlaps content
                Spacer(minLength: 92)
            }
        }
        .scrollIndicators(.hidden)
    }

    // MARK: - Live Stage (Full-bleed from top edge to 3/4 with black progressive top & clean fade bottom)

    private var liveTopHeroBackdrop: some View {
        GeometryReader { geo in
            let heroHeight = geo.size.height * 0.76
            ZStack(alignment: .top) {
                // Full-bleed chess render starting at the very top edge, King positioned cleanly below CHECKMATE
                Image("LiveTopHero")
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: geo.size.width, height: heroHeight, alignment: .top)
                    .offset(y: 96)
                    .clipped()
                    .background(Color.black)
                    .mask(
                        LinearGradient(
                            stops: [
                                .init(color: .black, location: 0.0),
                                .init(color: .black, location: 0.56),
                                .init(color: .black.opacity(0.32), location: 0.78),
                                .init(color: .clear, location: 0.96),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                // Progressive blur + solid pure black fade behind status bar & white CHECKMATE header
                Image("LiveTopHero")
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: geo.size.width, height: heroHeight, alignment: .top)
                    .offset(y: 96)
                    .blur(radius: 20)
                    .clipped()
                    .mask(
                        LinearGradient(
                            stops: [
                                .init(color: .black, location: 0.0),
                                .init(color: .black.opacity(0.85), location: 0.13),
                                .init(color: .clear, location: 0.25),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                LinearGradient(
                    stops: [
                        .init(color: Color.black, location: 0.0),
                        .init(color: Color.black.opacity(0.88), location: 0.14),
                        .init(color: Color.black.opacity(0.36), location: 0.22),
                        .init(color: Color.clear, location: 0.30),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(width: geo.size.width, height: heroHeight)
            }
            .frame(width: geo.size.width, height: heroHeight, alignment: .top)
        }
        .ignoresSafeArea(edges: .top)
        .allowsHitTesting(false)
    }

    private var liveStage: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)

            // Tight bottom stack right above the floating Liquid Glass navbar
            VStack(spacing: 12) {
                VStack(spacing: 6) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(isBroadcasting ? mint : accent)
                            .frame(width: 7, height: 7)
                            .scaleEffect(pulsePhase ? 1.25 : 0.85)
                            .shadow(color: (isBroadcasting ? mint : accent).opacity(0.75), radius: 5)
                        Text(isBroadcasting ? "LIVE" : "READY")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .tracking(0.6)
                            .foregroundStyle(isBroadcasting ? mint : (isDarkMode ? accent : ink))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .lgGlass(
                        in: Capsule(),
                        tint: (isBroadcasting ? mint : accent).opacity(0.20),
                        interactive: false,
                        isDarkMode: isDarkMode
                    )

                    Text(isBroadcasting ? "LIVE · ON" : "LIVE MODE")
                        .font(.system(size: 32, weight: .black).width(.expanded))
                        .tracking(-0.8)
                        .foregroundStyle(isBroadcasting ? mint : ink)
                        .contentTransition(.opacity)

                    Text(isBroadcasting
                         ? "Screen broadcast is active. Switch to Lichess, Chess.com, or TakeTakeTake."
                         : "Instant plain-English best moves while playing any chess app.")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(subtleInk)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                        .lineSpacing(2)
                }

                if !notificationsGranted {
                    LGCard(cornerRadius: 18, isDarkMode: isDarkMode, padding: 12) {
                        HStack(spacing: 12) {
                            Image(systemName: "bell.slash")
                                .foregroundStyle(rose)
                            Text("Enable banner alerts")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(ink)
                            Spacer()
                            LGButton(
                                size: .sm,
                                material: .tinted(accent, foreground: accentForeground),
                                isDarkMode: isDarkMode
                            ) {
                                if notificationsDenied, let url = URL(string: UIApplication.openSettingsURLString) {
                                    UIApplication.shared.open(url)
                                } else {
                                    requestNotificationPermission()
                                }
                            } label: {
                                Text(notificationsDenied ? "SETTINGS" : "ALLOW")
                                    .font(.system(size: 11, weight: .black, design: .monospaced))
                            }
                        }
                    }
                    .padding(.horizontal, 24)
                }

                // Compact Floating Pill (PiP) toggle — keeps Checkmate + Dynamic Island alive over Lichess!
                LGButton(
                    size: .md,
                    material: pip.isActive ? .tinted(accent, foreground: accentForeground) : .clear,
                    isDarkMode: isDarkMode,
                    fullWidth: true
                ) {
                    pip.toggle()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: pip.isActive ? "pip.exit" : "pip.enter")
                            .font(.system(size: 14, weight: .bold))
                        Text(pip.isActive ? "HIDE FLOATING PILL" : "SHOW FLOATING PILL")
                            .font(.system(size: 12, weight: .black, design: .monospaced))
                            .tracking(0.6)
                    }
                }
                .padding(.horizontal, 24)

                // Distinct Start (Mint) vs Stop (Coral) GlassButton backed by ReplayKit picker
                ZStack {
                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        broadcastTriggerCount += 1
                    } label: {
                        LGButtonLabel(
                            size: .xl,
                            material: .tinted(
                                isBroadcasting ? rose : mint,
                                foreground: isBroadcasting ? .white : (isDarkMode ? Color(red: 0.04, green: 0.08, blue: 0.06) : .white)
                            ),
                            isDarkMode: isDarkMode,
                            fullWidth: true
                        ) {
                            HStack(spacing: 10) {
                                Image(systemName: isBroadcasting ? "stop.circle.fill" : "record.circle")
                                    .font(.system(size: 17, weight: .bold))
                                Text(isBroadcasting ? "STOP BROADCAST" : "START BROADCAST")
                                    .font(.system(size: 13.5, weight: .black, design: .monospaced))
                                    .tracking(0.8)
                            }
                        }
                    }
                    .buttonStyle(LGPressedButtonStyle())

                    BroadcastPickerView(triggerCount: $broadcastTriggerCount)
                        .frame(height: 54)
                        .frame(maxWidth: .infinity)
                        .opacity(0.02)
                }
                .frame(height: 54)
                .padding(.horizontal, 24)

                Text("LOCAL STOCKFISH 11 · d6 INSTANT")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(subtleInk)
            }
            .padding(.top, 8)
            .padding(.bottom, 78)
        }
    }

    // MARK: - GlassTabs Navbar + Tinted GlassButton (from liquidglass.onemorethink.dev/docs)

    @ViewBuilder
    private var liquidGlassTabBar: some View {
        HStack(spacing: 10) {
            // Draggable fluid GlassTabs navbar (Board · Live)
            LGDraggableTabBar(
                items: AppTab.allCases.map { LGTabItem(id: $0.rawValue, title: $0.rawValue, icon: $0.icon) },
                selectionID: Binding(
                    get: { tab.rawValue },
                    set: { newID in
                        if let next = AppTab(rawValue: newID) {
                            withAnimation(.spring(response: 0.36, dampingFraction: 0.78)) {
                                tab = next
                            }
                        }
                    }
                ),
                isDarkMode: isDarkMode,
                ink: ink,
                subtleInk: subtleInk
            )

            // Separate circular tinted GlassButton (Screenshot Analyze, >= 8pt gap per docs)
            PhotosPicker(selection: $analysisItem, matching: .images) {
                LGButtonLabel(
                    size: .lg,
                    material: .tinted(accent, foreground: accentForeground),
                    isDarkMode: isDarkMode,
                    iconOnly: true
                ) {
                    Image(systemName: busy ? "hourglass" : "plus")
                        .font(.system(size: 19, weight: .bold))
                }
            }
            .buttonStyle(LGPressedButtonStyle(swell: 1.06))
            .disabled(busy)
            .accessibilityLabel("Analyze screenshot")
        }
    }

    // MARK: - Derived

    private var bestMoveArrow: (from: Int, to: Int)? {
        let squares = highlightSquares
        guard squares.count == 2 else { return nil }
        return (from: squares[0], to: squares[1])
    }

    private var highlightSquares: [Int] {
        guard let uci = bestMoveUCI, uci.count >= 4 else { return [] }
        func index(_ square: Substring) -> Int? {
            guard square.count == 2,
                  let fileChar = square.first,
                  let fileAscii = fileChar.asciiValue,
                  let rank = Int(String(square.last ?? "0")),
                  (1...8).contains(rank)
            else { return nil }
            let file = Int(fileAscii) - 97
            guard (0...7).contains(file) else { return nil }
            return (8 - rank) * 8 + file
        }
        let chars = Array(uci)
        return [index(Substring(String(chars[0...1]))), index(Substring(String(chars[2...3])))]
            .compactMap { $0 }
    }

    // MARK: - Actions

    private func requestNotificationPermission() {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            DispatchQueue.main.async {
                switch settings.authorizationStatus {
                case .authorized, .provisional, .ephemeral:
                    notificationsGranted = true
                    notificationsDenied = false
                case .denied:
                    notificationsGranted = false
                    notificationsDenied = true
                case .notDetermined:
                    center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                        DispatchQueue.main.async {
                            notificationsGranted = granted
                            notificationsDenied = !granted
                        }
                    }
                @unknown default:
                    notificationsGranted = false
                }
            }
        }
    }

    private func applyDemoIfRequested() {
        guard UserDefaults.standard.bool(forKey: "snse-demo") else { return }
        bestMoveSAN = "Nxe4"
        bestMoveUCI = "f6e4"
        evalText = "+3.37"
        pvMoves = ["Nxe4", "dxe4", "Qe5", "f3"]
        matchedBoard = "Lichess"
        plainHint = "Take knight on e4."
        moveWhy = "You take a knight with your knight. Wins material and keeps pressure in the center, giving you a clear edge."
        trackedFEN = "r3k2r/1p3ppp/p3pn2/8/P1pPN3/5NP1/1q3P1P/R2QR1K1 b kq - 1 4"
        tracking = true
    }

    private func refresh() {
        trackedFEN = store.trackedFEN
        tracking = LiveActivityController.isRunning
        engineDepth = LocalStockfishBackend.shared.currentDepth
    }

    private func triggerAutoAnalyze(fen: String) {
        autoAnalyzeTask?.cancel()
        autoAnalyzeTask = Task {
            await analyzePositionLive(fen: fen)
        }
    }

    private func analyzePositionLive(fen: String) async {
        guard !Task.isCancelled else { return }

        // Instant local checkmate / stalemate detection before calling Stockfish.
        if let pos = ChessPosition(fen: fen), MoveGenerator.legalMoves(in: pos).isEmpty {
            let isMate = pos.isInCheck
            let winner = pos.sideToMove == .white ? "Black" : "White"
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            withAnimation(.spring(response: 0.36, dampingFraction: 0.72)) {
                gameOverBanner = isMate ? "CHECKMATE" : "STALEMATE"
                bestMoveSAN = isMate ? "CHECKMATE" : "STALEMATE"
                bestMoveUCI = nil
                pvMoves = []
                evalText = isMate ? "#" : "½–½"
                plainHint = isMate ? "\(winner) wins by checkmate." : "Draw by stalemate."
                moveWhy = isMate
                    ? "\(winner) wins — the opponent's king is in check with no legal escape squares."
                    : "No legal moves remain and the king is not in check — the game ends in a draw."
                busy = false
            }
            return
        }

        gameOverBanner = nil
        busy = true
        defer {
            if !Task.isCancelled {
                busy = false
            }
        }
        do {
            let outcome = try await AnalysisPipeline.analyzePosition(fen: fen)
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.30, dampingFraction: 0.78)) {
                present(outcome)
            }
            if let move = outcome.move {
                LivePiPController.shared.update(
                    move: move.displayMove,
                    uci: move.uci,
                    evalText: outcome.playerEval.isEmpty ? move.evalText : outcome.playerEval
                )
                await LiveActivityController.ensureRunning()
                await LiveActivityController.update(
                    move,
                    why: outcome.why,
                    trusted: true,
                    playerEval: outcome.playerEval,
                    pieceSymbol: outcome.pieceSymbol,
                    tip: outcome.tip
                )
            }
            tracking = LiveActivityController.isRunning
        } catch {
            guard !Task.isCancelled else { return }
            plainHint = Self.recovery(for: error)
        }
    }

    private func handle(_ item: PhotosPickerItem, intent: PickIntent) async {
        busy = true
        defer {
            busy = false
            calibrationItem = nil
            analysisItem = nil
        }
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                plainHint = "Could not load that image."
                return
            }
            switch intent {
            case .calibrate:
                let read = try await AnalysisPipeline.calibrateOffMain(imageData: data)
                needsCalibration = false
                refresh()
                plainHint = "Theme saved (distance \(read.worstShapeDistance))."
            case .analyse:
                let outcome = try await AnalysisPipeline.analyzeAndPublish(imageData: data)
                refresh()
                present(outcome)
                tab = .board
            }
        } catch {
            bestMoveSAN = nil
            bestMoveUCI = nil
            pvMoves = []
            evalText = nil
            plainHint = Self.recovery(for: error)
            switch error as? BoardError {
            case .differentBoard?, .notCalibrated?, .verificationFailed?:
                needsCalibration = true
            default:
                needsCalibration = false
            }
        }
    }

    private func present(_ outcome: AnalysisPipeline.Outcome) {
        bestMoveSAN = outcome.move?.displayMove
        bestMoveUCI = outcome.move?.uci
        evalText = outcome.move.map { outcome.playerEval.isEmpty ? $0.evalText : outcome.playerEval }
        pvMoves = outcome.move?.principalVariation
            .split(separator: " ")
            .prefix(5)
            .map(String.init) ?? []
        matchedBoard = outcome.boardProfileName
        plainHint = outcome.tip.isEmpty ? "" : outcome.tip
        moveWhy = outcome.why
        needsCalibration = false
        if outcome.move == nil {
            plainHint = outcome.failure ?? "Stockfish returned no move."
            moveWhy = ""
            needsCalibration = !outcome.trusted
        }
    }

    private func moveMood(for evalText: String?) -> (label: String, asset: String, color: Color) {
        guard let raw = evalText?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else {
            return ("BEST", "BadgeStrong", accent)
        }
        if raw.contains("M") {
            let neg = raw.hasPrefix("-")
            return (neg ? "WATCH OUT" : "FORCED MATE", neg ? "BadgeDanger" : "BadgeMate", neg ? rose : Color(red: 0.96, green: 0.68, blue: 0.14))
        }
        let cleaned = raw.replacingOccurrences(of: "+", with: "")
        let val = Double(cleaned) ?? 0
        if val >= 3.0 { return ("CRUSHING", "BadgeCrushing", mint) }
        if val >= 1.0 { return ("STRONG", "BadgeStrong", Color(red: 0.22, green: 0.64, blue: 0.98)) }
        if val > -1.0 { return ("BALANCED", "BadgeBalanced", isDarkMode ? accent : Color(red: 0.56, green: 0.42, blue: 0.92)) }
        if val > -3.0 { return ("TRICKY", "BadgeTricky", Color(red: 0.95, green: 0.56, blue: 0.14)) }
        return ("DANGER", "BadgeDanger", rose)
    }

    private func evalBarFraction(for evalText: String?) -> CGFloat {
        guard let raw = evalText?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return 0.5 }
        if raw.contains("M") { return raw.hasPrefix("-") ? 0.06 : 0.94 }
        let val = Double(raw.replacingOccurrences(of: "+", with: "")) ?? 0
        let clamped = max(-6.0, min(6.0, val))
        return CGFloat(0.5 + clamped / 12.0)
    }

    /// Renders TakeTakeTake-exact inline rounded bordered square chips (`[e4]`, `[e3]`)
    /// directly inside the flowing paragraph using crisp CoreGraphics UIImages.
    private func takeTakeTakeText(_ text: String, baseColor: Color) -> Text {
        let pattern = #"\b[a-h][1-8]\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return Text(text)
                .font(.system(size: 15.5, weight: .regular))
                .foregroundColor(baseColor)
        }

        let nsString = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsString.length))
        if matches.isEmpty {
            return Text(text)
                .font(.system(size: 15.5, weight: .regular))
                .foregroundColor(baseColor)
        }

        var output = Text("")
        var cursor = 0
        for (idx, match) in matches.enumerated() {
            if match.range.location > cursor {
                let prefix = nsString.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
                output = output + Text(prefix)
                    .font(.system(size: 15.5, weight: .regular))
                    .foregroundColor(baseColor)
            }
            let square = nsString.substring(with: match.range)
            let isFirst = (idx == 0)
            let borderUI = isFirst
                ? UIColor(red: 0.28, green: 0.62, blue: 1.0, alpha: 1.0)   // TakeTakeTake sky-blue border
                : UIColor(red: 0.90, green: 0.60, blue: 0.28, alpha: 1.0)  // TakeTakeTake warm amber border
            let chipImage = Self.renderSquareChip(square, borderColor: borderUI, isDarkMode: isDarkMode)
            output = output + Text(Image(uiImage: chipImage)).baselineOffset(-4)
            cursor = match.range.location + match.range.length
        }

        if cursor < nsString.length {
            let suffix = nsString.substring(from: cursor)
            output = output + Text(suffix)
                .font(.system(size: 15.5, weight: .regular))
                .foregroundColor(baseColor)
        }
        return output
    }

    private static func renderSquareChip(_ square: String, borderColor: UIColor, isDarkMode: Bool) -> UIImage {
        let font = UIFont.monospacedSystemFont(ofSize: 13.5, weight: .semibold)
        let textColor = isDarkMode ? UIColor.white : UIColor(red: 0.12, green: 0.11, blue: 0.16, alpha: 1.0)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: textColor]
        let textSize = (square as NSString).size(withAttributes: attrs)
        let padX: CGFloat = 6.5
        let padY: CGFloat = 2.5
        let size = CGSize(width: ceil(textSize.width + padX * 2), height: ceil(textSize.height + padY * 2))

        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            let rect = CGRect(origin: .zero, size: size).insetBy(dx: 0.9, dy: 0.9)
            let path = UIBezierPath(roundedRect: rect, cornerRadius: 6)

            let fillColor = isDarkMode
                ? UIColor(red: 0.08, green: 0.08, blue: 0.11, alpha: 0.72)
                : UIColor(white: 1.0, alpha: 0.65)
            fillColor.setFill()
            path.fill()

            borderColor.setStroke()
            path.lineWidth = 1.4
            path.stroke()

            let drawPoint = CGPoint(
                x: (size.width - textSize.width) / 2,
                y: (size.height - textSize.height) / 2
            )
            (square as NSString).draw(at: drawPoint, withAttributes: attrs)
        }
    }

    static func recovery(for error: Error) -> String {
        switch error {
        case BoardError.notCalibrated:
            return "Calibrate once with a starting-position screenshot."
        case BoardError.boardNotFound:
            return "No chess board found. Frame the full 8×8 board."
        case BoardError.verificationFailed:
            return "That didn't look like a starting position. Try again."
        case BoardError.differentBoard:
            return "New board theme. Calibrate once from a starting position."
        case let BoardError.unknownSquare(rank, file, _):
            return "Square \(file + 1)/\(8 - rank) was unreadable. Try another frame."
        default:
            return "\(error)"
        }
    }
}
