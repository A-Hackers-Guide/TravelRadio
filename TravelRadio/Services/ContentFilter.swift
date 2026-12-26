import Foundation

/// Family filter for song titles, station names and stream text, with optional muting of explicit songs.
/// Word lists are stored ROT13-encoded so the source doesn't spell them out.
enum FilterLevel: String, Codable, CaseIterable, Identifiable {
    case off, loose, looseBible, medium, mediumBible, strict, strictBible

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: "Off"
        case .loose: "Loose"
        case .looseBible: "Loose · Bible"
        case .medium: "Medium"
        case .mediumBible: "Medium · Bible"
        case .strict: "Strict"
        case .strictBible: "Strict · Bible"
        }
    }

    var detail: String {
        switch self {
        case .off: "No filtering."
        case .loose: "Masks only the harshest words and slurs."
        case .looseBible: "Loose, plus taking the Lord's name in vain."
        case .medium: "Masks common profanity too, and marks explicit songs."
        case .mediumBible: "Medium, plus the Lord's name in vain and crude curses like \"damn\" and \"what the h—\"."
        case .strict: "Masks mild words too, mutes songs Apple marks explicit, and hides explicit streams."
        case .strictBible: "Strict, plus everything in the Bible lists: blasphemy, crude curses and suggestive words, with explicit songs muted."
        }
    }

    var isBible: Bool { self == .looseBible || self == .mediumBible || self == .strictBible }
    var tier: Int {
        switch self {
        case .off: 0
        case .loose, .looseBible: 1
        case .medium, .mediumBible: 2
        case .strict, .strictBible: 3
        }
    }
    var mutesExplicit: Bool { tier >= 3 }
    var hidesExplicitStreams: Bool { tier >= 3 }
}

enum ContentFilter {
    nonisolated(unsafe) static var level: FilterLevel = .off { didSet { cache = [:] } }
    nonisolated(unsafe) private static var cache: [String: String] = [:]

    private static func rot13(_ s: String) -> String {
        String(s.unicodeScalars.map { c -> Character in
            switch c {
            case "a"..."m", "A"..."M": Character(UnicodeScalar(c.value + 13)!)
            case "n"..."z", "N"..."Z": Character(UnicodeScalar(c.value - 13)!)
            default: Character(c)
            }
        })
    }

    private static let severe = ["shpx", "shpxf", "shpxvat", "shpxre", "shpxrq", "zbgureshpxre", "zbgureshpxvat", "phag", "avttre", "avttn", "avttnf",
                                 "snttbg", "sns", "juber", "fyhg", "pbpx", "chffl", "qvpx", "gjng", "jnaxre", "ergneq"].map(rot13)
    private static let medium = ["fuvg", "fuvggl", "ohyyfuvg", "ovgpu", "ovgpurf", "ovgpuvat", "nff", "nffubyr", "qhzonff", "wnpxnff", "onfgneq",
                                 "cvff", "cvffrq", "obbof", "gvgf", "ubr", "ubrf"].map(rot13)
    private static let mild = ["qnza", "qnzarq", "penc", "pencc", "fhpxf", "serngva", "serrxvat", "serrxva", "sevpx", "seriva", "wrex",
                               "fperj lbh", "fuhg hc", "fghcvq", "vqvbg", "zbeba", "unqr"].map(rot13)
    private static let bibleVain = ["tbqqnza", "tbq qnza", "tbqqnzzvg", "bu zl tbq", "bzt", "bu zl ybeq", "sbe tbq'f fnxr", "sbe tbqf fnxr",
                                    "sbe puevfg'f fnxr", "sbe puevfgf fnxr", "wrfhf u puevfg", "ubyl uryy", "tbfu qnza"].map(rot13)
    private static let bibleCrude = ["qnza", "qnzarq", "jung gur uryy", "tb gb uryy", "uryy lrnu", "uryy ab", "uryyn", "ohyybarl", "cvffrq bss"].map(rot13)
    private static let bibleSuggestive = ["frk", "frkl", "frkhny", "fgevccre", "ubbxre", "gjrex", "ubeal", "frqhpr", "ahqr", "anxrq", "fcyvss", "jrrq", "fgbare", "vagbkvpngrq"].map(rot13)

    private static var activeTerms: [String] {
        var t: [String] = []
        if level.tier >= 1 { t += severe }
        if level.tier >= 2 { t += medium }
        if level.tier >= 3 { t += mild }
        if level.isBible {
            t += bibleVain
            if level.tier >= 2 { t += bibleCrude }
            if level.tier >= 3 { t += bibleSuggestive }
        }
        return t
    }

    nonisolated(unsafe) private static var regexCache: (FilterLevel, NSRegularExpression?)?

    private static var regex: NSRegularExpression? {
        if let (l, r) = regexCache, l == level { return r }
        let terms = activeTerms.sorted { $0.count > $1.count }.map { NSRegularExpression.escapedPattern(for: $0).replacingOccurrences(of: "\\ ", with: "[\\s\\-_]+") }
        let r = terms.isEmpty ? nil : try? NSRegularExpression(pattern: "(?<![A-Za-z])(" + terms.joined(separator: "|") + ")(?![A-Za-z])", options: [.caseInsensitive])
        regexCache = (level, r)
        return r
    }

    /// Masks filtered words: "word" → "w•••".
    static func clean(_ text: String) -> String {
        guard level != .off, !text.isEmpty, let rx = regex else { return text }
        if let c = cache[text] { return c }
        let ns = text as NSString
        var out = text
        for m in rx.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
            let word = ns.substring(with: m.range)
            let masked = String(word.prefix(1)) + String(repeating: "•", count: max(1, word.count - 1))
            out = (out as NSString).replacingCharacters(in: m.range, with: masked)
        }
        if cache.count > 2000 { cache = [:] }
        cache[text] = out
        return out
    }

    static func contains(_ text: String) -> Bool {
        guard level != .off, let rx = regex else { return false }
        return rx.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
    }

    static func streamAllowed(_ s: StreamInfo?) -> Bool {
        guard let s, level.hidesExplicitStreams else { return true }
        let t = (s.tags.joined(separator: " ") + " " + s.name).lowercased()
        if ["explicit", "uncensored", "adult", "erotic", "xxx", "nsfw"].contains(where: { t.contains($0) }) { return false }
        return !contains(s.name)
    }
}
