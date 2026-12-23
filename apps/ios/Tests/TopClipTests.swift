import Foundation
import Testing

@Suite struct TopClipTests {
    @Test func picksTheFirstClipThatAnyoneMaySee() throws {
        var body = try #require(JSONSerialization.jsonObject(with: Data(fixture("clips-populated").utf8)) as? [String: Any])
        let clip = try #require((body["data"] as? [[String: Any]])?.first)
        let mature = clip.merging(["is_nsfw": true, "title": "Mature"]) { $1 }

        body["clips"] = [mature, clip]
        #expect(try TopClip.first(in: JSONSerialization.data(withJSONObject: body))?.title == "Native contract fixture")
        body["clips"] = [mature]
        #expect(try TopClip.first(in: JSONSerialization.data(withJSONObject: body)) == nil)
        #expect(try TopClip.first(in: Data(#"{"clips": null}"#.utf8)) == nil)
    }
}
