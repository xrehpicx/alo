import Foundation

/// Read-only `yap journal <tool> --json` CLI and Mac-side `YapJournalSnapshot` loader.
///
/// Shares the exact `YapJournalEngine` tool surface with Makima's in-process agent loop so both
/// coding agents (via CLI) and Makima see identical records, citation refs, and fail-closed privacy rules.
enum JournalCLI {
    static let usage = """
        usage: yap journal <subcommand> [options] [--json]
          day [YYYY-MM-DD|today|yesterday|weekday] [--days N]
          search <query> [--kind all|meeting|ambient|note|photo|dictation|person|loop|chat]
                         [--on DAY | --from DAY --through DAY] [--speaker NAME] [--context 0..3] [--limit N]
          meetings [--from DAY] [--through DAY] [--limit N]
          meeting <id-or-title> [--date DAY] [--offset N] [--limit N]
          ambient [--on DAY | --from DAY --through DAY] [--after ISO] [--before ISO] [--speaker NAME] [--limit N]
          people [name]
          loops [--all] [--speaker NAME] [--limit N]
          notes [query] [--from DAY] [--through DAY] [--limit N]
          photos [query] [--on DAY | --from DAY --through DAY] [--session ID] [--limit N]
          dictations [query] [--on DAY | --from DAY --through DAY] [--limit N]
          chats [query] [--chat NAME] [--from DAY] [--through DAY] [--limit N]
        """

    /// Fail-closed Privacy Lock check for CLI reads: re-reads persisted config from disk.
    /// Treats unreadable/corrupt/ambiguous config, or a lock flag that is anything but `false`, as locked.
    /// What answers another device asks `isPersistedPrivacyLocked`, which does not take silence for an answer.
    static func isPrivacyLocked(
        configURL: URL = Paths.config,
        env: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        if isLocked(by: env) { return true }
        // A Mac on which no setting was ever changed has no file, and one written by hand may leave a switch out.
        guard FileManager.default.fileExists(atPath: configURL.path) else { return false }
        guard let saved = SavedLock.read(configURL) else { return true }
        return saved.lock == .on || saved.vault == .on
    }

    /// For what answers a paired iPhone: open only when the file says so in as many words. The file is read anew each time.
    ///
    /// | saved in `config.json`                       | has to be                                          |
    /// |----------------------------------------------|----------------------------------------------------|
    /// | `ambientEncryptWithSecureEnclave`            | there, and `false`                                 |
    /// | `privacyLockEnabled`, `privacyLocked`        | `false`, or not there: no Mac app has written them |
    /// | `privacyMuted`                               | `false`, or not there: the running app has it      |
    /// | `privacyMuteUntil`, `ambientPrivacyMuteUntil` | `null`, or not there                              |
    ///
    /// Everything else is a lock: no file, one that cannot be read, that has the same key twice, or that has something other
    /// than `true` or `false` for a switch. Nobody is locked out by a missing file: iPhone Sync is off until it is switched on,
    /// and that saves every setting this Mac has, the vault among them.
    static func isPersistedPrivacyLocked(
        configURL: URL = Paths.config,
        env: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        guard !isLocked(by: env), let saved = SavedLock.read(configURL) else { return true }
        return saved.vault != .off || saved.lock == .on || saved.mute == .on
    }

    /// For what is about to record a meeting: `isPrivacyLocked` without the vault, which seals Ambient and has never kept
    /// anybody from recording a meeting, and with a Privacy Mute, should one be saved. No file is a Mac on which no setting
    /// was ever changed; one that is there and cannot be read is a lock.
    static func isMeetingLocked(
        configURL: URL = Paths.config,
        env: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        savedLocks(configURL: configURL, env: env).privacy
    }

    /// The saved Privacy Lock (or Mute) and the saved vault, from one reading of the file. Both are on when it is there and
    /// cannot be read, or is larger than settings are.
    static func savedLocks(
        configURL: URL = Paths.config,
        env: [String: String] = ProcessInfo.processInfo.environment
    ) -> (privacy: Bool, vault: Bool) {
        if isLocked(by: env) { return (true, true) }
        switch SavedLock.contents(of: configURL) {
        case .missing: return (false, false)
        case .refused, .failed: return (true, true)
        case .data(let data):
            guard let saved = SavedLock.parse(data) else { return (true, true) }
            return (saved.lock == .on || saved.mute == .on, saved.vault == .on)
        }
    }

