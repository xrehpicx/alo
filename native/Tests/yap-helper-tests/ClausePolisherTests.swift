import XCTest

@testable import yap_helper

final class ClausePolisherTests: XCTestCase {
    /// Answers each clause when told to, and remembers what it was asked.
    private actor Engine {
        private(set) var asked: [String] = []
        private var waiting: [(match: String, continuation: CheckedContinuation<Void, Never>)] = []
        private var held: Set<String> = []

        func hold(_ text: String) { held.insert(text) }
        func release(_ text: String) {
            held.remove(text)
            for entry in waiting where entry.match == text { entry.continuation.resume() }
            waiting.removeAll { $0.match == text }
        }
        func answer(_ text: String) async -> String {
            asked.append(text)
            if held.contains(text) { await withCheckedContinuation { waiting.append((text, $0)) } }
            return text.replacingOccurrences(of: "teh", with: "the")
        }
        func count(_ text: String) -> Int { asked.filter { $0 == text }.count }
    }

    private func waitUntil(_ condition: () async -> Bool) async {
        for _ in 0..<2_000 {
            if await condition() { return }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTFail("timed out")
    }

    // MARK: - Splitting

    func testSplitGivesBackEveryCharacter() {
        for text in [
            "Ship it. Then test it, please.", "One.\n\nTwo three.\nFour", "Do this:\n1. First thing.\n2. Second thing.\n\nDone.",
            "Open Transcriber.swift. Use v0.1.7, e.g. the old one. OK?", "  spaced  out. Twice ", "", "\n",
            "If the build fails on the first machine, then restart the runner and try it once more.",
        ] {
            XCTAssertEqual(ClauseSplitter.split(text).map { $0.text + $0.separator }.joined(), text)
        }
    }

    func testSplitKeepsFileNamesAbbreviationsAndListsWhole() {
        XCTAssertEqual(
            ClauseSplitter.split("Open the old Transcriber.swift. Use e.g. The last one we had.").map(\.text),
            ["Open the old Transcriber.swift.", "Use e.g. The last one we had."])
        XCTAssertEqual(ClauseSplitter.split("1. First thing.\n2. Second thing.").map(\.polishable), [false, false])
    }

    // MARK: - Short pieces

    private func pieces(_ text: String) -> [String] { ClauseSplitter.split(text).map(\.text) }

    func testAShortSentenceGoesWithTheOneAfterIt() {
        XCTAssertEqual(
            pieces("Yeah, sounds good. Let's do it. I will send the deck tonight."),
            ["Yeah, sounds good. Let's do it.", "I will send the deck tonight."])
        XCTAssertEqual(pieces("Ship it. Then test it, please."), ["Ship it. Then test it, please."])
        XCTAssertEqual(
            pieces("Okay. We are going to leave at five tomorrow."), ["Okay. We are going to leave at five tomorrow."])
    }

    func testAShortEndGoesWithTheClauseBeforeIt() {
        let clauses = ClauseSplitter.split("I looked at the numbers. They look fine.")
        XCTAssertEqual(clauses.map(\.text), ["I looked at the numbers. They look fine."])
        XCTAssertEqual(clauses[0].opening, "I looked at the numbers.")
        XCTAssertEqual(
            pieces("If the build fails on the first machine, then restart the runner and try it again. Thanks."),
            ["If the build fails on the first machine,", "then restart the runner and try it again. Thanks."])
    }

    func testShortPiecesNeverCrossALineOrAList() {
        XCTAssertEqual(
            pieces("Thanks.\n\nI will send the deck tonight.\n1. One.\n2. Two.\nDone."),
            ["Thanks.", "I will send the deck tonight.", "1. One.", "2. Two.", "Done."])
        XCTAssertEqual(pieces("On my way."), ["On my way."])
    }

    func testGoingOnChangesNoClauseButTheLast() {
        let sentences = [
            "I looked at the numbers.", "They look fine.", "Ship it.", "Sam wants to see it first though.", "Okay.",
            "Then we can go over it on Friday,", "but not in the morning because I am out.", "Thanks.",
        ]
        var before: [String] = []
        for count in 1...sentences.count {
            let now = pieces(sentences.prefix(count).joined(separator: " "))
            XCTAssertEqual(Array(now.prefix(max(0, before.count - 1))), Array(before.dropLast()), "after \(count)")
            before = now
        }
        for piece in before { XCTAssertGreaterThanOrEqual(DictationRewriter.wordCount(piece), 5, piece) }
    }

    func testAShortEndIsReadWithASettledClauseThatStaysAsItIs() async {
        let polisher = ClausePolisher()
        await polisher.beginTake(1)
        let first = await polisher.polish("Fix teh parser in main.", takeID: 1, scope: 0, priority: nil) { _ in "Fix the parser in main." }
        XCTAssertEqual(first, "Fix the parser in main.")
        // The end is shown with what settled, and only the end is new.
        let kept = await polisher.polish("Fix teh parser in main. Than ship it.", takeID: 1, scope: 0, priority: nil) { request in
            XCTAssertEqual(request.text, "Fix the parser in main. Than ship it.")
            return "Fix the parser in main. Then ship it."
        }
        XCTAssertEqual(kept, "Fix the parser in main. Then ship it.")

        // An answer that rewrites the settled part is not used for it.
        await polisher.beginTake(2)
        _ = await polisher.polish("Fix teh parser in main.", takeID: 2, scope: 0, priority: nil) { _ in "Fix the parser in main." }
        let restyled = await polisher.polish("Fix teh parser in main. Ship it.", takeID: 2, scope: 0, priority: nil) { _ in
            "Repair the parser in main, then ship it."
        }
        XCTAssertEqual(restyled, "Fix the parser in main. Ship it.")
    }

    func testADeadlineKeepsWhatSettledBeforeAShortEnd() async {
        let polisher = ClausePolisher()
        await polisher.beginTake(1)
        _ = await polisher.polish("Fix teh parser in main.", takeID: 1, scope: 0, priority: nil) { _ in "Fix the parser in main." }
        let text = await polisher.settled("Fix teh parser in main. Ship it.", takeID: 1, scope: 0)
        XCTAssertEqual(text, "Fix the parser in main. Ship it.")
    }

    // MARK: - Edges

    func testAPolishThatDropsAnOpeningWordStaysInTheMiddle() {
        // "The" opened no sentence here, whatever the model thought.
        XCTAssertEqual(
            ClauseSplitter.restoringEdges(of: "but, um, the tests are still failing.", in: "The tests are still failing."),
            "the tests are still failing.")
        // Names and "I" keep the capital they always have.
        XCTAssertEqual(
            ClauseSplitter.restoringEdges(of: "because I think we are done.", in: "I think we are done."), "I think we are done.")
        XCTAssertEqual(
            ClauseSplitter.restoringEdges(of: "because, um, Priya is out today.", in: "Priya is out today."), "Priya is out today.")
        XCTAssertEqual(
            ClauseSplitter.restoringEdges(of: "and monday works for me.", in: "Monday works for me."), "Monday works for me.")
    }

    func testAPolishThatDropsAnOpeningWordStillOpensItsSentence() {
        XCTAssertEqual(
            ClauseSplitter.restoringEdges(of: "So the tests are failing.", in: "the tests are failing."), "The tests are failing.")
        for typed in ["iPhone sales are up again.", "package.json is still wrong.", "npm install fails on this Mac."] {
            XCTAssertEqual(ClauseSplitter.matchingOpening(of: "So " + typed, in: typed), typed)
        }
        XCTAssertEqual(
            ClauseSplitter.matchingOpening(of: "git push origin main", in: "Git push origin main"), "git push origin main")
    }

    func testTheEndOfASentenceIsNeitherLostNorDoubled() {
        XCTAssertEqual(ClauseSplitter.restoringEdges(of: "Ship it today please.", in: "Ship it today please"), "Ship it today please.")
        XCTAssertEqual(
            ClauseSplitter.restoringEdges(of: "If we meet at 3 p.m.,", in: "If we meet at 3 p.m.,"), "If we meet at 3 p.m.,")
    }

    /// The formatter leaves a take open when it cannot tell a question from a statement. The
    /// polish can, and its mark used to be taken off again.
    func testThePolishMayCloseTheTakeButNothingInsideIt() async {
        let open = "did you get a chance to look or do we wait"
        let closed = "did you get a chance to look or do we wait?"
        XCTAssertEqual(ClauseSplitter.restoringEdges(of: open, in: closed, closers: ".!?"), closed)
        XCTAssertEqual(ClauseSplitter.restoringEdges(of: open, in: closed), open)
        for typed in ["git push origin main", "have a look at package.json", "we should ship it because"] {
            XCTAssertEqual(ClauseSplitter.restoringEdges(of: typed, in: typed + ".", closers: ".!?"), typed)
        }
        let polisher = ClausePolisher()
        await polisher.beginTake(1)
        let last = await polisher.polish(open, takeID: 1, scope: 0, priority: nil) { _ in closed }
        XCTAssertEqual(last, closed)
        // The same words with more after them on a new line: no longer the end.
        let going = await polisher.settled(open + "\nthanks", takeID: 1, scope: 0)
        XCTAssertEqual(going, open + "\nthanks")
        // In front of "send message" a take gets the "?" it needs, and no period.
        let sent = await polisher.settled(open, takeID: 1, scope: 0, closers: "?")
        XCTAssertEqual(sent, closed)
    }

    func testAPolishedClauseFitsBackIntoItsSentence() {
        XCTAssertEqual(ClauseSplitter.restoringEdges(of: "then restart it", in: "Then restart it."), "then restart it")
        XCTAssertEqual(ClauseSplitter.restoringEdges(of: "If it fails,", in: "If it fails."), "If it fails,")
        XCTAssertEqual(ClauseSplitter.restoringEdges(of: "Is it done.", in: "Is it done?"), "Is it done?")
    }

    // MARK: - Locking

    func testALockedClauseIsNeverWrittenTwice() {
        var ledger = ClauseLedger()
        let key = ClauseLedger.key(for: "Ship the build.", scope: 1)
        XCTAssertTrue(ledger.lock("Ship the build.", for: key, takeID: 1))
        XCTAssertFalse(ledger.lock("SHIP IT!", for: key, takeID: 1))
        XCTAssertEqual(ledger.text(for: key, takeID: 1), "Ship the build.")
        XCTAssertNil(ledger.text(for: key, takeID: 2), "another take starts clean")
        XCTAssertFalse(ledger.lock("late", for: ClauseLedger.key(for: "late", scope: 1), takeID: 0))
    }

    func testNewSpeechNeverRepolishesOrChangesASettledClause() async {
        let (engine, polisher) = (Engine(), ClausePolisher())
        await polisher.beginTake(1)
        let first = await polisher.polish("Fix teh parser in main.", takeID: 1, scope: 0, priority: nil) { await engine.answer($0.text) }
        XCTAssertEqual(first, "Fix the parser in main.")
        // An engine that has changed its style must not be able to touch what is settled.
        let second = await polisher.polish("Fix teh parser in main. Then run teh tests again.", takeID: 1, scope: 0, priority: nil) { request in
            _ = await engine.answer(request.text)
            return request.text.uppercased()
        }
        XCTAssertEqual(second, "Fix the parser in main. THEN RUN TEH TESTS AGAIN.")
        let asked = await engine.asked
        XCTAssertEqual(asked, ["Fix teh parser in main.", "Then run teh tests again."])
    }

    func testAFinishedClauseGoesOnWhileTheSpeakerDoes() async {
        let (engine, polisher) = (Engine(), ClausePolisher())
        await polisher.beginTake(1)
        await engine.hold("Fix teh parser in main.")
        let stale = Task { await polisher.polish("Fix teh parser in main.", takeID: 1, scope: 0, priority: nil) { await engine.answer($0.text) } }
        await waitUntil { await engine.count("Fix teh parser in main.") == 1 }
        stale.cancel()
        await polisher.releaseUnfinished()
        await engine.release("Fix teh parser in main.")
        await waitUntil { await polisher.lockedCount == 1 }
        let text = await polisher.polish("Fix teh parser in main. Ship teh app right now.", takeID: 1, scope: 0, priority: nil) { await engine.answer($0.text) }
        XCTAssertEqual(text, "Fix the parser in main. Ship the app right now.")
        let count = await engine.count("Fix teh parser in main.")
        XCTAssertEqual(count, 1, "the thought was held, not done again")
    }

    func testHalfASentenceIsLetGoWhenSpeechResumes() async {
        let (engine, polisher) = (Engine(), ClausePolisher())
        await polisher.beginTake(1)
        await engine.hold("Fix teh")
        let stale = Task { await polisher.polish("Fix teh", takeID: 1, scope: 0, priority: nil) { await engine.answer($0.text) } }
        await waitUntil { await engine.count("Fix teh") == 1 }
        await polisher.releaseUnfinished()
        await engine.release("Fix teh")
        _ = await stale.value
        let locked = await polisher.lockedCount
        XCTAssertEqual(locked, 0)
    }

    func testNoAnswerIsNotLocked() async {
        let polisher = ClausePolisher()
        await polisher.beginTake(1)
        let first = await polisher.polish("Fix teh parser in main.", takeID: 1, scope: 0, priority: nil) { _ in nil }
        XCTAssertEqual(first, "Fix teh parser in main.")
        let second = await polisher.polish("Fix teh parser in main.", takeID: 1, scope: 0, priority: nil) { _ in "Fix the parser in main." }
        XCTAssertEqual(second, "Fix the parser in main.")
    }

    // MARK: - Key-up

    private func context(_ commands: [VoiceCommandRule] = []) -> TakePolishContext {
        TakePolishContext(
            take: 1, format: true, localPolish: true, enableITN: false, bundleIdentifier: "com.t3tools.t3code",
            inlineCode: false, learned: .empty, voiceCommands: commands)
    }

    func testKeyUpShipsSettledClausesAndOnlyTheEndUnpolished() async {
        let engine = Engine()
        let polisher = SpeculativePolisher(
            finalizer: { Dictation.Output(text: $0.raw) }, clauseFinalizer: { _, _, request in await engine.answer(request.text) })
        await polisher.beginTake(5)
        let ctx = context()
        let paused = PolishRequestKey(takeID: 5, raw: "Fix teh parser in main.", context: ctx, screenVersion: 0)
        _ = await polisher.resolveFinal(key: paused, context: ctx, screen: nil)
        await polisher.speechResumed()

        await engine.hold("Ship teh app right now.")
        let final = PolishRequestKey(takeID: 5, raw: "Fix teh parser in main. Ship teh app right now.", context: ctx, screenVersion: 0)
        let resolution = await polisher.resolveFinalWithDeadline(key: final, context: ctx, screen: nil)
        await engine.release("Ship teh app right now.")
        guard case .deadlineFallback(let entry) = resolution else { return XCTFail("expected a miss") }
        XCTAssertEqual(entry.output.text, "Fix the parser in main. Ship teh app right now.")
        XCTAssertEqual(entry.output.trace.rawBeforePolish, "Fix teh parser in main. Ship teh app right now.")
        XCTAssertTrue(entry.output.trace.polishChanged)
    }

    func testOnlyTheTrailingClauseIsLeftForKeyUp() async {
        let engine = Engine()
        let polisher = SpeculativePolisher(
            finalizer: { Dictation.Output(text: $0.raw) }, clauseFinalizer: { _, _, request in await engine.answer(request.text) })
        await polisher.beginTake(6)
        let ctx = context()
        _ = await polisher.resolveFinal(
            key: PolishRequestKey(takeID: 6, raw: "Fix teh parser in main.", context: ctx, screenVersion: 0), context: ctx, screen: nil)
        // The deadline is generous because this checks what is asked for, not how fast this Mac is today.
        let resolution = await polisher.resolveFinalWithDeadline(
            key: PolishRequestKey(takeID: 6, raw: "Fix teh parser in main. Ship teh app right now.", context: ctx, screenVersion: 0),
            context: ctx, screen: nil, deadlineMs: 20_000)
        guard case .ready(let entry) = resolution else { return XCTFail("expected ready") }
        XCTAssertEqual(entry.output.text, "Fix the parser in main. Ship the app right now.")
        let asked = await engine.asked
        XCTAssertEqual(asked, ["Fix teh parser in main.", "Ship teh app right now."])
    }

    func testATrailingVoiceCommandNeverReachesTheModel() {
        let rules = [VoiceCommandRule(phrase: "send message", action: .pressReturn)]
        let parts = SpeculativePolisher.separatingCommand("Ship it. send message", rules: rules)
        XCTAssertEqual(parts.body, "Ship it.")
        XCTAssertEqual(parts.command, " send message")
        XCTAssertEqual(SpeculativePolisher.separatingCommand("Ship it.", rules: rules).body, "Ship it.")
    }

    // MARK: - On screen

    func testSettledTextOnScreenKeepsItsStyle() {
        let typed = "Fix the parser, it is slow. Then run"
        XCTAssertEqual(
            SettledPrefix.reconcile(typed: typed, lockedCount: 27, final: "Fix the parser. It is slow. Then run the tests."),
            "Fix the parser, it is slow. Then run the tests.")
        XCTAssertEqual(
            SettledPrefix.reconcile(typed: "fix the parser ", lockedCount: 15, final: "Fix the parser."), "fix the parser.")
    }

    func testAChangedWordStillReachesTheScreen() {
        XCTAssertNil(SettledPrefix.reconcile(typed: "Deploy to broad. ", lockedCount: 17, final: "Deploy to prod. Now."))
        XCTAssertNil(SettledPrefix.reconcile(typed: "Do not ship it. ", lockedCount: 16, final: "Do ship it. Now."))
        XCTAssertNil(SettledPrefix.reconcile(typed: "Push to main prod. ", lockedCount: 19, final: "Push to prod. Now."))
        XCTAssertNil(SettledPrefix.reconcile(typed: "abc", lockedCount: 0, final: "abc"))
    }
}
