import SwiftUI

/// Native SwiftUI Liquid Glass component library inspired by
/// https://liquidglass.onemorethink.dev/docs
/// Uses Apple's real iOS 26+ `.glassEffect(.regular.interactive(), ...)` with a
/// clean frosted fallback for iOS 17–25 so deployment target 17.0 stays intact.

// MARK: - Core Glass Modifier

enum LGButtonSize {
    case sm, md, lg, xl

    var height: CGFloat {
        switch self {
        case .sm: return 34
        case .md: return 40
        case .lg: return 48
        case .xl: return 56
        }
    }

    var horizontalPadding: CGFloat {
        switch self {
        case .sm: return 12
        case .md: return 16
        case .lg: return 20
        case .xl: return 24
        }
    }

    var fontSize: CGFloat {
        switch self {
        case .sm: return 11.5
        case .md: return 12.5
        case .lg: return 13.5
        case .xl: return 14.5
        }
    }
}

enum LGButtonMaterial {
    case clear
    case tinted(Color, foreground: Color = .white)
}

/// Press swell feedback modeled after GlassButton (press).
struct LGPressedButtonStyle: ButtonStyle {
    var swell: CGFloat = 1.035

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? swell : 1.0)
            .brightness(configuration.isPressed ? 0.055 : 0)
            .animation(.spring(response: 0.22, dampingFraction: 0.62), value: configuration.isPressed)
    }
}

extension View {
    @ViewBuilder
    func lgGlass<S: InsettableShape>(
        in shape: S,
        tint: Color? = nil,
        interactive: Bool = true,
        isDarkMode: Bool = false
    ) -> some View {
        if #available(iOS 26.0, *) {
            if let tint {
                self.glassEffect(
                    interactive ? .regular.tint(tint).interactive() : .regular.tint(tint),
                    in: shape
                )
            } else {
                // `.clear` delivers true Apple refractive liquid glass that bends & reflects content behind it.
                self.glassEffect(
                    interactive ? .clear.interactive() : .clear,
                    in: shape
                )
            }
        } else {
            self
                .background(
                    Group {
                        if let tint {
                            shape.fill(tint.opacity(isDarkMode ? 0.88 : 0.90))
                        } else {
                            shape.fill(
                                isDarkMode
                                    ? Color(red: 0.08, green: 0.08, blue: 0.12).opacity(0.28)
                                    : Color.white.opacity(0.18)
                            )
                        }
                    }
                )
                .background(.ultraThinMaterial, in: shape)
                .overlay(
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(isDarkMode ? 0.48 : 0.88),
                                Color.white.opacity(isDarkMode ? 0.08 : 0.22),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.9
                    )
                )
        }
    }
}

// MARK: - 1. GlassButton (Press)

struct LGButtonLabel<Content: View>: View {
    var size: LGButtonSize = .md
    var material: LGButtonMaterial = .clear
    var isDarkMode: Bool = false
    var fullWidth: Bool = false
    var iconOnly: Bool = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        let fg: Color = {
            switch material {
            case .clear:
                return isDarkMode ? .white : Color(red: 0.118, green: 0.106, blue: 0.165)
            case let .tinted(_, foreground):
                return foreground
            }
        }()

        let tintColor: Color? = {
            switch material {
            case .clear: return nil
            case let .tinted(color, _): return color
            }
        }()

        content()
            .font(.system(size: size.fontSize, weight: .bold))
            .foregroundStyle(fg)
            .padding(.horizontal, iconOnly ? 0 : size.horizontalPadding)
            .frame(width: iconOnly ? size.height : nil, height: size.height)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .lgGlass(in: Capsule(), tint: tintColor, interactive: true, isDarkMode: isDarkMode)
            .overlay(
                Capsule()
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(isDarkMode ? 0.32 : 0.75),
                                Color.white.opacity(0.05),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.8
                    )
            )
            .shadow(
                color: (tintColor ?? Color.black).opacity(tintColor != nil ? 0.32 : (isDarkMode ? 0.35 : 0.08)),
                radius: tintColor != nil ? 12 : 10,
                y: 4
            )
    }
}

struct LGButton<Content: View>: View {
    var size: LGButtonSize = .md
    var material: LGButtonMaterial = .clear
    var isDarkMode: Bool = false
    var fullWidth: Bool = false
    var iconOnly: Bool = false
    var action: () -> Void
    @ViewBuilder let label: () -> Content

    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            LGButtonLabel(
                size: size,
                material: material,
                isDarkMode: isDarkMode,
                fullWidth: fullWidth,
                iconOnly: iconOnly,
                content: label
            )
        }
        .buttonStyle(LGPressedButtonStyle())
    }
}

// MARK: - 2. GlassButtonGroup (Share — several buttons, one body of glass)