    private static func isLocked(by env: [String: String]) -> Bool {
        let raw = env["YAP_PRIVACY_LOCK"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return raw.map(["1", "true", "yes", "on"].contains) ?? false
    }

    /// What `config.json` says about the locks.
    private struct SavedLock: Decodable {
        /// `on` for whatever is there and is not plainly off.
        enum Word { case off, on, missing }
        let vault, lock, mute: Word

        private enum CodingKeys: String, CodingKey {
            case ambientEncryptWithSecureEnclave, privacyLockEnabled, privacyLocked
            case privacyMuted, privacyMuteUntil, ambientPrivacyMuteUntil
        }

        /// Nil when it cannot be read, or can be read in more than one way.
        static func read(_ url: URL) -> SavedLock? {
            guard case .data(let data) = contents(of: url) else { return nil }
            return parse(data)
        }

        /// A normal config is a few KB. One larger than this is never read.
        private static let maxBytes = 4 * 1024 * 1024

        /// Links are followed: people keep their settings in a dotfiles folder.
        static func contents(of url: URL) -> NoFollowFile.Contents {
            // Non-blocking, so a pipe left under the name cannot hang the caller.
            let file = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
            guard file >= 0 else { return errno == ENOENT ? .missing : .failed }
            defer { close(file) }
            return NoFollowFile.read(file, maxBytes: maxBytes)
        }

        static func parse(_ data: Data) -> SavedLock? {
            guard StrictJSON.hasOneReading(data) else { return nil }
            return try? JSONDecoder().decode(SavedLock.self, from: data)
        }

        init(from decoder: Decoder) throws {
            let saved = try decoder.container(keyedBy: CodingKeys.self)
            func word(_ keys: CodingKeys...) -> Word {
                let there = keys.filter(saved.contains)
                if there.isEmpty { return .missing }
                return there.allSatisfy { (try? saved.decode(Bool.self, forKey: $0)) == false } ? .off : .on
            }
            vault = word(.ambientEncryptWithSecureEnclave)
            lock = word(.privacyLockEnabled, .privacyLocked)
            // Any end counts, past or not: nothing here says what it is written in.
            let hasEnd = [CodingKeys.privacyMuteUntil, .ambientPrivacyMuteUntil].contains {
                saved.contains($0) && (try? saved.decodeNil(forKey: $0)) != true
            }
            mute = hasEnd ? .on : word(.privacyMuted)
        }
    }

    static func resolvedClock(env: [String: String] = ProcessInfo.processInfo.environment) -> (now: Date, calendar: Calendar) {
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = 2 // Monday-first
        if let tzID = env["YAP_TZ"]?.trimmingCharacters(in: .whitespacesAndNewlines), !tzID.isEmpty,
           let tz = TimeZone(identifier: tzID)
        {
            cal.timeZone = tz
        } else {
            cal.timeZone = .current
        }
        if let isoRaw = env["YAP_NOW_ISO"]?.trimmingCharacters(in: .whitespacesAndNewlines), !isoRaw.isEmpty {
            let f1 = ISO8601DateFormatter()
            f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let f2 = ISO8601DateFormatter()
            f2.formatOptions = [.withInternetDateTime]
            if let date = f1.date(from: isoRaw) ?? f2.date(from: isoRaw) {
                return (date, cal)
            }
        }
        return (Date(), cal)
    }

    /// Loads a read-only `YapJournalSnapshot` from `supportDir` (default `Paths.support`).
    /// Returns `nil` when Privacy Lock is on. Never reads sealed meeting transcripts or notes.
    static func loadSnapshot(
        supportDir: URL = Paths.support,
        configURL: URL = Paths.config,
        env: [String: String] = ProcessInfo.processInfo.environment
    ) -> YapJournalSnapshot? {
        guard !isPrivacyLocked(configURL: configURL, env: env) else { return nil }

        let meetingsRoot = supportDir.appendingPathComponent("Meetings", isDirectory: true)
        let sessions = MeetingStore.listSessions(root: meetingsRoot)
        var speakerMeetingCounts: [String: Int] = [:]
        var sealedSessionIDs = Set<String>()

        var meetings: [YapJournalMeeting] = []
        for record in sessions {
            let dir = URL(fileURLWithPath: record.directoryPath, isDirectory: true)
            let isSealed = record.isEncrypted || AmbientVault.isSessionEncrypted(in: dir)
            let startedAt = record.createdDate ?? Date.distantPast
            if isSealed {
                sealedSessionIDs.insert(record.id)
                meetings.append(YapJournalMeeting(
                    id: record.id, title: record.title, startedAt: startedAt,
                    durationSeconds: record.durationSeconds, isAmbient: record.isAmbient,
                    isSealed: true))
                continue
            }

            let doc = MeetingStore.loadTranscript(in: dir)
            let notes = MeetingStore.loadNotes(in: dir).trimmingCharacters(in: .whitespacesAndNewlines)
            let baseStart = doc.flatMap { PageLoading.parseISO8601Date($0.createdAt) } ?? startedAt
            let rawSegments: [MeetingSegment] = doc.flatMap(\.segments) ?? []
            let turns: [YapJournalTurn] = rawSegments.enumerated().compactMap { idx, seg -> YapJournalTurn? in
                let text = seg.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return nil }
                let speaker = doc?.resolvedLabel(for: seg.speakerId) ?? seg.speakerLabel
                let at = baseStart.addingTimeInterval(seg.start)
                return YapJournalTurn(id: "\(record.id)#\(idx)", speaker: speaker, text: text, at: at, offsetSeconds: seg.start)
            }

            var speakers = record.speakerNames
            if speakers.isEmpty, let doc {
                speakers = Array(Set(doc.speakers.map { doc.resolvedLabel(for: $0.id) })).sorted()
            }
            if !record.isAmbient {
                for s in Set(speakers.map { $0.lowercased() }) {
                    speakerMeetingCounts[s, default: 0] += 1
                }
            }

            // Read structured summary / decisions / actions from agent panels if present
            var summary = ""
            var decisions: [String] = []
            var actions: [String] = []
            if let surface = MeetingAgentPanelStore.loadSurface(in: dir) {
                for panel in surface.panels {
                    let t = panel.title.lowercased()
                    for block in panel.blocks {
                        switch block {
                        case .markdown(let m):
                            let txt = m.text.trimmingCharacters(in: .whitespacesAndNewlines)
                            if summary.isEmpty, !txt.isEmpty { summary = txt }
                        case .callout(let c):
                            let txt = c.text.trimmingCharacters(in: .whitespacesAndNewlines)
                            if summary.isEmpty, !txt.isEmpty { summary = txt }
                        case .list(let list):
                            let lines = list.items.map(\.text).filter { !$0.isEmpty }
                            if t.contains("decision") { decisions += lines }
                            else if t.contains("action") || t.contains("next") { actions += lines }
                        case .checklist(let cl):
                            let lines = cl.items.map { item in
                                let prefix = item.checked ? "[done] " : ""
                                let who = item.assignee.map { "\($0): " } ?? ""
                                return "\(prefix)\(who)\(item.text)"
                            }
                            actions += lines
                        default: break
                        }
                    }
                }
            }

            meetings.append(YapJournalMeeting(
                id: record.id, title: record.title, startedAt: baseStart,
                durationSeconds: record.durationSeconds, isAmbient: record.isAmbient,
                isSealed: false, speakers: speakers, summary: summary,
                decisions: decisions, actions: actions, notes: notes, turns: turns))
        }

        // Notes (from `<support>/Notes/notes.json` if present)
        let notesURL = supportDir.appendingPathComponent("Notes/notes.json")
        let notes: [YapJournalNote] = decodeJSONArray(from: notesURL)

        // Photos (synced media + optional `<support>/Photos/photos.json`, never locked or from sealed sessions)
        var photos: [YapJournalPhoto] = []
        let syncedMediaRoot = supportDir.appendingPathComponent("SyncedMedia", isDirectory: true)
        if FileManager.default.fileExists(atPath: syncedMediaRoot.path) {
            let ambientPhotos = AmbientTimelineStore.loadSyncedPhotos(root: syncedMediaRoot, meetingsRoot: meetingsRoot, ambientVaultLocked: false)
            let meetingPhotos = MeetingSyncedPhotos.load(root: syncedMediaRoot, meetingsRoot: meetingsRoot, ambientVaultLocked: false)
            var seenPhotoIDs = Set<String>()
            for p in ambientPhotos + meetingPhotos where seenPhotoIDs.insert(p.id).inserted {
                let sid = p.meetingId ?? p.sessionId
                if let sid, sealedSessionIDs.contains(sid) { continue }
                guard !MediaMomentFiles(id: p.id, media: p.imageURL).isLocked else { continue }
                photos.append(YapJournalPhoto(
                    id: p.id, sessionId: sid, kind: p.kind.rawValue,
                    caption: p.caption ?? "", ocrText: p.ocrText ?? "",
                    capturedAt: p.capturedAt, isLocked: false))
            }
        }
        let extraPhotos: [YapJournalPhoto] = decodeJSONArray(from: supportDir.appendingPathComponent("Photos/photos.json"))
        for p in extraPhotos where !p.isLocked {
            if let sid = p.sessionId, sealedSessionIDs.contains(sid) { continue }
            if !photos.contains(where: { $0.id == p.id }) { photos.append(p) }
        }

        // Dictations (`history.jsonl`)
        let historyURL = supportDir.appendingPathComponent("history.jsonl")
        let dictations: [YapJournalDictation] = History.entries(limit: 500, from: historyURL).compactMap { entry -> YapJournalDictation? in
            let text = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, let date = entry.date else { return nil }
            return YapJournalDictation(id: entry.id, text: text, app: entry.appBundleID ?? "", at: date)
        }

        // People (`SpeakerVoiceprintStore`)
        let profiles = SpeakerVoiceprintStore.load(root: meetingsRoot)
        let people: [YapJournalPerson] = profiles.map { p in
            YapJournalPerson(
                id: p.id, name: p.name, role: p.role ?? "", notes: p.notes ?? "",
                conversationCount: speakerMeetingCounts[p.name.lowercased()] ?? 0)
        }

        // Open loops (`ambient/open-loops.json`, falling back to `<support>/open-loops.json`)
        let ambientLoopsURL = supportDir.appendingPathComponent("ambient/open-loops.json")
        let fallbackLoopsURL = supportDir.appendingPathComponent("open-loops.json")
        let loopsURL = FileManager.default.fileExists(atPath: ambientLoopsURL.path) ? ambientLoopsURL : fallbackLoopsURL
        let rawLoops = AmbientOpenLoopStore.load(from: loopsURL)
        let loops: [YapJournalLoop] = rawLoops.compactMap { l in
            guard !sealedSessionIDs.contains(l.sessionId) else { return nil }
            let at = l.spokenAt ?? PageLoading.parseISO8601Date(l.createdAt) ?? Date.distantPast
            return YapJournalLoop(
                id: l.id, text: l.text, completed: l.completed, withSpeaker: l.withSpeaker ?? "",
                sessionId: l.sessionId, sessionTitle: l.sessionTitle, spokenAt: at,
                contextSummary: l.contextSummary ?? "", suggestedDoneQuote: l.suggestedDoneQuote ?? "")
        }

        // Encrypted Mesh Chats (strictly gated by `!isPrivacyLocked` above; fixture store or decrypted Mesh store)
        let chats = loadMeshChats(supportDir: supportDir)

        guard !isPrivacyLocked(configURL: configURL, env: env) else { return nil }
        return YapJournalSnapshot(
            meetings: meetings, notes: notes, photos: photos, dictations: dictations,
            people: people, loops: loops, chats: chats)
    }

