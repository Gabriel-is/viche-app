import XCTest
@testable import VicheKit

final class MentionTests: XCTestCase {
    func testParse() {
        XCTAssertEqual(Mentions.parse("hi @gideon and @gabe/opus, also @gideon."), ["gideon", "gabe/opus"])
        XCTAssertEqual(Mentions.parse("mail me at a@b.com"), [], "an email address is not a mention")
        XCTAssertEqual(Mentions.parse("end @gabe."), ["gabe"])
    }

    func testActiveQuery() {
        XCTAssertEqual(Mentions.activeQuery(in: "hey @gi"), "gi")
        XCTAssertEqual(Mentions.activeQuery(in: "@"), "")
        XCTAssertEqual(Mentions.activeQuery(in: "hey @gideon/co"), "gideon/co")
        XCTAssertNil(Mentions.activeQuery(in: "hey @gideon "))
        XCTAssertNil(Mentions.activeQuery(in: "a@b"))
        XCTAssertNil(Mentions.activeQuery(in: "no mention"))
    }

    let people = [
        Participant(handle: "gabe", kind: .person), Participant(handle: "gideon", kind: .person),
        Participant(handle: "gabe/opus", kind: .agent, agentClaimed: "opus"), Participant(handle: "gideon/codex", kind: .agent, agentClaimed: "codex"),
    ]

    func testSuggestionsIncludeAnyonesAgents() {
        XCTAssertEqual(Mentions.suggestions(for: "gi", among: people).map(\.handle), ["gideon", "gideon/codex"])
        XCTAssertEqual(Mentions.suggestions(for: "codex", among: people).map(\.handle), ["gideon/codex"], "an agent is found by its own name")
        XCTAssertEqual(Mentions.suggestions(for: "opus", among: people).map(\.handle), ["gabe/opus"])
        XCTAssertEqual(Mentions.suggestions(for: "", among: people).first?.kind, .person, "people first")
        XCTAssertEqual(Mentions.suggestions(for: "zz", among: people), [])
    }

    func testComplete() {
        XCTAssertEqual(Mentions.complete("ask @co", with: "gideon/codex"), "ask @gideon/codex ")
    }
}

final class SafeTextTests: XCTestCase {
    func links(_ s: AttributedString) -> [URL] { s.runs.compactMap(\.link) }

    func testKeepsHttpsLinksDropsOtherSchemes() {
        XCTAssertEqual(links(SafeText.render("[ok](https://my2b.ai/docs)")), [URL(string: "https://my2b.ai/docs")!])
        XCTAssertEqual(links(SafeText.render("[x](javascript:alert(1))")), [])
        XCTAssertEqual(links(SafeText.render("[x](file:///etc/passwd)")), [])
        XCTAssertEqual(links(SafeText.render("[x](viche://room/abc)")), [], "a message can't deep-link you around the app")
        XCTAssertEqual(links(SafeText.render("[x](tel:123)")), [])
    }

    func testDisguisedLinksShowTheirRealHost() {
        XCTAssertEqual(String(SafeText.render("[my2b docs](https://evil.example/login)").characters), "my2b docs (evil.example)")
        XCTAssertEqual(String(SafeText.render("[my2b.ai/docs](https://my2b.ai/docs)").characters), "my2b.ai/docs", "honest links stay as they are")
        XCTAssertEqual(String(SafeText.render("<https://my2b.ai>").characters), "https://my2b.ai")
    }