struct LGButtonGroup<Content: View>: View {
    var isDarkMode: Bool = false
    var height: CGFloat = 40
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 0) {
            content()
        }
        .frame(height: height)
        .padding(.horizontal, 4)
        .lgGlass(in: Capsule(), interactive: true, isDarkMode: isDarkMode)
        .overlay(
            Capsule()
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(isDarkMode ? 0.28 : 0.76),
                            Color.white.opacity(0.06),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.8
                )
        )
        .shadow(color: Color.black.opacity(isDarkMode ? 0.35 : 0.08), radius: 12, y: 5)
    }
}

struct LGButtonGroupItem: View {
    let icon: String
    let accessibilityLabel: String
    var isDarkMode: Bool = false
    var isDisabled: Bool = false
    var action: () -> Void

    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(isDarkMode ? .white : Color(red: 0.118, green: 0.106, blue: 0.165))
                .frame(width: 38, height: 34)
                .contentShape(Capsule())
        }
        .buttonStyle(LGPressedButtonStyle(swell: 1.08))
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.38 : 1.0)
        .accessibilityLabel(accessibilityLabel)
    }
}

struct LGButtonGroupSeparator: View {
    var isDarkMode: Bool = false

    var body: some View {
        Rectangle()
            .fill(Color.white.opacity(isDarkMode ? 0.16 : 0.55))
            .frame(width: 0.8, height: 18)
            .padding(.horizontal, 2)
    }
}

// MARK: - 3. GlassCard (Hold)

struct LGCard<Content: View>: View {
    var cornerRadius: CGFloat = 22
    var isDarkMode: Bool = false
    var padding: CGFloat = 16
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .padding(padding)
            .lgGlass(
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
                interactive: false,
                isDarkMode: isDarkMode
            )
            .shadow(color: Color.black.opacity(isDarkMode ? 0.42 : 0.08), radius: 18, y: 8)
    }
}

// MARK: - 4. GlassBadge (Flow — one short word or value)

struct LGBadge: View {
    let text: String
    var tint: Color? = nil
    var textColor: Color = .primary
    var isDarkMode: Bool = false

    var body: some View {
        Text(text)
            .font(.system(size: 11.5, weight: .bold, design: .monospaced))
            .monospacedDigit()
            .foregroundStyle(textColor)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .lgGlass(in: Capsule(), tint: tint, interactive: false, isDarkMode: isDarkMode)
    }
}

// MARK: - 5. GlassTabs Draggable Fluid Lens Navbar

struct LGTabItem: Identifiable, Equatable {
    let id: String
    let title: String
    let icon: String
}

struct LGDraggableTabBar: View {
    let items: [LGTabItem]
    @Binding var selectionID: String
    var isDarkMode: Bool
    var ink: Color
    var subtleInk: Color

    @State private var isDragging = false
    @State private var dragProgress: CGFloat = 0
    @State private var velocityStretch: CGFloat = 0
    @State private var lastDragX: CGFloat = 0
    @State private var lastHoveredIndex: Int = 0

    private var selectedIndex: Int {
        items.firstIndex(where: { $0.id == selectionID }) ?? 0
    }

