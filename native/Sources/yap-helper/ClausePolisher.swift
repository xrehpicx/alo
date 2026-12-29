import Foundation

/// Polishes a take one clause at a time and keeps what it has finished.
///
/// A pause used to start one rewrite of the whole take, and speaking on threw it away. Here the
/// clauses already said go on being polished while the speaker carries on, each at most once, so
/// by key-up only the last few words are left to do.
///
/// Every clause is its own request with no shared request group: the engine drops the older of
/// two requests in one group, which is right for two versions of a sentence and wrong for two
/// different sentences. Work nobody wants any more is ended by cancelling its task.
actor ClausePolisher {
    struct Request: Sendable, Equatable {
        let text: String
        let priority: String?
    }

    /// nil means the engine gave no answer, so the clause may be asked for again. An answer that
    /// was turned down by the safety checks comes back as the text itself, and that is final.
    typealias Polish = @Sendable (Request) async -> String?

    private struct Running {
        let id: UInt64
        let task: Task<Void, Never>
    }

    private var ledger = ClauseLedger()
    private var running: [ClauseLedger.Key: Running] = [:]
    private var nextID: UInt64 = 0

    var lockedCount: Int { ledger.count }

    func beginTake(_ takeID: UInt64) {
        cancelAll()
        ledger.reset(takeID: takeID)
    }

    /// Ends all outstanding work. What is already locked stays.
    func cancelAll() {
        for entry in running.values { entry.task.cancel() }
        running.removeAll(keepingCapacity: true)
    }

    /// The speaker went on. A clause that reads as finished keeps being polished; half a
    /// sentence is about to change, so its polish would be wasted.
    func releaseUnfinished() {
        for (key, entry) in running where !Self.isFinished(key) {
            entry.task.cancel()
            running.removeValue(forKey: key)
        }
    }

    private static func isFinished(_ key: ClauseLedger.Key) -> Bool {
        key.ending.last.map { ".!?\"')]”’,;:".contains($0) } ?? false
    }

    /// The marks a polish may close a take with that came without one.
    static let closers = ".!?"

    /// `text` with every clause polished, reusing whatever is locked or already being worked on.
    func polish(
        _ text: String, takeID: UInt64, scope: Int, priority: String?, closers: String = ClausePolisher.closers,
        using polish: @escaping Polish
    ) async -> String {
        if takeID != ledger.takeID { beginTake(takeID) }
        let clauses = ClauseSplitter.split(text)
        let keys = clauses.map { ClauseLedger.key(for: $0.text, scope: scope) }

        // The recognizer changed its mind about these words, or the speaker took them back.
        let openings = clauses.map { clause in clause.opening.map { ClauseLedger.key(for: $0, scope: scope) } }
        let wanted = Set(keys).union(openings.compactMap { $0 })
        for (key, entry) in running where !wanted.contains(key) {
            entry.task.cancel()
            running.removeValue(forKey: key)
        }
        for ((clause, key), opening) in zip(zip(clauses, keys), openings)
        where clause.polishable && ledger.text(for: key, takeID: takeID) == nil && running[key] == nil {
            start(clause, key: key, opening: opening, takeID: takeID, priority: priority, using: polish)
        }
        for key in keys {
            guard !Task.isCancelled else { break }
            await running[key]?.task.value
        }
        return assemble(clauses, keys: keys, scope: scope, takeID: takeID, closers: closers)
    }

    /// `text` with the clauses locked so far, and the rest as it came. Starts and awaits nothing.
    func settled(_ text: String, takeID: UInt64, scope: Int, closers: String = ClausePolisher.closers) -> String {
        guard takeID == ledger.takeID, ledger.count > 0 else { return text }
        let clauses = ClauseSplitter.split(text)
        return assemble(
            clauses, keys: clauses.map { ClauseLedger.key(for: $0.text, scope: scope) }, scope: scope, takeID: takeID,
            closers: closers)
    }

    private func assemble(
        _ clauses: [ClauseSplitter.Clause], keys: [ClauseLedger.Key], scope: Int, takeID: UInt64, closers: String
    ) -> String {
        zip(clauses, keys).enumerated().map { index, entry in
            let (clause, key) = entry
            guard clause.polishable else { return clause.text + clause.separator }
            let opening = clause.opening.map { ClauseLedger.key(for: $0, scope: scope) }
            guard let locked = ledger.text(for: key, takeID: takeID)
                ?? withSettledOpening(clause, opening: opening, takeID: takeID) else { return clause.text + clause.separator }
            // The recognizer may since have joined or split the sentence, which moves its capital,
            // and what ended the take when this was polished may be in the middle of it by now.
            let isLast = index == clauses.count - 1
            return ClauseSplitter.restoringEdges(of: clause.text, in: locked, closers: isLast ? closers : "") + clause.separator
        }.joined()
    }

    /// The part of `clause` that settled before its last few words were said, with those as they came.
    private func withSettledOpening(
        _ clause: ClauseSplitter.Clause, opening: ClauseLedger.Key?, takeID: UInt64
    ) -> String? {
        guard let said = clause.opening, let opening, let settled = ledger.text(for: opening, takeID: takeID) else { return nil }
        return settled + clause.text.dropFirst(said.count)
    }

    private func start(
        _ clause: ClauseSplitter.Clause, key: ClauseLedger.Key, opening: ClauseLedger.Key?, takeID: UInt64,
        priority: String?, using polish: @escaping Polish
    ) {
        nextID &+= 1
        let id = nextID
        let before = opening.flatMap { running[$0]?.task }
        let task = Task(priority: .userInitiated) {
            // The closing words are read together with the clause before them. When that one is
            // settled, or about to be, it is read as it settled and is not written again.
            await before?.value
            let settled = self.withSettledOpening(clause, opening: opening, takeID: takeID)
            let source = settled ?? clause.text
            let answer = Task.isCancelled ? nil : await polish(Request(text: source, priority: priority))
            self.finish(
                id: id, key: key, source: source, answer: Task.isCancelled ? nil : answer,
                keeping: settled == nil ? nil : opening, takeID: takeID)
        }
        running[key] = Running(id: id, task: task)
    }

    private func finish(
        id: UInt64, key: ClauseLedger.Key, source: String, answer: String?, keeping opening: ClauseLedger.Key?, takeID: UInt64
    ) {
        if running[key]?.id == id { running.removeValue(forKey: key) }
        guard let answer else { return }
        var text = ClauseSplitter.restoringEdges(of: source, in: answer, closers: Self.closers)
        if let opening, let settled = ledger.text(for: opening, takeID: takeID), !text.hasPrefix(settled) { text = source }
        ledger.lock(text, for: key, takeID: takeID)
    }
}
