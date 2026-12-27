import XCTest
@testable import VicheKit

final class MentionTests: XCTestCase {
    func testParse() {
        XCTAssertEqual(Mentions.parse("hi @leo and @ana/opus, also @leo."), ["leo", "ana/opus"])
        XCTAssertEqual(Mentions.parse("mail me at a@b.com"), [], "an email address is not a mention")
        XCTAssertEqual(Mentions.parse("end @ana."), ["ana"])
    }

    func testActiveQuery() {
        XCTAssertEqual(Mentions.activeQuery(in: "hey @gi"), "gi")
        XCTAssertEqual(Mentions.activeQuery(in: "@"), "")
        XCTAssertEqual(Mentions.activeQuery(in: "hey @leo/co"), "leo/co")
        XCTAssertNil(Mentions.activeQuery(in: "hey @leo "))
        XCTAssertNil(Mentions.activeQuery(in: "a@b"))
        XCTAssertNil(Mentions.activeQuery(in: "no mention"))
    }

    let people = [
        Participant(handle: "ana", kind: .person), Participant(handle: "leo", kind: .person),
        Participant(handle: "ana/opus", kind: .agent, agentClaimed: "opus"), Participant(handle: "leo/codex", kind: .agent, agentClaimed: "codex"),
    ]

    func testSuggestionsIncludeAnyonesAgents() {
        XCTAssertEqual(Mentions.suggestions(for: "le", among: people).map(\.handle), ["leo", "leo/codex"])
        XCTAssertEqual(Mentions.suggestions(for: "codex", among: people).map(\.handle), ["leo/codex"], "an agent is found by its own name")
        XCTAssertEqual(Mentions.suggestions(for: "opus", among: people).map(\.handle), ["ana/opus"])
        XCTAssertEqual(Mentions.suggestions(for: "", among: people).first?.kind, .person, "people first")
        XCTAssertEqual(Mentions.suggestions(for: "zz", among: people), [])
    }

