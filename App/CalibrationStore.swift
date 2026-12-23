import Foundation

/// A saved calibration for one board theme / app (e.g. TakeTakeTake, Lichess, Chess.com).
struct BoardProfile: Codable, Identifiable, Sendable {
    let id: UUID
    var name: String
    let book: TemplateBook
    let rect: BoardRect
    let createdAt: Date

    var lightRGB: [Int]? { book.lightRGB }
    var darkRGB: [Int]? { book.darkRGB }
    var squareSize: Double { book.squareSize ?? rect.squareSize }

    init(
        id: UUID = UUID(),
        name: String,
        book: TemplateBook,
        rect: BoardRect,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.book = book
        self.rect = rect
        self.createdAt = createdAt
    }

    /// Best-effort friendly label from the board's square palette.
    static func guessName(light: [Int]?, dark: [Int]?) -> String {
        guard let d = dark, d.count == 3 else { return "Custom Board" }
        let r = d[0], g = d[1], b = d[2]
        // Lavender / purple leaning (TakeTakeTake)
        if b > r + 10 && b > g + 15 { return "TakeTakeTake" }
        // Classic green dark squares (chess.com / lichess green)
        if g > r + 15 && g > b + 15 { return "Green Board" }
        // Warm brown / walnut (lichess default / chess.com wood)
        if r > g + 15 && g > b + 10 { return "Brown / Wood" }
        // Icy / slate blue
        if b > r + 10 && g >= r { return "Blue / Slate" }
        return "Custom Board"
    }
}

/// Persists learned template books and board rects across multiple apps/themes.
struct CalibrationStore {
    private enum Keys {
        static let profiles = "snse.boardProfiles.v2"
        static let book = "snse.templateBook.v1"
        static let rect = "snse.boardRect.v1"
        static let calibratedAt = "snse.calibratedAt.v1"
        static let trackedFEN = "snse.trackedFEN.v1"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var calibrationDate: Date? {
        if let latest = loadProfiles().map(\.createdAt).max() {
            return latest
        }
        return defaults.object(forKey: Keys.calibratedAt) as? Date
    }

    var isCalibrated: Bool {
        if !loadProfiles().isEmpty { return true }
        return defaults.data(forKey: Keys.book) != nil && defaults.data(forKey: Keys.rect) != nil
    }

    func loadProfiles() -> [BoardProfile] {
        if let data = defaults.data(forKey: Keys.profiles),
           let decoded = try? JSONDecoder().decode([BoardProfile].self, from: data) {
            return decoded
        }
        // Seamless migration from v1 single-book storage.
        if let book = loadLegacyBook(), let rect = loadLegacyRect() {
            let date = (defaults.object(forKey: Keys.calibratedAt) as? Date) ?? Date()
            let name = BoardProfile.guessName(light: book.lightRGB, dark: book.darkRGB)
            let migrated = [BoardProfile(name: name, book: book, rect: rect, createdAt: date)]
            try? saveProfiles(migrated)
            return migrated
        }
        return []
    }

    func save(book: TemplateBook, rect: BoardRect, name: String? = nil) throws {
        let encoder = JSONEncoder()
        defaults.set(try encoder.encode(book), forKey: Keys.book)
        defaults.set(try encoder.encode(rect), forKey: Keys.rect)
        defaults.set(Date(), forKey: Keys.calibratedAt)

        var profiles = loadProfiles()
        // Replace an existing profile if its palette is essentially identical (same theme).
        let isSamePalette: (BoardProfile) -> Bool = { existing in
            guard let el = existing.lightRGB, let ed = existing.darkRGB,
                  let nl = book.lightRGB, let nd = book.darkRGB,
                  el.count == 3, ed.count == 3, nl.count == 3, nd.count == 3
            else { return false }
            let dl = max(abs(el[0] - nl[0]), abs(el[1] - nl[1]), abs(el[2] - nl[2]))
            let dd = max(abs(ed[0] - nd[0]), abs(ed[1] - nd[1]), abs(ed[2] - nd[2]))
            return max(dl, dd) <= 30
        }

        let resolvedName = name ?? BoardProfile.guessName(light: book.lightRGB, dark: book.darkRGB)
        let newProfile = BoardProfile(name: resolvedName, book: book, rect: rect, createdAt: Date())
        if let idx = profiles.firstIndex(where: isSamePalette) {
            profiles[idx] = newProfile
        } else {
            profiles.insert(newProfile, at: 0)
        }
        // Keep the newest 8 board profiles.
        if profiles.count > 8 { profiles = Array(profiles.prefix(8)) }
        try saveProfiles(profiles)
    }

    func deleteProfile(id: UUID) {
        var profiles = loadProfiles()
        profiles.removeAll { $0.id == id }
        try? saveProfiles(profiles)
        if let first = profiles.first {
            let encoder = JSONEncoder()
            defaults.set(try? encoder.encode(first.book), forKey: Keys.book)
            defaults.set(try? encoder.encode(first.rect), forKey: Keys.rect)
            defaults.set(first.createdAt, forKey: Keys.calibratedAt)
        } else {
            defaults.removeObject(forKey: Keys.book)
            defaults.removeObject(forKey: Keys.rect)
            defaults.removeObject(forKey: Keys.calibratedAt)
        }
    }

    private func saveProfiles(_ profiles: [BoardProfile]) throws {
        let data = try JSONEncoder().encode(profiles)
        defaults.set(data, forKey: Keys.profiles)
    }

    private func loadLegacyBook() -> TemplateBook? {
        guard let data = defaults.data(forKey: Keys.book) else { return nil }
        return try? JSONDecoder().decode(TemplateBook.self, from: data)
    }

    private func loadLegacyRect() -> BoardRect? {
        guard let data = defaults.data(forKey: Keys.rect) else { return nil }
        return try? JSONDecoder().decode(BoardRect.self, from: data)
    }

    func loadBook() -> TemplateBook? {
        loadProfiles().first?.book ?? loadLegacyBook()
    }

    func loadRect() -> BoardRect? {
        loadProfiles().first?.rect ?? loadLegacyRect()
    }

    /// Position after the last analysed frame. This is what makes side-to-move,
    /// castling rights and en passant survive between App Intent runs.
    var trackedFEN: String? {
        get { defaults.string(forKey: Keys.trackedFEN) }
        nonmutating set {
            if let newValue {
                defaults.set(newValue, forKey: Keys.trackedFEN)
            } else {
                defaults.removeObject(forKey: Keys.trackedFEN)
            }
        }
    }

    func resetTracking() {
        defaults.removeObject(forKey: Keys.trackedFEN)
    }

    func reset() {
        resetTracking()
        defaults.removeObject(forKey: Keys.profiles)
        defaults.removeObject(forKey: Keys.book)
        defaults.removeObject(forKey: Keys.rect)
        defaults.removeObject(forKey: Keys.calibratedAt)
    }
}
