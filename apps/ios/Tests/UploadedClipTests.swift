import Foundation
import Testing
@testable import CLPR

struct UploadedClipTests {
    @Test func choosesThePlayerByWhereTheClipIsFrom() {
        var clip = Clip.sample()
        #expect(clip.player == .twitch("Clip"))
        #expect(clip.origin == "Twitch")
        (clip.sourceType, clip.sourcePlatform) = ("external", "youtube")
        #expect(clip.player == .elsewhere)
        #expect(clip.origin == "YouTube")
        clip.sourceType = "upload"
        #expect(clip.player == .elsewhere)
        #expect(clip.origin == nil)
        let file = URL(string: "/api/v1/clips/1/media")!
        clip.videoUrl = file
        #expect(clip.player == .video(file))
    }

    @Test func readsAnUploadWithEmptyAddresses() throws {
        let clip = try JSONDecoder.clpr.decode(Clip.self, from: Data(#"""
        {"id": "00000000-0000-4000-8000-000000000001", "twitch_clip_id": "upload:1", "twitch_clip_url": "",
        "title": "Mine", "creator_name": "", "broadcaster_name": "", "thumbnail_url": "", "view_count": 0,
        "vote_score": 0, "created_at": "2026-12-01T00:00:00Z", "is_nsfw": false, "source_type": "upload",
        "video_url": "/api/v1/clips/1/media", "duration_seconds": 42}
        """#.utf8))
        #expect(clip.twitchClipUrl == nil && clip.thumbnailUrl == nil)
        #expect(clip.length == 42)
        #expect(clip.player == .video(URL(string: "/api/v1/clips/1/media")!))
    }

    @Test func readsCaptions() {
        let captions = Caption.list(webVTT: """
        WEBVTT

        1
        00:00:01.000 --> 00:00:02.500
        No &lt;way&gt;
        he did that

        2
        01:02.000 --> 01:03.000
        Wow

        3
        nonsense --> 00:00:05.000
        Lost
        """)
        #expect(captions == [
            Caption(span: 1..<2.5, text: "No <way>\nhe did that"), Caption(span: 62..<63, text: "Wow"),
        ])
    }
}