    func testComplete() {
        XCTAssertEqual(Mentions.complete("ask @co", with: "leo/codex"), "ask @leo/codex ")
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
        let c = try VicheJSON.decoder().decode(Card.self, from: Data(#"{"blocks":[{"type":"actions","items":[{"id":"x","label":"A"},{"id":"x","label":"B"}]}]}"#.utf8))
        if case .actions(let items) = c.blocks[0] { XCTAssertEqual(items.map(\.label), ["A"]) } else { XCTFail() }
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

final class InstallIdentityTests: XCTestCase {
    func testInstallSecretShape() {
        let a = InstallIdentity.make(), b = InstallIdentity.make()
        XCTAssertNotEqual(a, b)
        XCTAssertTrue(InstallIdentity.valid(a), a)
        XCTAssertFalse(InstallIdentity.valid("short"))
        XCTAssertFalse(InstallIdentity.valid(String(repeating: "a", count: 40) + "/"))
    }

    func testInstallSecretIsStable() {
        guard let a = InstallIdentity.current() else { return XCTFail("no install secret") }
        XCTAssertTrue(InstallIdentity.valid(a))
        XCTAssertEqual(InstallIdentity.current(), a, "the same install always sends the same secret")
    }
}

final class CardTests: XCTestCase {
    func card(_ json: String) throws -> Card { try VicheJSON.decoder().decode(Card.self, from: Data(json.utf8)) }

    func testTheContractsExampleCard() throws {
        let c = try card("""
        { "v": 1, "title": "Deploy board", "blocks": [
          { "type": "status", "items": [{ "label": "cloud-mcp CI", "state": "busy", "note": "runner queued" }, { "label": "my2b.ai", "state": "ok" }] },
          { "type": "progress", "label": "Migrations pasted", "value": 1, "max": 3 },
          { "type": "actions", "items": [{ "id": "retry", "label": "Retry CI", "style": "primary" }, { "id": "stop", "label": "Stop", "style": "danger" }] } ] }
        """)
        XCTAssertEqual(c.title, "Deploy board")
        guard case .status(let items) = c.blocks[0] else { return XCTFail() }
        XCTAssertEqual(items[0].state, .busy)
        XCTAssertEqual(items[0].note, "runner queued")
        guard case .progress(_, let v, let m) = c.blocks[1] else { return XCTFail() }
        XCTAssertEqual(v, 1); XCTAssertEqual(m, 3)
        guard case .actions(let buttons) = c.blocks[2] else { return XCTFail() }
        XCTAssertEqual(buttons.map(\.id), ["retry", "stop"])
    }

    func testEveryBlockType() throws {
        let c = try card("""
        {"v":1,"blocks":[
          {"type":"text","text":"<img src=x onerror=alert(1)> **hi**","style":"muted"},
          {"type":"fields","items":[{"label":"When","value":"7 PM"}]},
          {"type":"checklist","id":"todo","interactive":true,"items":[{"id":"a","label":"x","done":true}]},
          {"type":"table","columns":["a","b"],"rows":[["1","2","extra"]]},
          {"type":"poll","id":"p","question":"Q","options":[{"id":"a","label":"A"},{"id":"b","label":"B"}],"tallies":{"a":2,"b":-5},"multi":true},
          {"type":"divider"},
          {"type":"hologram"},
          null,
          {"type":"progress","label":"x","value":500}
        ]}
        """)
        XCTAssertEqual(c.blocks.count, 9, "unknown and null blocks become one quiet line each; the rest still show")
        if case .text(let t, let style) = c.blocks[0] { XCTAssertTrue(t.contains("<img"), "plain text"); XCTAssertEqual(style, "muted") } else { XCTFail() }
        if case .checklist(_, _, let i) = c.blocks[2] { XCTAssertTrue(i) } else { XCTFail() }
        if case .table(_, let rows) = c.blocks[3] { XCTAssertEqual(rows[0], ["1", "2"], "rows are as long as the columns") } else { XCTFail() }
        if case .poll(_, _, _, let multi, let t, _) = c.blocks[4] { XCTAssertTrue(multi); XCTAssertEqual(t["b"], 0, "no negative tallies") } else { XCTFail() }
        if case .unsupported = c.blocks[6] {} else { XCTFail() }
        if case .unsupported = c.blocks[7] {} else { XCTFail("null is stepped over") }
        if case .progress(_, let v, let m) = c.blocks[8] { XCTAssertEqual(v, 100); XCTAssertEqual(m, 100, "value clamps to max") } else { XCTFail() }
    }

    func testBlockLimitAndRedactedCard() throws {
        let blocks = Array(repeating: #"{"type":"divider"}"#, count: 100).joined(separator: ",")
        XCTAssertEqual(try card(#"{"blocks":[\#(blocks)]}"#).blocks.count, Card.maxBlocks)
        XCTAssertTrue(try card(#"{"v":1,"blocks":[]}"#).isEmpty)
    }

    func testTapsMatchTheContract() {
        XCTAssertEqual(CardAction.button("retry"), CardAction(actionId: "retry", value: nil))
        XCTAssertEqual(CardAction.vote(poll: "movie", option: "walle"), CardAction(actionId: "movie", value: "walle"))
        XCTAssertEqual(CardAction.tick(checklist: "todo", item: "push", done: true), CardAction(actionId: "todo:push", value: "done"))
        let json = String(data: try! VicheJSON.encoder().encode(CardAction.vote(poll: "p", option: "a")), encoding: .utf8)!
        XCTAssertTrue(json.contains("\"action_id\":\"p\""))
    }

    func testPermsWidening() {
        let base = AgentPerms()
        XCTAssertFalse(base["answer_on_mention"], "off by default")
        var wider = base; wider["answer_on_mention"] = true
        XCTAssertTrue(base.isWidened(by: wider))
        var narrower = base; narrower["post"] = false
        XCTAssertFalse(base.isWidened(by: narrower))
    }

    func testAuditSentences() {
        XCTAssertEqual(AuditEntry(at: Date(), action: "revoke", by: "ana", target: "leo").sentence, "ana removed leo")
        XCTAssertEqual(AuditEntry(at: Date(), action: "join", by: "leo").sentence, "leo joined")
    }
}