    private static func loadMeshChats(supportDir: URL) -> [YapJournalChatMessage] {
        // Fixture/test chat store inside isolated support directory (only read when unlocked).
        let fixtureChatsURL = supportDir.appendingPathComponent("Mesh/chats.json")
        let fixtureChats: [YapJournalChatMessage] = decodeJSONArray(from: fixtureChatsURL)
        if !fixtureChats.isEmpty { return fixtureChats }

        // Live encrypted `mesh.db` store when unlocked & Keychain key is present.
        let meshDir = supportDir.appendingPathComponent("Mesh", isDirectory: true)
        guard FileManager.default.fileExists(atPath: meshDir.appendingPathComponent("mesh.db").path) else { return [] }
        let identitySecrets = YapperKeychain(service: "com.yap-dictate.yapper")
        guard let seed = try? identitySecrets.secret("root"), seed.count == 32,
              let root = try? YapperRoot(seed: seed)
        else { return [] }
        let meshSecrets = YapperKeychain(service: YapMeshStore.service)
        guard let ownerKey = try? root.identityKey().publicKey.rawRepresentation,
              let store = try? YapMeshStore(
                  folder: MeshFolder(directory: meshDir), secrets: meshSecrets,
                  owner: ownerKey, now: Date())
        else { return [] }
        defer { store.close() }
        guard let conversations = try? store.conversations(me: ownerKey) else { return [] }
        var out: [YapJournalChatMessage] = []
        for convo in conversations {
            let chatIDHex = convo.id.map { String(format: "%02x", $0) }.joined()
            guard let msgs = try? store.messages(convo.id, me: ownerKey, limit: 80) else { continue }
            for msg in msgs {
                guard case .text(let text) = msg.body, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                let sender = msg.isMine ? "You" : convo.title
                let at = YapMeshClock.date(msg.time)
                out.append(YapJournalChatMessage(
                    id: msg.id.base64EncodedString(), chatId: chatIDHex, chatTitle: convo.title,
                    sender: sender, isMine: msg.isMine, text: text, at: at))
            }
        }
        return out
    }

