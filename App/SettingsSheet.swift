import PhotosUI
import SwiftUI

/// Atmospheric misty slate-blue & warm umber Settings sheet matching Checkmate's design.
struct SettingsSheet: View {
    let store: CalibrationStore
    @Binding var tracking: Bool
    var onRefresh: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var calibrationItem: PhotosPickerItem?
    @State private var profiles: [BoardProfile] = []
    @State private var depth: Double = Double(LocalStockfishBackend.storedDepth)
    @State private var busy = false
    @State private var message: String?

    @AppStorage("checkmate.darkMode") private var isDarkMode = false

    private var slateTop: Color {
        isDarkMode
            ? Color(red: 0.027, green: 0.027, blue: 0.039)  // True OLED Obsidian #07070A
            : Color(red: 1.0, green: 0.714, blue: 0.835)
    }
    private var smokeMid: Color {
        isDarkMode
            ? Color(red: 0.043, green: 0.043, blue: 0.067)  // Deep Carbon #0B0B11
            : Color(red: 0.847, green: 0.780, blue: 0.969)
    }
    private var umberBottom: Color {
        isDarkMode
            ? Color(red: 0.016, green: 0.016, blue: 0.024)  // Pure Pitch Black #040406
            : Color(red: 0.624, green: 0.847, blue: 1.0)
    }
    private var skyBlue: Color {
        isDarkMode
            ? Color(red: 1.0, green: 0.714, blue: 0.804)    // Baby Pink #FFB6CD
            : Color(red: 0.910, green: 0.310, blue: 0.560)
    }
    private var accentForeground: Color {
        isDarkMode
            ? Color(red: 0.07, green: 0.05, blue: 0.09)
            : .white
    }
    private var softWhite: Color {
        isDarkMode
            ? Color.white
            : Color(red: 0.118, green: 0.106, blue: 0.165)
    }
    private var subtleInk: Color {
        isDarkMode
            ? Color(red: 0.620, green: 0.620, blue: 0.702)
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
            ? Color(red: 0.0, green: 0.961, blue: 0.627)
            : Color(red: 0.08, green: 0.62, blue: 0.48)
    }
    private var rose: Color {
        isDarkMode
            ? Color(red: 1.0, green: 0.271, blue: 0.388)
            : Color(red: 0.85, green: 0.18, blue: 0.38)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                LivingBlobBackdrop(isDarkMode: isDarkMode)

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack {
                            Text("SETTINGS")
                                .font(.system(size: 26, weight: .black).width(.expanded))
                                .tracking(-0.6)
                                .foregroundStyle(softWhite)
                            Spacer()
                            LGButton(size: .sm, material: .tinted(skyBlue, foreground: accentForeground), isDarkMode: isDarkMode) {
                                dismiss()
                            } label: {
                                Text("DONE")
                                    .font(.system(size: 11.5, weight: .black, design: .monospaced))
                                    .tracking(0.8)
                            }
                        }

                        // Appearance card (LGCard + LGSwitch)
                        LGCard(cornerRadius: 20, isDarkMode: isDarkMode, padding: 16) {
                            HStack {
                                Image(systemName: isDarkMode ? "moon.stars.fill" : "sun.max.fill")
                                    .foregroundStyle(skyBlue)
                                Text("Dark Mode")
                                    .font(.system(size: 14.5, weight: .semibold))
                                    .foregroundStyle(softWhite)
                                Spacer()
                                LGSwitch(isOn: $isDarkMode, activeTint: skyBlue, isDarkMode: isDarkMode)
                            }
                        }

                        // Engine glass card (LGCard + LGBadge + LGRangeSlider)
                        LGCard(cornerRadius: 22, isDarkMode: isDarkMode, padding: 18) {
                            VStack(alignment: .leading, spacing: 14) {
                                HStack(alignment: .center) {
                                    Text("Stockfish 11 Depth")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(softWhite)
                                    Spacer()
                                    LGBadge(
                                        text: "d\(Int(depth))",
                                        tint: skyBlue.opacity(0.22),
                                        textColor: skyBlue,
                                        isDarkMode: isDarkMode
                                    )
                                }

                                LGRangeSlider(
                                    value: $depth,
                                    range: Double(LocalStockfishBackend.minDepth)...Double(LocalStockfishBackend.maxDepth),
                                    step: 1,
                                    tint: skyBlue,
                                    isDarkMode: isDarkMode
                                ) { newValue in
                                    LocalStockfishBackend.shared.setDepth(Int(newValue))
                                    onRefresh()
                                    message = "Search depth set to d\(Int(newValue))"
                                }

                                Text(depthHint)
                                    .font(.system(size: 12))
                                    .foregroundStyle(subtleInk)

                                Divider().background(hairline)

                                NavigationLink {
                                    EngineProbeView()
                                } label: {
                                    rowLink("Benchmark Engine", icon: "gauge.with.dots.needle.67percent", tint: softWhite)
                                }
                                .buttonStyle(LGPressedButtonStyle(swell: 1.015))

                                Button {
                                    Task {
                                        await AnalysisPipeline.clearEngineCache()
                                        message = "Position cache cleared"
                                    }
                                } label: {
                                    rowLink("Clear Position Cache", icon: "trash", tint: rose)
                                }
                                .buttonStyle(LGPressedButtonStyle(swell: 1.015))
                            }
                        }

                        // Saved themes glass card
                        LGCard(cornerRadius: 22, isDarkMode: isDarkMode, padding: 18) {
                            VStack(spacing: 12) {
                                HStack {
                                    Text("Board Themes")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(softWhite)
                                    Spacer()
                                }

                                profileRow(
                                    name: "Lichess",
                                    detail: "Built-in · works automatically",
                                    light: [240, 217, 181],
                                    dark: [181, 136, 99],
                                    onDelete: nil
                                )

                                ForEach(profiles) { profile in
                                    Divider().background(hairline)
                                    profileRow(
                                        name: profile.name,
                                        detail: "\(Int(profile.squareSize)) px/sq · \(SettingsSheet.dateText(profile.createdAt))",
                                        light: profile.lightRGB,
                                        dark: profile.darkRGB,
                                        onDelete: {
                                            store.deleteProfile(id: profile.id)
                                            refresh()
                                            onRefresh()
                                        }
                                    )
                                }

                                PhotosPicker(selection: $calibrationItem, matching: .images) {
                                    LGButtonLabel(
                                        size: .lg,
                                        material: .tinted(skyBlue, foreground: accentForeground),
                                        isDarkMode: isDarkMode,
                                        fullWidth: true
                                    ) {
                                        HStack(spacing: 8) {
                                            if busy {
                                                ProgressView().tint(accentForeground).scaleEffect(0.85)
                                            } else {
                                                Image(systemName: "plus")
                                            }
                                            Text(busy ? "CALIBRATING…" : "ADD BOARD THEME")
                                                .font(.system(size: 12.5, weight: .black, design: .monospaced))
                                                .tracking(0.6)
                                        }
                                    }
                                }
                                .buttonStyle(LGPressedButtonStyle())
                                .disabled(busy)
                                .padding(.top, 4)
                            }
                        }

                        if let message {
                            Text(message)
                                .font(.system(size: 12.5))
                                .foregroundStyle(mint)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(mint.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(mint.opacity(0.35), lineWidth: 0.8))
                        }

                        Text("Free Apple personal teams expire every 7 days (enforced by iOS). Use a paid Apple Developer account for 1-year signing, or SideStore / AltStore for Wi-Fi refresh.")
                            .font(.system(size: 12))
                            .foregroundStyle(subtleInk)
                            .lineSpacing(3)
                            .padding(.horizontal, 4)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 18)
                    .padding(.bottom, 34)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .onAppear(perform: refresh)
            .onChange(of: calibrationItem) { _, item in
                guard let item else { return }
                Task { await calibrate(item) }
            }
        }
        .preferredColorScheme(isDarkMode ? .dark : .light)
    }

    private func rowLink(_ title: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14))
                .foregroundStyle(tint)
                .frame(width: 22)
            Text(title)
                .font(.system(size: 14.5, weight: .medium))
                .foregroundStyle(tint)
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 12))
                .foregroundStyle(subtleInk)
        }
        .padding(.vertical, 4)
    }

    private func profileRow(name: String, detail: String, light: [Int]?, dark: [Int]?, onDelete: (() -> Void)?) -> some View {
        let lColor: Color = (light?.count == 3)
            ? Color(red: Double(light![0]) / 255, green: Double(light![1]) / 255, blue: Double(light![2]) / 255)
            : Color(red: 0.96, green: 0.97, blue: 0.98)
        let dColor: Color = (dark?.count == 3)
            ? Color(red: Double(dark![0]) / 255, green: Double(dark![1]) / 255, blue: Double(dark![2]) / 255)
            : Color(red: 0.62, green: 0.69, blue: 0.75)

        return HStack(spacing: 12) {
            VStack(spacing: 0) {
                HStack(spacing: 0) { Rectangle().fill(lColor); Rectangle().fill(dColor) }
                HStack(spacing: 0) { Rectangle().fill(dColor); Rectangle().fill(lColor) }
            }
            .frame(width: 30, height: 30)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(hairline, lineWidth: 0.8))

            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.system(size: 14.5, weight: .medium))
                    .foregroundStyle(softWhite)
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(subtleInk)
            }
            Spacer()
            if let onDelete {
                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash")
                        .font(.system(size: 13))
                        .foregroundStyle(rose)
                }
                .buttonStyle(.plain)
            } else {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(mint)
            }
        }
    }

    private var depthHint: String {
        let d = Int(depth)
        if d <= 10 { return "Fast (~30–60 ms) · ideal for bullet" }
        if d <= 14 { return "Balanced (~100–250 ms) · recommended" }
        if d <= 16 { return "Strong (~0.4–1.5 s) · rapid" }
        return "Maximum local depth · classical"
    }

    private func refresh() {
        profiles = store.loadProfiles()
        depth = Double(LocalStockfishBackend.shared.currentDepth)
    }

    private func calibrate(_ item: PhotosPickerItem) async {
        busy = true
        message = "Reading starting position…"
        defer {
            busy = false
            calibrationItem = nil
        }
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                message = "Could not load that image."
                return
            }
            let read = try await AnalysisPipeline.calibrateOffMain(imageData: data)
            refresh()
            onRefresh()
            message = "Saved · shape distance \(read.worstShapeDistance)"
        } catch {
            message = ContentView.recovery(for: error)
        }
    }

    static func dateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "d MMM · HH:mm"
        return formatter.string(from: date)
    }
}