    func testDuplicateCardItemIdsAreDropped() throws {
        let c = try VicheJSON.decoder().decode(Card.self, from: Data(#"{"blocks":[{"type":"buttons","id":"b","items":[{"id":"x","label":"A"},{"id":"x","label":"B"}]}]}"#.utf8))
        if case .buttons(_, let items) = c.blocks[0] { XCTAssertEqual(items.map(\.label), ["A"]) } else { XCTFail() }
    }

    func testNoImagesAndNoHTML() {
        let s = SafeText.render("![pic](https://evil.example/track.png) <b>bold</b> <script>x</script>")
        XCTAssertTrue(s.runs.allSatisfy { $0.imageURL == nil })
        XCTAssertTrue(String(s.characters).contains("<script>"), "HTML is shown as text, never run")
    }

    func testInlineMarkdownKept() {
        let s = SafeText.render("**bold** and `code`")
        XCTAssertEqual(String(s.characters), "bold and code")
    }

    func testPreview() {
        XCTAssertEqual(SafeText.preview("**Hi**\nthere"), "Hi there")
        XCTAssertEqual(SafeText.preview(String(repeating: "a", count: 300), limit: 10).count, 10)
    }

    func testHugeBodyClipped() {
        let s = SafeText.render(String(repeating: "x", count: 50_000))
        XCTAssertLessThanOrEqual(s.characters.count, SafeText.maxLength)
    }
}

final class CardTests: XCTestCase {
    func testDecodesKnownBlocksAndSurvivesUnknownOnes() throws {
        let json = """
        {"v":1,"title":"Night build","revision":4,"blocks":[
          {"type":"status","label":"Morph","value":"Green","tone":"ok"},
          {"type":"progress","label":"Viche","value":7.5},
          {"type":"hologram","x":1},
          {"type":"poll","id":"p","question":"Q","options":[{"id":"a","label":"A","votes":2}],"mine":"a"},
          {"type":"table","columns":["a","b","c","d","e","f","g","h"],"rows":[["1","2"]]},
          {"type":"checklist","id":"c","items":[{"id":"1","label":"x","done":true}]},
          {"type":"buttons","id":"b","items":[{"id":"ship","label":"Ship","style":"primary"}]},
          {"type":"text","text":"<img src=x onerror=alert(1)>"}
        ]}
        """
        let c = try VicheJSON.decoder().decode(Card.self, from: Data(json.utf8))
        XCTAssertEqual(c.revision, 4)
        XCTAssertEqual(c.blocks.count, 8)
        if case .progress(_, let v, _) = c.blocks[1] { XCTAssertEqual(v, 1, "clamped to 0...1") } else { XCTFail() }
        if case .unsupported(let t) = c.blocks[2] { XCTAssertEqual(t, "hologram") } else { XCTFail() }
        if case .table(let cols, _) = c.blocks[4] { XCTAssertEqual(cols.count, Card.maxTableColumns) } else { XCTFail() }
        if case .text(let t, _) = c.blocks[7] { XCTAssertTrue(t.contains("<img"), "kept as plain text") } else { XCTFail() }
    }

    func testBlockLimit() throws {
        let blocks = Array(repeating: #"{"type":"divider"}"#, count: 100).joined(separator: ",")
        let c = try VicheJSON.decoder().decode(Card.self, from: Data(#"{"blocks":[\#(blocks)]}"#.utf8))
        XCTAssertEqual(c.blocks.count, Card.maxBlocks)
    }

    func testNaNProgress() throws {
        // JSON can't carry NaN, but a huge negative still clamps.
        let c = try VicheJSON.decoder().decode(Card.self, from: Data(#"{"blocks":[{"type":"progress","label":"x","value":-9}]}"#.utf8))
        if case .progress(_, let v, _) = c.blocks[0] { XCTAssertEqual(v, 0) } else { XCTFail() }
    }

    func testPolicyWidening() {
        let narrow = AgentPolicy(personHandle: "gideon", mayPost: true, mayAnswerWhenMentioned: false, mayPostCards: false)
        XCTAssertTrue(narrow.isWidened(by: AgentPolicy(personHandle: "gideon", mayPost: true, mayAnswerWhenMentioned: true, mayPostCards: false)))
        XCTAssertFalse(narrow.isWidened(by: AgentPolicy(personHandle: "gideon", mayPost: false, mayAnswerWhenMentioned: false, mayPostCards: false)))
    }

    func testAuditSentences() {
        XCTAssertEqual(AuditEntry(id: "1", at: Date(), actor: "gabe", action: "revoke", target: "gideon").sentence, "gabe removed gideon")
        XCTAssertEqual(AuditEntry(id: "1", at: Date(), actor: "gideon", action: "join").sentence, "gideon joined")
    }
}
