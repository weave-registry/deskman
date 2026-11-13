// Zone templates, called by number (ADR-2611131000). The user, 2026-11-13: "zone templates that are called by
// number. And when I ask for a zone template or I choose it in the menu, you snap back to that default template."
// Coordinates are top-left, y down.

/// One of the standard grids, by number. A template the person chooses is the grid until they choose
/// Automatic: it wins over the learned grid and over the switch to six zones for six windows.
public struct ZoneTemplate: Equatable, Sendable {
    /// From 1, as the person says it.
    public let number: Int
    /// "1 over 2 | 3 | 4 over 5".
    public let phrase: String
    /// Nil for the first grid, whose middle is wider than its sides (`ZoneGenerator.snapZones`).
    public let shape: GridShape?

    /// Each takes the next number. A new one goes on the end, so a number never changes meaning.
    public static let all = [
        ZoneTemplate(number: 1, phrase: "1 over 2 | 3 | 4 over 5", shape: nil),
        ZoneTemplate(number: 2, phrase: "1 over 2 | 3 | 4 | 5 over 6", shape: .six),
    ]

    public static func numbered(_ number: Int) -> ZoneTemplate? {
        all.first { $0.number == number }
    }

    /// "Templates: 1 (1 over 2 | 3 | 4 over 5), 2 (…)."
    public static var list: String {
        "Templates: " + all.map { "\($0.number) (\($0.phrase))" }.joined(separator: ", ") + "."
    }

    /// Whether every zone is wide enough to work in on `display`. The first grid always is.
    public func fits(_ display: Display) -> Bool {
        shape?.fits(display) ?? true
    }

    /// The template `display` uses when this one is chosen: this one where it fits, else template 1.
    public func used(on display: Display) -> ZoneTemplate {
        fits(display) ? self : ZoneTemplate.all[0]
    }

    public func shape(on display: Display) -> GridShape? {
        used(on: display).shape
    }

    // MARK: Asked for in words

    private static let words = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5,
                                "six": 6, "seven": 7, "eight": 8, "nine": 9]
    /// Between "template" and its number: "template number 2", "template no. 2", "template #2".
    private static let filler: Set<String> = ["number", "no", "num", "#"]

    /// The number in a request for a template ("zone template 2", "use template two", "template #1"), or nil
    /// when the request is not for one. A number with no template is returned: the answer names the ones there are.
    public static func requested(in text: String) -> Int? {
        var tokens: [String] = []
        var current = ""
        for ch in text.lowercased() {
            if ch.isLetter || ch.isNumber {
                current.append(ch)
            } else {
                if !current.isEmpty { tokens.append(current); current = "" }
                if ch == "#" { tokens.append("#") }
            }
        }
        if !current.isEmpty { tokens.append(current) }

        for (i, token) in tokens.enumerated() {
            // "template2", typed without the space.
            if token.hasPrefix("template"), let n = Int(token.dropFirst("template".count)) { return n }
            guard token == "template" else { continue }
            guard let next = tokens[(i + 1)...].first(where: { !filler.contains($0) }) else { return nil }
            if let n = Int(next) ?? words[next] { return n }
            return nil
        }
        return nil
    }
}