    private static func decodeJSONArray<T: Decodable>(from url: URL) -> [T] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode([T].self, from: data)) ?? []
    }

    // MARK: - CLI Runner

    static func run(_ args: [String]) -> Never {
        guard let sub = args.first, !["help", "--help", "-h"].contains(sub) else {
            print(usage)
            exit(0)
        }
        if isPrivacyLocked() {
            printJSON(["locked": true, "error": "Privacy Lock is enabled. Journal reads are blocked."])
            exit(1)
        }
        let rest = Array(args.dropFirst())
        let (call, errorMessage) = parseCLI(sub: sub, rest: rest)
        guard let call else {
            fail(errorMessage ?? usage)
        }
        let (clockNow, clockCalendar) = resolvedClock()
        let engine = YapJournalEngine(
            isLocked: { isPrivacyLocked() },
            now: { clockNow },
            calendar: clockCalendar,
            snapshot: { loadSnapshot() }
        )
        runAsync {
            let ledger = YapJournalRefLedger()
            do {
                let output = try await engine.execute(call, ledger: ledger)
                if let data = output.jsonText.data(using: .utf8),
                   let obj = try? JSONSerialization.jsonObject(with: data)
                {
                    printJSON(obj)
                } else {
                    print(output.jsonText)
                }
            } catch YapJournalError.privacyLocked {
                printJSON(["locked": true, "error": "Privacy Lock is enabled. Journal reads are blocked."])
                exit(1)
            }
        }
    }

    static func parseCLI(sub: String, rest: [String]) -> (YapJournalToolCall?, String?) {
        guard let tool = YapJournalToolName.parse(sub) else {
            return (nil, "unknown journal subcommand \"\(sub)\"\n\(usage)")
        }
        var args: [String: String] = [:]
        var positional: [String] = []
        var i = 0
        while i < rest.count {
            let token = rest[i]
            if token == "--json" {
                i += 1
                continue
            }
            if token == "--all" {
                args["all"] = "true"
                i += 1
                continue
            }
            if token.hasPrefix("--"), i + 1 < rest.count {
                let key = String(token.dropFirst(2))
                args[key] = rest[i + 1]
                i += 2
                continue
            }
            positional.append(token)
            i += 1
        }
        let joinedPositional = positional.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        switch tool {
        case .day:
            if !joinedPositional.isEmpty, args["day"] == nil { args["day"] = joinedPositional }
        case .search:
            if !joinedPositional.isEmpty, args["query"] == nil { args["query"] = joinedPositional }
            guard let q = args["query"], !q.isEmpty else { return (nil, "usage: yap journal search <query> [--kind ...] [--on DAY]") }
        case .meetingRead:
            if !joinedPositional.isEmpty, args["id"] == nil { args["id"] = joinedPositional }
            guard let id = args["id"], !id.isEmpty else { return (nil, "usage: yap journal meeting <id-or-title> [--date DAY]") }
        case .peopleGet:
            if !joinedPositional.isEmpty, args["name"] == nil { args["name"] = joinedPositional }
        case .notesRead, .photosList, .dictationsList, .chatsSearch:
            if !joinedPositional.isEmpty, args["query"] == nil { args["query"] = joinedPositional }
        case .meetingsList, .ambientRead, .loopsList:
            break
        }
        return (YapJournalToolCall(name: tool.rawValue, arguments: args), nil)
    }
}