    var body: some View {
        let count = max(1, items.count)
        let inset: CGFloat = 4
        let height: CGFloat = 52

        GeometryReader { geo in
            let trackWidth = max(1, geo.size.width - inset * 2)
            let slotWidth = trackWidth / CGFloat(count)
            let rawProgress = isDragging ? dragProgress : CGFloat(selectedIndex)
            let clampedProgress = min(CGFloat(count - 1), max(0, rawProgress))
            let lensX = inset + clampedProgress * slotWidth

            // Lens swells & stretches horizontally with drag velocity
            let stretch = isDragging ? min(0.18, abs(velocityStretch) * 0.012) : 0
            let swellScaleX = (isDragging ? 1.04 : 1.0) + stretch
            let swellScaleY: CGFloat = isDragging ? 1.16 : 1.0

            ZStack(alignment: .leading) {
                // True clear refractive liquid glass lens (bends & reflects colors behind it!)
                Color.clear
                    .frame(width: slotWidth, height: height - inset * 2)
                    .lgGlass(in: Capsule(), interactive: true, isDarkMode: isDarkMode)
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(isDragging ? 0.92 : (isDarkMode ? 0.56 : 0.88)),
                                        Color.white.opacity(0.10),
                                        Color.white.opacity(isDragging ? 0.52 : 0.22),
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: isDragging ? 1.2 : 0.9
                            )
                    )
                    .scaleEffect(x: swellScaleX, y: swellScaleY)
                    .shadow(
                        color: Color.black.opacity(isDragging ? (isDarkMode ? 0.50 : 0.18) : (isDarkMode ? 0.28 : 0.09)),
                        radius: isDragging ? 16 : 8,
                        y: isDragging ? 6 : 3
                    )
                    .offset(x: lensX)
                    .animation(
                        isDragging
                            ? .interactiveSpring(response: 0.14, dampingFraction: 0.80)
                            : .spring(response: 0.34, dampingFraction: 0.64),
                        value: isDragging ? dragProgress : CGFloat(selectedIndex)
                    )
                    .animation(.spring(response: 0.22, dampingFraction: 0.62), value: isDragging)
                    .animation(.spring(response: 0.18, dampingFraction: 0.72), value: velocityStretch)

                // Labels sit cleanly over the lens and magnify as the lens passes beneath them
                HStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        let distance = abs(clampedProgress - CGFloat(index))
                        let focus = max(0, 1.0 - distance)
                        let labelScale = 1.0 + (isDragging ? 0.08 : 0.02) * focus

                        HStack(spacing: 7) {
                            Image(systemName: item.icon)
                                .font(.system(size: 15, weight: focus > 0.5 ? .bold : .medium))
                            Text(item.title.uppercased())
                                .font(.system(size: 11, weight: .black, design: .monospaced))
                                .tracking(0.6)
                        }
                        .foregroundStyle(focus > 0.5 ? (isDarkMode ? .white : ink) : subtleInk)
                        .scaleEffect(labelScale)
                        .frame(width: slotWidth, height: height)
                        .animation(.easeOut(duration: 0.12), value: focus > 0.5)
                        .animation(.spring(response: 0.20, dampingFraction: 0.70), value: labelScale)
                    }
                }
                .padding(.horizontal, inset)
            }
            .frame(height: height)
            .lgGlass(in: Capsule(), interactive: true, isDarkMode: isDarkMode)
            .shadow(color: .black.opacity(isDarkMode ? 0.44 : 0.14), radius: 22, y: 10)
            .contentShape(Capsule())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let localX = value.location.x - inset - slotWidth * 0.5
                        let nextProgress = min(CGFloat(count - 1), max(0, localX / max(1, slotWidth)))

                        if !isDragging {
                            isDragging = true
                            lastDragX = value.location.x
                            lastHoveredIndex = selectedIndex
                            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                        }

                        velocityStretch = value.location.x - lastDragX
                        lastDragX = value.location.x
                        dragProgress = nextProgress

                        let hovered = Int(nextProgress.rounded())
                        if hovered != lastHoveredIndex && hovered >= 0 && hovered < count {
                            lastHoveredIndex = hovered
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        }
                    }
                    .onEnded { value in
                        let projectedX = value.predictedEndLocation.x - inset - slotWidth * 0.5
                        let rawTarget = (value.translation.width.magnitude < 8)
                            ? (value.location.x - inset) / max(1, slotWidth) - 0.5
                            : projectedX / max(1, slotWidth)
                        let targetIndex = min(count - 1, max(0, Int(rawTarget.rounded())))

                        withAnimation(.spring(response: 0.34, dampingFraction: 0.64)) {
                            velocityStretch = 0
                            isDragging = false
                            selectionID = items[targetIndex].id
                        }
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }
            )
        }
        .frame(height: height)
    }
}

// MARK: - 6. GlassSwitch (Flip — knob swells into clear glass as it crosses)

struct LGSwitch: View {
    @Binding var isOn: Bool
    var activeTint: Color
    var isDarkMode: Bool = false
    @State private var crossing = false

    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(.spring(response: 0.22, dampingFraction: 0.65)) {
                crossing = true
                isOn.toggle()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.20) {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.72)) {
                    crossing = false
                }
            }
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(isOn ? activeTint.opacity(0.92) : Color.black.opacity(isDarkMode ? 0.55 : 0.14))
                    .frame(width: 56, height: 32)
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.white.opacity(isDarkMode ? 0.20 : 0.58), lineWidth: 0.8)
                    )

                Circle()
                    .fill(crossing ? Color.white.opacity(0.55) : Color.white)
                    .frame(width: 26, height: 26)
                    .scaleEffect(x: crossing ? 1.28 : 1.0, y: crossing ? 1.18 : 1.0)
                    .shadow(color: .black.opacity(0.24), radius: 5, y: 2)
                    .padding(3)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isToggle)
    }
}

// MARK: - 8. Living Organic Blob Backdrop (Breathing / Swirling Mesh)

struct LivingBlobBackdrop: View {
    var isDarkMode: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate

            // Pronounced organic octopus-like drift & breathing frequencies
            let x1 = 0.28 + 0.34 * sin(t * 0.78) + 0.10 * cos(t * 0.43)
            let y1 = 0.24 + 0.26 * cos(t * 0.62)

            let x2 = 0.72 + 0.32 * cos(t * 0.71)
            let y2 = 0.50 + 0.30 * sin(t * 0.84) + 0.08 * sin(t * 0.41)

