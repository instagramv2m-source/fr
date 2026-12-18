import Foundation

public enum YouTubeParseResult: Equatable, Sendable {
    case video(id: String, startSeconds: Int)
    case playlist(id: String)
    case channelSearch(query: String)
    case invalid
}

/// Parses everything a user might paste into the launcher:
/// watch / youtu.be / shorts / live / embed / playlist URLs, bare IDs,
/// music.youtube.com, and free text (which becomes a YouTube search).
public enum YouTubeURLParser {
    public static func isValidVideoID(_ s: String) -> Bool {
        guard s.count == 11 else { return false }
        return s.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
    }

    public static func parse(_ rawInput: String) -> YouTubeParseResult {
        let raw = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return .invalid }

        if isValidVideoID(raw) {
            return .video(id: raw, startSeconds: 0)
        }

        var candidate = raw
        if !candidate.contains("://") {
            // Looks like a bare domain/path if it has a dot before any space.
            let firstToken = candidate.split(separator: " ").first.map(String.init) ?? candidate
            if firstToken.contains(".") {
                candidate = "https://" + candidate
            } else {
                return .channelSearch(query: raw)
            }
        }

        guard let components = URLComponents(string: candidate),
              let host = components.host?.lowercased(),
              isYouTubeHost(host)
        else {
            // A URL on a foreign host, or unparseable: treat as search text
            // only when it has no scheme; otherwise invalid.
            return raw.contains("://") ? .invalid : .channelSearch(query: raw)
        }

        let start = startSeconds(from: components)
        let pathParts = components.path.split(separator: "/").map(String.init)

        // youtu.be/<id>
        if host == "youtu.be", let first = pathParts.first, isValidVideoID(first) {
            return .video(id: first, startSeconds: start)
        }

        // /shorts/<id>, /live/<id>, /embed/<id>, /v/<id>
        if pathParts.count >= 2,
           ["shorts", "live", "embed", "v"].contains(pathParts[0]),
           isValidVideoID(pathParts[1]) {
            return .video(id: pathParts[1], startSeconds: start)
        }

        let query = queryItems(components)

        // /watch?v=<id> (video wins even if &list= is also present)
        if pathParts.first == "watch", let v = query["v"], isValidVideoID(v) {
            return .video(id: v, startSeconds: start)
        }

        // /playlist?list=<id>
        if pathParts.first == "playlist", let list = query["list"], !list.isEmpty {
            return .playlist(id: list)
        }

        // /watch?list=<id> with no v
        if let list = query["list"], !list.isEmpty {
            return .playlist(id: list)
        }

        return .invalid
    }

    static func isYouTubeHost(_ host: String) -> Bool {
        host == "youtube.com" || host == "www.youtube.com" || host == "m.youtube.com"
            || host == "music.youtube.com" || host == "youtu.be"
            || host == "youtube-nocookie.com" || host == "www.youtube-nocookie.com"
    }

    static func queryItems(_ components: URLComponents) -> [String: String] {
        var dict: [String: String] = [:]
        for item in components.queryItems ?? [] {
            if dict[item.name] == nil { dict[item.name] = item.value ?? "" }
        }
        return dict
    }

    /// `t=1h2m3s`, `t=90`, `start=90`.
    public static func startSeconds(from components: URLComponents) -> Int {
        let q = queryItems(components)
        let raw = q["t"] ?? q["start"] ?? ""
        return parseTimestamp(raw)
    }

    public static func parseTimestamp(_ raw: String) -> Int {
        let s = raw.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { return 0 }
        if let plain = Int(s) { return max(0, plain) }
        var total = 0
        var current = ""
        var sawUnit = false
        for ch in s {
            if ch.isNumber {
                current.append(ch)
            } else if ch == "h" || ch == "m" || ch == "s" {
                let value = Int(current) ?? 0
                total += value * (ch == "h" ? 3600 : ch == "m" ? 60 : 1)
                current = ""
                sawUnit = true
            } else {
                return 0
            }
        }
        if !current.isEmpty && !sawUnit { return Int(current) ?? 0 }
        if !current.isEmpty { total += Int(current) ?? 0 }
        return max(0, total)
    }

    /// Canonical mobile search URL for free text, opened in the Browser window.
    public static func searchURL(query: String) -> URL? {
        var c = URLComponents(string: "https://www.youtube.com/results")
        c?.queryItems = [URLQueryItem(name: "search_query", value: query)]
        return c?.url
    }

    /// IFrame embed URL with the parameters the embedded player needs.
    public static func embedURL(videoID: String, startSeconds: Int = 0, autoplay: Bool = false) -> URL {
        var c = URLComponents(string: "https://www.youtube.com/embed/\(videoID)")!
        var items = [
            URLQueryItem(name: "rel", value: "0"),
            URLQueryItem(name: "playsinline", value: "1"),
            URLQueryItem(name: "enablejsapi", value: "1"),
            URLQueryItem(name: "modestbranding", value: "1"),
            URLQueryItem(name: "iv_load_policy", value: "3")
        ]
        if startSeconds > 0 { items.append(URLQueryItem(name: "start", value: String(startSeconds))) }
        if autoplay { items.append(URLQueryItem(name: "autoplay", value: "1")) }
        c.queryItems = items
        return c.url!
    }
}

/// Arabic text for IFrame Player API error codes (spec section 1).
public enum YouTubePlayerErrorText {
    public static func arabic(forCode code: Int) -> String {
        switch code {
        case 2: return "معرّف الفيديو غير صالح"
        case 5: return "الفيديو لا يدعم المشغّل المضمّن"
        case 100: return "الفيديو غير موجود"
        case 101, 150: return "مالك الفيديو لا يسمح بالتشغيل داخل تطبيقات أخرى"
        case 153: return "خطأ في مرجع الموقع — أعد المحاولة"
        default: return "حدث خطأ أثناء التشغيل (رمز \(code))"
        }
    }
}
