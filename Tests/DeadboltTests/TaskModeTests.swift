import XCTest
@testable import DeadboltCore
@testable import DeadboltJudge

final class TaskModeTests: XCTestCase {
    func testTargets() {
        XCTAssertEqual(taskTarget(forURL: "https://www.youtube.com/watch?v=abc123&t=4"), .video(id: "abc123"))
        XCTAssertEqual(taskTarget(forURL: "https://youtu.be/xyz"), .video(id: "xyz"))
        XCTAssertEqual(taskTarget(forURL: "https://m.youtube.com/shorts/q1"), .alwaysOffTask(reason: "YouTube Shorts"))
        XCTAssertEqual(taskTarget(forURL: "https://www.youtube.com/results?search_query=physics"), .skip)
        XCTAssertEqual(taskTarget(forURL: "https://claude.ai/chat/1234"), .aiChat(domain: "claude.ai"))
        XCTAssertEqual(taskTarget(forURL: "https://chatgpt.com/c/55"), .aiChat(domain: "chatgpt.com"))
        XCTAssertEqual(taskTarget(forURL: "https://huggingface.co/chat/x"), .aiChat(domain: "huggingface.co/chat"))
        XCTAssertEqual(taskTarget(forURL: "https://huggingface.co/models"), .domain("huggingface.co"))
        XCTAssertEqual(taskTarget(forURL: "https://www.google.com/search?q=x"), .skip)
        XCTAssertEqual(taskTarget(forURL: "https://www.reddit.com/"), .alwaysOffTask(reason: "the reddit.com feed"))
        XCTAssertEqual(taskTarget(forURL: "https://old.reddit.com/r/Physics/comments/9/x"), .page(key: "reddit.com/r/physics/comments/9/x"))
        XCTAssertEqual(taskTarget(forURL: "https://en.wikipedia.org/wiki/Force"), .domain("en.wikipedia.org"))
        XCTAssertEqual(taskTarget(forURL: "chrome://newtab"), .skip)
        XCTAssertEqual(taskTarget(forURL: "file:///Library/Application%20Support/Deadbolt/blocked.html?why=x",
                                  blockPagePrefix: "file:///library/application%20support/deadbolt/blocked.html"), .skip)
    }

    func testTitles() {
        XCTAssertEqual(cleanTitle("(3) Projectile Motion Explained - YouTube"), "Projectile Motion Explained")
        XCTAssertEqual(cleanTitle("Newton's laws help - Claude"), "Newton's laws help")
        XCTAssertTrue(isPlaceholderTitle("YouTube"))
        XCTAssertTrue(isPlaceholderTitle("Claude"))
        XCTAssertTrue(isPlaceholderTitle("New chat - Claude"))
        XCTAssertFalse(isPlaceholderTitle("Minecraft speedrun - YouTube"))
    }

    func testLikelyDistractions() {
        func app(_ name: String, _ category: String?) -> InstalledApp { InstalledApp(key: name, name: name, category: category) }
        XCTAssertTrue(isLikelyDistraction(app("Discord", "social-networking")))
        XCTAssertTrue(isLikelyDistraction(app("BombSquad", "action-games")))
        XCTAssertTrue(isLikelyDistraction(app("osu!", nil)))
        XCTAssertFalse(isLikelyDistraction(app("LTspice", nil)))
        XCTAssertFalse(isLikelyDistraction(app("zoom.us", "video")))
        XCTAssertFalse(isLikelyDistraction(app("Audacity", "music")))
        XCTAssertEqual(app("Discord", "social-networking").described, "Discord (social networking app)")
        XCTAssertTrue(taskNeeds("chess.com", task: "practise chess openings"))
        XCTAssertTrue(taskNeeds("lichess.org", task: "practise chess openings"))
        XCTAssertFalse(taskNeeds("netflix.com", task: "Study for an Electronics end term"))
        XCTAssertTrue(taskNeeds("netflix.com", task: "watch Netflix documentaries for film class"))
        XCTAssertFalse(taskNeeds("x.com", task: "fix the x axis on my graph"))
    }

    func testTaskMergeNeverReplaced() {
        let a = Blocklist(sites: ["a.com"], task: "study physics")
        let b = Blocklist(sites: ["b.com"], task: "watch anything")
        XCTAssertEqual(a.merged(with: b).task, "study physics")
        XCTAssertEqual(Blocklist(sites: ["a.com"]).merged(with: b).task, "watch anything")
        XCTAssertFalse(Blocklist(task: "x").isEmpty)
        XCTAssertNil(Blocklist(task: "   ").normalized().task)
        XCTAssertTrue(Blocklist(task: "x").needsBrowserAgent)
    }

    func testOldStateFileStillDecodes() throws {
        let json = #"{"apps":["x"],"sites":[],"keywords":[]}"#
        let list = try JSONDecoder().decode(Blocklist.self, from: Data(json.utf8))
        XCTAssertNil(list.task)
    }

    func testBlockPageURL() {
        XCTAssertTrue(blockPageURL(reason: "Off-task: a b").hasSuffix("blocked.html?why=Off%2Dtask%3A%20a%20b"))
    }

    func testTaskProjectNames() {
        XCTAssertEqual(taskProjectNames("build and test the Deadbolt Mac app"), ["Deadbolt"])
        XCTAssertEqual(taskProjectNames("Study for my physics exams"), [])
        XCTAssertEqual(taskProjectNames("write my history essay on the French Revolution"), ["French", "Revolution"])
        XCTAssertEqual(taskNameMentioned(task: "build and test the Deadbolt Mac app",
                                         in: "how should I license deadbolt?"), "Deadbolt")
        XCTAssertNil(taskNameMentioned(task: "build and test the Deadbolt Mac app", in: "best Mac games"))
        XCTAssertNil(taskNameMentioned(task: "build and test the Deadbolt Mac app", in: "deadbolts for my front door"))
    }

    func testAddressTitlesArePlaceholders() {
        XCTAssertTrue(isPlaceholderTitle("youtube.com/watch?v=9325TKD4dfY"))
        XCTAssertTrue(isPlaceholderTitle("www.youtube.com"))
        XCTAssertFalse(isPlaceholderTitle("Design a Simple Common Emitter Amplifier - YouTube"))
        XCTAssertFalse(isPlaceholderTitle("Node.js"))
    }
}