            let x3 = 0.35 + 0.34 * sin(t * 0.66 + 2.1)
            let y3 = 0.78 + 0.22 * cos(t * 0.79 + 1.0)

            let x4 = 0.68 + 0.28 * cos(t * 0.59 + 4.0)
            let y4 = 0.22 + 0.24 * sin(t * 0.92 + 0.7)

            let pulse1 = 1.0 + 0.22 * sin(t * 1.12)
            let pulse2 = 1.0 + 0.24 * cos(t * 0.96)
            let pulse3 = 1.0 + 0.20 * sin(t * 0.88 + 1.5)

            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                let baseR = max(w, h) * 0.48

                ZStack {
                    // Deeper base canvas so white never washes out the blobs
                    (isDarkMode
                        ? Color(red: 0.020, green: 0.020, blue: 0.032)
                        : Color(red: 0.82, green: 0.68, blue: 0.90))

                    // Blob 1 — Rich Bubblegum / Soft Baby Pink
                    RadialGradient(
                        colors: [
                            isDarkMode
                                ? Color(red: 1.0, green: 0.66, blue: 0.80).opacity(0.36)
                                : Color(red: 0.98, green: 0.38, blue: 0.66).opacity(0.92),
                            Color.clear,
                        ],
                        center: UnitPoint(x: x1, y: y1),
                        startRadius: 8,
                        endRadius: baseR * pulse1
                    )

                    // Blob 2 — Deep Orchid Lavender
                    RadialGradient(
                        colors: [
                            isDarkMode
                                ? Color(red: 0.68, green: 0.56, blue: 0.96).opacity(0.32)
                                : Color(red: 0.56, green: 0.44, blue: 0.92).opacity(0.90),
                            Color.clear,
                        ],
                        center: UnitPoint(x: x2, y: y2),
                        startRadius: 8,
                        endRadius: baseR * 1.02 * pulse2
                    )

                    // Blob 3 — Rich Pastel Sky / Periwinkle Blue
                    RadialGradient(
                        colors: [
                            isDarkMode
                                ? Color(red: 0.48, green: 0.78, blue: 1.0).opacity(0.28)
                                : Color(red: 0.30, green: 0.64, blue: 0.98).opacity(0.92),
                            Color.clear,
                        ],
                        center: UnitPoint(x: x3, y: y3),
                        startRadius: 8,
                        endRadius: baseR * 1.04 * pulse3
                    )

                    // Blob 4 — Warm Dusty Rose / Soft Peach
                    RadialGradient(
                        colors: [
                            isDarkMode
                                ? Color(red: 0.98, green: 0.72, blue: 0.82).opacity(0.26)
                                : Color(red: 0.96, green: 0.52, blue: 0.70).opacity(0.82),
                            Color.clear,
                        ],
                        center: UnitPoint(x: x4, y: y4),
                        startRadius: 8,
                        endRadius: baseR * 0.88 * pulse1
                    )
                }
                .blur(radius: isDarkMode ? 32 : 22)
                .ignoresSafeArea()
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

// MARK: - 7. GlassRangeSlider (Slide — thumb opens into a wide glass lens while dragging)

struct LGRangeSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 1
    var tint: Color
    var isDarkMode: Bool = false
    var onCommit: ((Double) -> Void)? = nil

    @State private var dragging = false

    private var fraction: Double {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0 }
        return min(1, max(0, (value - range.lowerBound) / span))
    }

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let thumbW: CGFloat = dragging ? 42 : 28
            let thumbH: CGFloat = dragging ? 30 : 24
            let usable = max(1, width - thumbW)
            let offsetX = usable * fraction

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.black.opacity(isDarkMode ? 0.52 : 0.12))
                    .frame(height: 8)
                Capsule()
                    .fill(tint)
                    .frame(width: max(8, offsetX + thumbW / 2), height: 8)

                Capsule()
                    .fill(dragging ? Color.white.opacity(0.62) : Color.white)
                    .frame(width: thumbW, height: thumbH)
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.white.opacity(0.95), lineWidth: 1)
                    )
                    .shadow(color: (dragging ? tint : Color.black).opacity(dragging ? 0.45 : 0.22), radius: dragging ? 10 : 5, y: 2)
                    .offset(x: offsetX)
                    .animation(.spring(response: 0.22, dampingFraction: 0.72), value: dragging)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        if !dragging {
                            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                            dragging = true
                        }
                        let pct = min(1, max(0, gesture.location.x / width))
                        let raw = range.lowerBound + pct * (range.upperBound - range.lowerBound)
                        let snapped = (raw / step).rounded() * step
                        value = min(range.upperBound, max(range.lowerBound, snapped))
                    }
                    .onEnded { _ in
                        dragging = false
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        onCommit?(value)
                    }
            )
        }
        .frame(height: 36)
    }
}
