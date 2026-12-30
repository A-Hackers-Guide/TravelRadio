#if !APPSTORE
// Sideload build only: compiled out of the App Store build (see STORE.md).
import Foundation
import Speech

/// On-device speech recognition for short non-music clips, so features, DJ talk, IDs and ads can be named
/// even when the station sends no metadata for them (e.g. K-LOVE's Verse of the Day).
enum SpeechLabeler {
    static var authorized: Bool { SFSpeechRecognizer.authorizationStatus() == .authorized }

    static func requestAccess() async -> Bool {
        if authorized { return true }
        guard SFSpeechRecognizer.authorizationStatus() == .notDetermined else { return false }
        return await withCheckedContinuation { c in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
    }

    static func transcribe(_ url: URL) async -> String? {
        // On-device only: radio audio is never sent anywhere.
        guard authorized, let rec = SFSpeechRecognizer(locale: Locale(identifier: "en-US")), rec.isAvailable, rec.supportsOnDeviceRecognition else { return nil }
        let req = SFSpeechURLRecognitionRequest(url: url)
        req.requiresOnDeviceRecognition = true
        req.shouldReportPartialResults = false
        req.addsPunctuation = true
        return await withCheckedContinuation { (c: CheckedContinuation<String?, Never>) in
            var done = false
            let lock = NSLock()
            func finish(_ s: String?) { lock.lock(); defer { lock.unlock() }; if !done { done = true; c.resume(returning: s) } }
            let task = rec.recognitionTask(with: req) { result, error in
                if let result, result.isFinal { finish(result.bestTranscription.formattedString) }
                else if error != nil { finish(nil) }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 45) { task.cancel(); finish(nil) }
        }
    }

    /// Re-labels a segment from what was said in it.
    static func refine(_ cat: SegmentCategory, _ name: String, transcript t: String, station: Station, duration: Double, date: Date) -> (SegmentCategory, String) {
        let l = t.lowercased()
        let day = date.formatted(.dateTime.month(.abbreviated).day())
        let named: [(String, SegmentCategory, String)] = [
            ("verse of the day", .feature, "Verse of the Day · \(day)"),
            ("encouraging word", .feature, "Encouraging Word"),
            ("word of encouragement", .feature, "Encouraging Word"),
            ("let's pray", .feature, "Prayer"), ("pray with you", .feature, "Prayer"), ("prayer team", .feature, "Prayer line"),
            ("on this day", .feature, "On This Day · \(day)"), ("fun fact", .feature, "Fun fact"),
            ("weather", .news, "Weather"), ("forecast", .news, "Weather"), ("traffic", .news, "Traffic"),
            ("news", .news, "News"), ("headlines", .news, "News"), ("sports", .news, "Sports"),
        ]
        if let n = named.first(where: { l.contains($0.0) }) { return (n.1, n.2) }
        let adWords = ["call now", "call today", "visit", "dot com", ".com", "percent off", "% off", "sale", "financing", "insurance", "attorney",
                       "lawyer", "dealership", "limited time", "promo code", "offer", "apply", "terms and conditions", "restrictions apply", "sponsored"]
        if adWords.filter({ l.contains($0) }).count >= 2 { return (.ad, "Ad") }
        let brand = (station.friendlyName ?? "").lowercased()
        let spokenCall = station.baseCall.lowercased().map(String.init).joined(separator: " ")
        let brandHit = (!brand.isEmpty && l.contains(brand.components(separatedBy: " ").first ?? brand))
            || l.contains(spokenCall) || l.contains(station.baseCall.lowercased())
            || l.contains(station.frequencyNumber)
        if brandHit && duration < 25 { return (.stationID, cat == .stationID ? name : "\(station.friendlyName ?? station.callSign) station ID") }
        let words = t.split(separator: " ")
        if words.count >= 8, cat == .other || cat == .talk {
            return (.talk, "DJ: “" + words.prefix(7).joined(separator: " ") + "…”")
        }
        return (cat, name)
    }
}

#endif
