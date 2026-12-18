import XCTest
@testable import SpatialCore

final class YouTubeURLParserTests: XCTestCase {
    func testWatchURL() {
        XCTAssertEqual(
            YouTubeURLParser.parse("https://www.youtube.com/watch?v=dQw4w9WgXcQ"),
            .video(id: "dQw4w9WgXcQ", startSeconds: 0)
        )
    }

    func testShortLinksAndPaths() {
        for url in [
            "https://youtu.be/dQw4w9WgXcQ?t=42",
            "https://www.youtube.com/shorts/dQw4w9WgXcQ",
            "https://www.youtube.com/live/dQw4w9WgXcQ",
            "https://www.youtube.com/embed/dQw4w9WgXcQ",
            "https://music.youtube.com/watch?v=dQw4w9WgXcQ"
        ] {
            guard case .video(let id, _) = YouTubeURLParser.parse(url) else {
                return XCTFail("expected video for \(url)")
            }
            XCTAssertEqual(id, "dQw4w9WgXcQ", url)
        }
        guard case .video(_, let start) = YouTubeURLParser.parse("https://youtu.be/dQw4w9WgXcQ?t=42") else {
            return XCTFail("expected video")
        }
        XCTAssertEqual(start, 42)
    }

    func testBareID() {
        XCTAssertEqual(YouTubeURLParser.parse("dQw4w9WgXcQ"), .video(id: "dQw4w9WgXcQ", startSeconds: 0))
    }

    func testPlaylist() {
        XCTAssertEqual(
            YouTubeURLParser.parse("https://www.youtube.com/playlist?list=PLabc123"),
            .playlist(id: "PLabc123")
        )
    }

    func testBareDomainWithoutScheme() {
        guard case .video(let id, _) = YouTubeURLParser.parse("youtube.com/watch?v=dQw4w9WgXcQ") else {
            return XCTFail("expected video")
        }
        XCTAssertEqual(id, "dQw4w9WgXcQ")
    }

    func testFreeTextBecomesSearch() {
        XCTAssertEqual(YouTubeURLParser.parse("شرح SwiftUI"), .channelSearch(query: "شرح SwiftUI"))
        XCTAssertEqual(YouTubeURLParser.parse("lofi beats"), .channelSearch(query: "lofi beats"))
    }

    func testForeignURLInvalid() {
        XCTAssertEqual(YouTubeURLParser.parse("https://example.com/watch?v=dQw4w9WgXcQ"), .invalid)
        XCTAssertEqual(YouTubeURLParser.parse(""), .invalid)
        XCTAssertEqual(YouTubeURLParser.parse("   "), .invalid)
    }

    func testTimestamps() {
        XCTAssertEqual(YouTubeURLParser.parseTimestamp("90"), 90)
        XCTAssertEqual(YouTubeURLParser.parseTimestamp("1h2m3s"), 3723)
        XCTAssertEqual(YouTubeURLParser.parseTimestamp("2m"), 120)
        XCTAssertEqual(YouTubeURLParser.parseTimestamp(""), 0)
        XCTAssertEqual(YouTubeURLParser.parseTimestamp("abc"), 0)
    }
}
