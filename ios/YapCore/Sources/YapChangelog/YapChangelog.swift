import Foundation

// What's New: every build of Yap for iPhone and what it brought, kept in the app so it can
// be read without a network, and the mark of how far the user has read.
//
// A build adds one entry at the top of `YapChangelog.entries`. Nothing else has to change:
// Settings shows its dot when the running build has an entry newer than the one last seen.

// MARK: - Entries

/// What part of Yap a change is about. It picks the symbol beside the change.
public enum YapChangelogCategory: String, Codable, CaseIterable, Sendable {
    case app
    case keyboard
    case dictation
    case ambient
    case meetings
    case liveActivity
    case shortcuts
    case mac
    case compute
    case sync
    case vibes
    case capture
    case privacy
    case design
    case models

    public var title: String {
        switch self {
        case .app: return "App"
        case .keyboard: return "Keyboard"
        case .dictation: return "Dictation"
        case .ambient: return "Ambient"
        case .meetings: return "Meetings"
        case .liveActivity: return "Live Activity"
        case .shortcuts: return "Shortcuts"
        case .mac: return "Mac"
        case .compute: return "Compute"
        case .sync: return "Sync"
        case .vibes: return "Vibes"
        case .capture: return "Photos"
        case .privacy: return "Privacy"
        case .design: return "Design"
        case .models: return "Models"
        }
    }

    /// An SF Symbol that every system Yap runs on has.
    public var symbolName: String {
        switch self {
        case .app: return "sparkles"
        case .keyboard: return "keyboard"
        case .dictation: return "mic"
        case .ambient: return "waveform"
        case .meetings: return "person.2.wave.2"
        case .liveActivity: return "rectangle.inset.topleading.filled"
        case .shortcuts: return "square.stack.3d.up"
        case .mac: return "desktopcomputer"
        case .compute: return "cpu"
        case .sync: return "arrow.triangle.2.circlepath"
        case .vibes: return "music.note"
        case .capture: return "camera"
        case .privacy: return "lock"
        case .design: return "paintbrush"
        case .models: return "square.stack.3d.down.right"
        }
    }
}

/// One thing a build brought.
public struct YapChangelogHighlight: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var title: String
    public var detail: String
    public var category: YapChangelogCategory

    public init(_ title: String, _ detail: String, category: YapChangelogCategory) {
        self.title = title
        self.detail = detail
        self.category = category
    }

    public var id: String { title }
}

/// One build of Yap for iPhone.
public struct YapChangelogEntry: Codable, Equatable, Hashable, Identifiable, Sendable {
    /// "0.1.87".
    public var version: String
    public var build: Int
    /// The day the build was made, as `2026-12-20`.
    public var date: String
    /// The build in one line.
    public var headline: String
    public var highlights: [YapChangelogHighlight]

    public init(version: String, build: Int, date: String, headline: String, highlights: [YapChangelogHighlight]) {
        self.version = version
        self.build = build
        self.date = date
        self.headline = headline
        self.highlights = highlights
    }

    public var id: String { label }

    /// "0.1.87 (8)": how a build is written everywhere, and how it is remembered.
    public var label: String {
        "\(version) (\(build))"
    }

    public var marker: YapChangelogVersion {
        YapChangelogVersion(version: version, build: build)
    }

    /// `date` as a day, at noon UTC so it is the same day wherever it is read. `nil` when
    /// `date` is not a day.
    public var day: Date? {
        let parts = date.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var components = DateComponents()
        components.year = parts[0]
        components.month = parts[1]
        components.day = parts[2]
        components.hour = 12
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        guard let day = calendar.date(from: components),
              calendar.component(.month, from: day) == parts[1],
              calendar.component(.day, from: day) == parts[2] else { return nil }
        return day
    }
}

/// A version and a build that can be put in order: 0.1.9 comes before 0.1.10, and of two
/// builds of one version the higher number is the later.
public struct YapChangelogVersion: Comparable, Equatable, Hashable, Sendable {
    public var components: [Int]
    /// `nil` when only a version is known. It then stands for every build of that version.
    public var build: Int?

    public init(version: String, build: Int? = nil) {
        self.components = version
            .split(separator: ".")
            .map { Int($0.prefix(while: \.isNumber)) ?? 0 }
        self.build = build
    }

    /// Reads "0.1.87 (8)", "0.1.87" and "0.1.87 (8) beta". `nil` when no number leads.
    public init?(label: String) {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first, first.isNumber else { return nil }
        let version = String(trimmed.prefix(while: { $0.isNumber || $0 == "." }))
        var build: Int?
        if let open = trimmed.firstIndex(of: "("), let close = trimmed[open...].firstIndex(of: ")") {
            build = Int(trimmed[trimmed.index(after: open)..<close].trimmingCharacters(in: .whitespaces))
        }
        self.init(version: version, build: build)
    }

    public var versionString: String {
        components.map(String.init).joined(separator: ".")
    }

    /// "0.1.87 (8)", or "0.1.87" when the build is not known.
    public var label: String {
        build.map { "\(versionString) (\($0))" } ?? versionString
    }

    private static func compare(_ a: [Int], _ b: [Int]) -> Int {
        for index in 0..<max(a.count, b.count) {
            let x = index < a.count ? a[index] : 0
            let y = index < b.count ? b[index] : 0
            if x != y { return x < y ? -1 : 1 }
        }
        return 0
    }

    public static func == (a: YapChangelogVersion, b: YapChangelogVersion) -> Bool {
        compare(a.components, b.components) == 0 && a.build == b.build
    }

    public func hash(into hasher: inout Hasher) {
        var trimmed = components
        while trimmed.last == 0 { trimmed.removeLast() }
        hasher.combine(trimmed)
        hasher.combine(build)
    }

    public static func < (a: YapChangelogVersion, b: YapChangelogVersion) -> Bool {
        let order = compare(a.components, b.components)
        if order != 0 { return order < 0 }
        // Of one version, a build is later than another only when both are known.
        guard let x = a.build, let y = b.build else { return false }
        return x < y
    }

    /// The same version, and the same build where both say which.
    public func matches(_ other: YapChangelogVersion) -> Bool {
        guard Self.compare(components, other.components) == 0 else { return false }
        guard let build, let theirs = other.build else { return true }
        return build == theirs
    }
}

// MARK: - The History

public enum YapChangelog {
    /// Every build, the newest first.
    public static let entries: [YapChangelogEntry] = [
        YapChangelogEntry(
            version: "0.1.88",
            build: 52,
            date: "2027-01-02",
            headline: "Reliable alo keyboard wordmark rendering and sharper, more forgiving swipe typing.",
            highlights: [
                YapChangelogHighlight("Reliable alo Keyboard Wordmark", "Top-left alo keyboard wordmark now renders cleanly across all 10 styles without extension-blanking Canvas filters.", category: .keyboard),
                YapChangelogHighlight("Smarter Swipe Typing & Quick Swap", "Improves context separation for close pairs (fine/find, mine/mind, wine/wind), adds 1-tap runner-up swap in the left bar slot on close calls, suppresses immediate re-swipe of Backspace-rejected words, gates personal learning by confidence, and adds softer close-call commit haptics with a subtle landing ring.", category: .keyboard)
            ]
        ),
        YapChangelogEntry(
            version: "0.1.88",
            build: 51,
            date: "2026-12-31",
            headline: "Optional TinyASR 75-language on-device CPU speech engine in Settings → Speech Models.",
            highlights: [
                YapChangelogHighlight("TinyASR 75-Language CPU Engine", "Adds an optional on-device TinyASR CPU speech engine (~35 MB per pack) covering 75 languages — including Hindi, Indic, CJK, and Arabic — configurable under Settings → Speech Models in alo.", category: .models),
                YapChangelogHighlight("Fail-Closed Privacy Lock Guard", "TinyASR model downloads and on-device transcription strictly honor alo Privacy Lock and fail closed whenever Privacy Lock is active.", category: .privacy)
            ]
        ),
        YapChangelogEntry(
            version: "0.1.88",
            build: 50,
            date: "2026-12-30",
            headline: "Silky-smooth chat send and receive, plus cleaner dictation guards.",
            highlights: [
                YapChangelogHighlight("Smoother Chat Rendering", "Eliminated frame drops when sending and receiving messages in alo with batched single-hop thread refreshes, coalesced updates, cached rich-text formatting, and lighter bubble and composer updates.", category: .app),
                YapChangelogHighlight("Cleaner Dictation Guards", "Hardened disfluency trimming and protected-token rewrite checks in alo dictation so technical terms, acronyms, and natural phrasing stay intact.", category: .dictation)
            ]
        ),
        YapChangelogEntry(
            version: "0.1.88",
            build: 49,
            date: "2026-12-29",
            headline: "Consistent alo server wording across Linux Compute Server setup and Privacy Lock settings.",
            highlights: [
                YapChangelogHighlight("alo Server Copy Polish", "Updated Linux Compute Server pairing instructions, error messages, and Privacy Lock descriptions to consistently use alo server commands.", category: .app)
            ]
        ),
        YapChangelogEntry(
            version: "0.1.88",
            build: 48,
            date: "2026-12-29",
            headline: "Faster launch and strict storage bounds across the app and alo Keyboard.",
            highlights: [
                YapChangelogHighlight("Bounded Meetings & Safer Launch", "Keeps meetings storage bounded at 500 entries / 16 MB, loads the list off the main thread, and waits for loading to finish before cleanup so meeting audio is never dropped.", category: .meetings),
                YapChangelogHighlight("Protected Keyboard & Shared Storage", "Enforces strict per-file size limits across App Group storage so oversized or damaged files can never crash alo or alo Keyboard, and fails closed into Privacy Lock if settings are unreadable.", category: .privacy)
            ]
        ),
        YapChangelogEntry(
            version: "0.1.88",
            build: 47,
            date: "2026-12-29",
            headline: "Balanced vertical optical alignment for the alo app icon across iPhone and Apple Watch.",
            highlights: [
                YapChangelogHighlight("Balanced alo App Icon", "Refined vertical alignment of the alo wordmark on iPhone, dark and tinted Home Screen modes, and Apple Watch so it sits evenly from afar.", category: .design)
            ]
        ),
        YapChangelogEntry(
            version: "0.1.88",
            build: 46,
            date: "2026-12-28",
            headline: "Leaner Pebble Watch Bluetooth polling and optically centered alo app icons.",
            highlights: [
                YapChangelogHighlight("Smarter Pebble Watch BLE Link", "Cuts background Bluetooth chatter with adaptive signal polling, 30 s status intervals, exponential reconnect backoff, cleaner telemetry logs, and a timeline pin sync race fix — pairing with pebbalo os 0.2.3.", category: .app),
                YapChangelogHighlight("Optically Centered alo Icons", "Refined horizontal and vertical optical alignment of the alo icon across iPhone, dark and tinted Home Screen modes, and Apple Watch.", category: .design)
            ]
        ),
        YapChangelogEntry(
            version: "0.1.88",
            build: 45,
            date: "2026-12-28",
            headline: "Android device support in alo ID & Chats, plus forward-compatible device rosters.",
            highlights: [
                YapChangelogHighlight("Android Devices in alo ID & Chats", "Recognizes Android phones alongside iPhone, iPad, and Mac in alo ID device certificates and Chats rosters so multi-platform accounts sync cleanly.", category: .sync),
                YapChangelogHighlight("Forward-Compatible Device Rosters", "Rosters now safely skip authentic certificates from future device kinds instead of rejecting a person's entire device list.", category: .privacy)
            ]
        ),
        YapChangelogEntry(
            version: "0.1.88",
            build: 44,
            date: "2026-12-28",
            headline: "Full Pebble Companion mini-app inside alo and iPhone + Mac Ambient Mode on your Pebble Timeline.",
            highlights: [
                YapChangelogHighlight("Full Pebble Companion App", "Opening Pebble Watch now launches its own companion experience with a floating glass bar (Watch, Faces, Timeline, Buttons, Settings) exposing Display & Backlight, Quiet Time schedules, Vibration & Sound, Notifications & Media, all 8 Quick Launch buttons, Clock & Units, and watchface launch & reorder over PebbleOS BlobDB.", category: .app),
                YapChangelogHighlight("Phone & Mac Ambient on Pebble Timeline", "Browse iPhone and Mac Ambient Mode moments, meetings, voice notes, marks, and daily recaps directly inside your Pebble's native Timeline app — with per-source toggles, Titles & Times Only mode, live watch-card previews, Ghost Mode respect, and fail-closed Privacy Lock wipe.", category: .capture)
            ]
        ),
        YapChangelogEntry(
            version: "0.1.88",
            build: 43,
            date: "2026-12-28",
            headline: "Pixel-exact Focus Peaking, Zebras, Film preview, and Long Exposure alignment in alo Camera.",
            highlights: [
                YapChangelogHighlight("Focus Peaking & Zebras Alignment", "Fixed the viewfinder scale mismatch so orange Focus Peaking outlines, Zebras, Film looks, and Long Exposure line up pixel-for-pixel with the live preview across all lenses and orientations.", category: .capture),
                YapChangelogHighlight("True Photo Framing & Cooler Viewfinder", "Video stabilization now engages only while recording clips instead of cropping the photo viewfinder while idle, matching still-photo framing and lowering idle camera heat.", category: .capture)
            ]
        ),
        YapChangelogEntry(
            version: "0.1.88",
            build: 42,
            date: "2026-12-27",
            headline: "alo for Apple Watch, 60fps low-power Camera with hardware 5× lens transitions and clean zoom pill insets, Makima local LLM agent, 10 alo keyboard logo themes, whole-word swipe backspace undo, Messages scroll overhaul, Pebble Hero UI, and alo ID.",
            highlights: [
                YapChangelogHighlight("alo for Apple Watch", "Native watchOS companion with voice notes (Parakeet on iPhone), offline Moment Marks, Strike Last 30s, Ask Makima by voice or dictation, 5m/15m Quick Catch-Up, Today's Moments, CoreMotion wrist context, Ghost Mode, and Panic Privacy Lock.", category: .app),
                YapChangelogHighlight("60fps Low-Power Camera & Smooth 5× Ramp", "Replaced the 120 Hz zoom timer with hardware lens ramping, fixed the zoom pill border clearance, isolated high-frequency redraws for lag-free scrolling, and deferred pre-roll JPEG encoding to keep your iPhone cool.", category: .capture),
                YapChangelogHighlight("Keyboard Swipe Undo & 10 alo Logo Themes", "Hitting Backspace after swiping a word now reliably deletes the entire swiped word across apps, plus 10 distinct alo logo themes defaulting to the cobalt-coral Signature gradient.", category: .keyboard),
                YapChangelogHighlight("Makima Agent, Messages Scroll & alo ID", "Multi-step local LLM Makima agent with collapsed sources, rock-solid chat thread scrolling, Pebble Hero UI with telemetry, and user-facing copy updated to alo ID.", category: .design)
            ]
        ),
        YapChangelogEntry(
            version: "0.1.88",
            build: 41,
            date: "2026-12-27",
            headline: "alo Camera Pro Mode, 5 new alo Signature film looks, seamless optical lens transitions, CoreHaptics & 12-state Pure Porcelain shutter, 7 tactile viewfinder gestures, RAM-only Pre-Roll Moment Stack, Keyboard Command Bar, and expanded Pebble Watch controls.",
            highlights: [
                YapChangelogHighlight("alo Camera Pro Mode & Tactile Gestures", "Added Pro Mode (live histogram, AE·L, SS/ISO/WB/MF dock, 180° cinema shutter angle, stereo VU meters), dual-mode Horizon & Flat-Lay crosshairs, horizontal film-roll swipe, center knurled focus ring, left-edge film strength rail, and two-finger Physical Privacy Curtain.", category: .capture),
                YapChangelogHighlight("Perceptual Film Engine & Seamless Lenses", "Upgraded all 9 classic stocks and added 5 alo Signatures (Daylight Paper, Kyoto Mist, Amber Hour, Silver Gelatin, Midnight 500T) with OKLab skin protection, Honest Sensor default ON, and logarithmic seamless optical lens transitions.", category: .capture),
                YapChangelogHighlight("CoreHaptics, Multi-State Shutter & Moment Stack", "13 custom CoreHaptics cues, 12-state Pure Porcelain shutter with flick actions, cyclable Auto Scene Modes, and a fail-closed RAM-only Pre-Roll + Post-Roll Moment Stack that keeps both your click and every sharp take.", category: .design),
                YapChangelogHighlight("Keyboard Command Bar & Pebble Watch Controls", "Customizable alo Keyboard Command Bar plus Pebble Watch renaming, Buzz Watch, Live Activity status, and voice-note/strike controls.", category: .keyboard)
            ]
        ),
        YapChangelogEntry(
            version: "0.1.88",
            build: 40,
            date: "2026-12-27",
            headline: "Cobalt-blue & pearl theme, sealed iPhone → Mac meeting sync with audio, native Assign Speaker sheet, rich Mesh Chat formatting, 12 MP / 4K Camera tuning, and instant UPI QR payments.",
            highlights: [
                YapChangelogHighlight("iPhone → Mac Meeting Sync", "Finalized iPhone meetings—transcripts, speaker labels, notes, moments, and chunked SHA-256-verified audio—sync over sealed PhoneSync to your paired Mac, strictly gated by Privacy Lock and Ghost Mode.", category: .mac),
                YapChangelogHighlight("Assign Speaker Sheet", "Tap any speaker in a meeting transcript to assign You, merge duplicate speakers, pick from People & Voices, or search inline with fail-closed Privacy Lock protection.", category: .ambient),
                YapChangelogHighlight("Camera Tuning & Instant UPI QR", "Sharper 12 MP stills, stabilized 4K clips, faithful color, plus auto-open UPI QR scanning normalized for PhonePe, Paytm, and GPay (with a toggle to disable).", category: .capture),
                YapChangelogHighlight("Rich Mesh Chat & Cobalt-Pearl Theme", "Cobalt-blue and pearl refresh across alo with rich markdown, code blocks, addresses, and file symbols in private encrypted chats.", category: .design)
            ]
        ),
        YapChangelogEntry(
            version: "0.1.88",
            build: 39,
            date: "2026-12-27",
            headline: "Welcome to alo: new brand & refitted icons, Native Watch Manager with Speex voice & signed alo os OTA, Camera V2 & Behind-the-Shot Reels, Cover It video redaction, Lift Anything stickers, Sticky Notes in Spaces, and Ambient Events.",
            highlights: [
                YapChangelogHighlight("Yap is now alo", "Full rebrand to alo across iPhone, Keyboard, Live Activity, Share Extension, and Mac with refitted Light, Dark, and Tinted icons — keeping all your existing data, pairings, and settings intact.", category: .design),
                YapChangelogHighlight("Native alo Watch Manager", "Direct Bluetooth connection for Pebble with alo os, Ed25519-signed 1-tap firmware updates, X25519 encryption, built-in Speex watch dictation, and opt-in Listen With the Watch ambient capture.", category: .mac),
                YapChangelogHighlight("Camera V2, Cover It & Lift Anything", "Automatic camera session grouping with Behind-the-Shot Reels, tracked opaque Cover It video redaction with fail-closed blackout, and single-tap Lift Anything cutouts straight to alo Keyboard.", category: .capture),
                YapChangelogHighlight("Ambient Events & Sub-Second Name Callouts", "Write plain-English rules for people, topics, or custom recorded sounds, plus sub-second live alerts when someone calls your name.", category: .ambient),
                YapChangelogHighlight("Notes That Stick to Things in Spaces", "Pin notes directly to objects in your Spaces so they recognize and follow the things you care about.", category: .design)
            ]
        ),
        YapChangelogEntry(
            version: "0.1.88",
            build: 38,
            date: "2026-12-26",
            headline: "Near-instant Parakeet pause-time dictation, Pebble Round 2 & Time 2 3-tap pairing, Keyboard Private Mode, Snap Creative Kit, calmer Ambient timelines, and upgraded Spaces 3DGS refinement.",
            highlights: [
                YapChangelogHighlight("Parakeet Pause-Time Speedup", "Speculatively reads completed speech during natural pauses so stopping dictation pastes almost instantly, with zero dropped endings and strict fail-closed Privacy Lock checks.", category: .dictation),
                YapChangelogHighlight("Pebble Round 2 & Time 2 Companion", "3-tap iPhone pairing with your Mac bridge, alo Ink watchface, offline marks, Strike That, and The Ask — strictly honoring Privacy Lock and Ghost Mode.", category: .mac),
                YapChangelogHighlight("Keyboard Private Mode & Typing Intelligence", "Fail-closed Private Mode for the iOS Keyboard alongside upgraded on-device typing intelligence and personal learning controls.", category: .keyboard),
                YapChangelogHighlight("Spaces 3DGS Photorealism & Hardening", "Upgraded Mac Metal 3DGS refinement with ARKit frame anchoring, synchronized Privacy Lock gating, and tighter 60-second budgeting.", category: .compute),
                YapChangelogHighlight("Calmer Ambient & Snap Sharing", "Collapsed Ambient activity blocks by default, added Snap Creative Kit sharing from Camera Studio, and hardened dictation restart formatting.", category: .ambient)
            ]
        ),
        YapChangelogEntry(
            version: "0.1.88",
            build: 37,
            date: "2026-12-26",
            headline: "Minimal expandable Camera Studio with 9 built-in film stocks & Camera Kits, upgraded iOS Keyboard with horizontal emoji picker, saved stickers & faster taps, 5 new sound packs, and instant Space recognition.",
            highlights: [
                YapChangelogHighlight("Camera Studio & Film Kits", "Minimal default top bar expanding into a Camera Studio drawer with 9 built-in 3D-LUT film stocks, .cube LUTs, crimson highlight halation, Push/Pull, 3:2 framing, 35mm/120/Quartz Date rebates, 6 one-tap Camera Kits, viewfinder EV drag, live histogram, and Zero-SDK Quick-Snap sharing.", category: .capture),
                YapChangelogHighlight("Horizontal Emoji Picker & Saved Stickers", "Native 4-row horizontal Emoji picker with sticky headers, inline recent stickers, and a saved iOS Stickers / Memoji / Genmoji importer in Settings, strictly fail-closed under Privacy Lock.", category: .keyboard),
                YapChangelogHighlight("Selected-Word Suggestions & Faster Key Taps", "In-place replacement suggestions for selected words with a collapsible Edit toggle, predictive adaptive hitboxes, lift-peel protection, improved two-thumb rollover, and lower typing latency.", category: .keyboard),
                YapChangelogHighlight("Five New Sound Packs", "Added Pencil, Droplet, Singing Bowl, Split-Flap, and Pixel sound packs with matched iOS/macOS synthesis, dedicated keyboard key cues, and custom haptics.", category: .design),
                YapChangelogHighlight("Instant Space Recognition", "Frame-1 Apple Vision fingerprints and HMAC place presence recognize your saved Spaces near-instantly on launch.", category: .design)
            ]
        ),
        YapChangelogEntry(
            version: "0.1.88",
            build: 36,
            date: "2026-12-26",
            headline: "Meet Makima (formerly Lyla): rebuilt with a multi-step 11-tool journal agent, encrypted Mesh chat recall, Grounding v2 citations, and \"Hey Makima\" wake phrase.",
            highlights: [
                YapChangelogHighlight("Meet Makima", "Renamed Lyla to Makima everywhere across iOS, macOS, and CLI with the new \"Hey Makima\" wake phrase and @makima chat trigger.", category: .design),
                YapChangelogHighlight("Multi-Step 11-Tool Journal Agent", "Makima now queries days, full-text search, meetings, ambient speech, people, open loops, notes, photo OCR, dictations, and encrypted Mesh chats across multiple tool rounds for sharper, answer-first recall.", category: .compute),
                YapChangelogHighlight("Grounding v2 & Strict Privacy", "Validated citations keep derived dates and numbers intact, disambiguate people sharing a first name, refuse sealed meetings without guessing, and fail closed under Privacy Lock.", category: .privacy),
                YapChangelogHighlight("Adaptive 3DGS Splat Refinement", "Replaced uniform LiDAR splat radii with 6-NN per-splat adaptive sizing, 1.4 cm capture voxels, and floater pruning so distant-wall scanline grids disappear on both new and existing Spaces.", category: .design)
            ]
        ),
        YapChangelogEntry(
            version: "0.1.88",
            build: 35,
            date: "2026-12-25",
            headline: "Fixed false-positive Privacy Lock when opening Spaces and eliminated distant-wall scanlines in 3D Gaussian Splat Plan Mode.",
            highlights: [
                YapChangelogHighlight("Spaces Privacy Lock Fix", "Opening the Spaces tab no longer shows a false Privacy Lock warning when Privacy Lock is disabled.", category: .privacy),
                YapChangelogHighlight("Cleaner Distant Walls in 3DGS", "Smoothed distant-wall splat coverage to eliminate scanline banding in Plan Mode.", category: .design)
            ]
        ),
        YapChangelogEntry(
            version: "0.1.88",
            build: 34,
            date: "2026-12-25",
            headline: "Export Spaces 3D models as standard .ply Gaussian splats or raw RGB-D .yapscan capture bundles.",
            highlights: [
                YapChangelogHighlight("Spaces .ply & .yapscan Export", "Export any scanned Space as a standard .ply Gaussian splat or raw RGB-D .yapscan capture bundle directly from Spaces.", category: .capture)
            ]
        ),
        YapChangelogEntry(
            version: "0.1.88",
            build: 33,
            date: "2026-12-25",
            headline: "Sharper Spaces 3DGS captures with adaptive coarsening, confidence filtering, and Plan Mode dollhouse cutaway.",
            highlights: [
                YapChangelogHighlight("Plan Mode Dollhouse Cutaway & Quality", "Added adaptive coarsening, LiDAR confidence filtering, and a clean dollhouse cutaway view in Spaces Plan Mode.", category: .design)
            ]
        ),
        YapChangelogEntry(
            version: "0.1.88",
            build: 32,
            date: "2026-12-25",
            headline: "Pure Metal 3D Gaussian Splat renderer for Spaces Plan Mode with on-device LiDAR capture and .ply import.",
            highlights: [
                YapChangelogHighlight("Metal 3DGS Spaces Plan Mode", "Render Spaces in full 3D Gaussian Splats (SH0–SH3) with on-device LiDAR capture and standard .ply import.", category: .design)
            ]
        ),
        YapChangelogEntry(
            version: "0.1.88",
            build: 31,
            date: "2026-12-25",
            headline: "Edge-to-edge Spaces AR with single-row headers and live zoom, private @lyla in any chat or group, on-device Lyla photo search, and always-public Everyone nearby discovery by default.",
            highlights: [
                YapChangelogHighlight("Edge-to-Edge Spaces AR & Single-Row Camera Headers", "Spaces AR now fills the entire screen edge to edge with a single-row Space & Dimension dropdown header, clean round bottom bar buttons, and a single Spaces button inside Yap Camera.", category: .design),
                YapChangelogHighlight("Live Zoom in Spaces AR & Room Scanner", "Pinch or tap zoom pills up to 5× in Spaces AR and 3× while scanning a room, resetting cleanly on close and respecting Privacy Lock.", category: .capture),
                YapChangelogHighlight("Private @lyla in Any Chat or Group", "Type @lyla inside any 1:1 or group chat to ask only your own local Lyla privately, then optionally send or edit the answer into the chat.", category: .compute),
                YapChangelogHighlight("Lyla On-Device Image Search", "Pick a photo in Lyla chat to search your Yap journal by on-device text and visual details, strictly fail-closed under Privacy Lock.", category: .capture),
                YapChangelogHighlight("Everyone Nearby Discovery by Default", "Who Can Find You now defaults to always-on Everyone with no 10-minute timeout and zero extra battery overhead, with Contacts Only and Ghost Mode still one tap away.", category: .sync)
            ]
        ),
        YapChangelogEntry(
            version: "0.1.88",
            build: 30,
            date: "2026-12-25",
            headline: "Rock-solid chat scroll-to-bottom button, crystal-clear translucent iOS 26 chat blur, and easy Lyla chat history clearing from the header menu, More menu, and Chats swipe.",
            highlights: [
                YapChangelogHighlight("Reliable Scroll-to-Bottom in Chats", "Moved the floating scroll-to-bottom pill above the composer with full-pill hit testing and iOS 18+ scroll geometry tracking so it always jumps cleanly to the latest message and dismisses on arrival.", category: .design),
                YapChangelogHighlight("Translucent Chat Header & Input Blur", "Removed the heavy opaque veil on iOS 26 so messages glide softly blurred directly behind the floating glass header and composer bar like iOS Messages.", category: .design),
                YapChangelogHighlight("Clear Lyla Chat History", "Added Clear Chat History to the Lyla header menu, swipe-to-clear on Lyla in Chats, and a crisp centered confirmation alert with Cancel.", category: .capture)
            ]
        ),
        YapChangelogEntry(
            version: "0.1.88",
            build: 29,
            date: "2026-12-25",
            headline: "Faster Spaces room detection with a compact finder viewfinder, a full Pin Studio with post-placement editing for every pin type, iOS Messages-style blurred chat chrome, and iOS 26 swipe and alert fixes.",
            highlights: [
                YapChangelogHighlight("Reliable Room Detection & Compact Finder", "Fixed Spaces AR relocalization stalls, upgraded room map capture during scanning, and replaced the full-screen searching camera with a compact finder card offering Open 3D Plan and Use Here.", category: .capture),
                YapChangelogHighlight("Full Pin Studio & Post-Placement Editing", "Customize Notes (paper, font, layout, shape, size, accent), 3D Stickers (shape, color, finish), Photos & Videos (frames & Polaroid captions), and Cut-Out outlines before placing — and edit everything anytime later.", category: .capture),
                YapChangelogHighlight("Blurred Chat Header & Input", "Messages now scroll visibly blurred behind both the chat header and bottom input bar.", category: .design),
                YapChangelogHighlight("iOS 26 Swipe & Delete Polish", "Fixed white swipe-to-delete circles in dark mode and replaced misplaced Space removal popovers with centered alerts.", category: .design)
            ]
        ),
        YapChangelogEntry(
            version: "0.1.88",
            build: 28,
            date: "2026-12-25",
            headline: "Camera-first Spaces with direct AR pin placement and dragging, a Space & Dimension picker right inside Yap Camera, RoomPlan + LiDAR cluttered table fusion, and sharper Lyla Chat grounding.",
            highlights: [
                YapChangelogHighlight("Camera-First Spaces", "Opening Spaces now jumps straight into your active room and last Dimension in live AR with a one-tap room switcher and inline Dimension strip.", category: .capture),
                YapChangelogHighlight("Visual AR Pin Placement & Dragging", "Add a pin right from the camera view, preview where it lands in 3D, place it on any table or wall, and drag pins around directly.", category: .capture),
                YapChangelogHighlight("Yap Camera Dimension Picker", "Switch Spaces and Dimensions straight from Yap Camera when capturing in a room, hidden automatically under Privacy Lock.", category: .capture),
                YapChangelogHighlight("Hybrid LiDAR Table Scanning", "Fuses RoomPlan with LiDAR depth and mesh planes so cluttered desks, worktables, and kitchen counters scan cleanly without phantom sofa or floor planes.", category: .compute),
                YapChangelogHighlight("Lyla Chat Grounding Fixes", "Sharper natural-language query extraction, cleaner citation-backed answers for everyday journal questions, and stricter output cleanup.", category: .compute)
            ]
        ),
        YapChangelogEntry(
            version: "0.1.88",
            build: 27,
            date: "2026-12-25",
            headline: "Lyla Chat Engine v2 with live replies and compute priority, Table folded into Meetings as With Contacts, Apple Messages–style Chats, Contacts Hub & My Card, Spaces RoomPlan furniture scanner, and Locked Camera reliability fixes.",
            highlights: [
                YapChangelogHighlight("Lyla Chat Engine v2", "Watch Lyla write answers live with Stop always beside Send, ask follow-ups with grounded citations, confirm before running Shortcuts, and pick who answers under strict Privacy Lock.", category: .compute),
                YapChangelogHighlight("Meetings With Contacts", "Table now lives in Meetings as With Contacts with a circular seat layout, single-mic arbitration, accurate end-sheet sharing, and immediate Ghost Mode and Privacy Lock chime cancellation.", category: .sync),
                YapChangelogHighlight("Native Chats & Attachments", "Crisp vector delivery ticks, tighter message bubbles, cleaner chat-list dividers, and a native plus menu for photos, camera, moments, and files.", category: .sync),
                YapChangelogHighlight("Contacts Hub, My Card & Avatars", "Real profile avatars across tabs, redesigned Contacts and My Card setup, and tap-confirmed sealed voice-link sync.", category: .privacy),
                YapChangelogHighlight("Spaces RoomPlan Scanner & AR Fix", "Scan rooms and furniture directly into encrypted 3D Spaces with the blank AR camera fixed and clean background teardown.", category: .capture),
                YapChangelogHighlight("Locked Camera Reliability", "Eliminates blank black launches when capturing from a locked iPhone with explicit privacy-lock states.", category: .capture)
            ]
        ),
        YapChangelogEntry(
            version: "0.1.88",
            build: 26,
            date: "2026-12-24",
            headline: "Spaces, Dimensions & Table Session, Offline Group Chats & No Screenshots, Lyla Chat in Chats, Visual Suite Day Cards (Glimpse, Postcard, Day Sheet, Day Chord), Meeting Audio Playback with Speaker Tracks, and Heritage & Reel Camera Themes.",
            highlights: [
                YapChangelogHighlight("Spaces, Dimensions & Table Session", "Capture encrypted 3D Spaces, pin notes, audio, and photos across Personal and Group Dimensions, and gather around a live Table Session with instant Ghost Mode retraction.", category: .sync),
                YapChangelogHighlight("Offline Group Chats, No Screenshots & Chunked Files", "Chat in peer-to-peer encrypted offline groups, protect threads with No Screenshots shields, transfer large files in 1 MB encrypted chunks, and send camera shots or full meetings straight into chat.", category: .privacy),
                YapChangelogHighlight("Lyla Chat Inside Chats", "Ask Lyla grounded questions over your meetings and Ambient timeline right at the top of Chats, with jump-to-moment citations and sealed Mac compute fallback.", category: .compute),
                YapChangelogHighlight("Glimpse, Postcard, Day Sheet & Day Chord", "Turn each day into tactile editorial cards — Glimpses, two-sided stamped Postcards, Day Sheets, and Day Chords — strictly respecting Privacy Lock.", category: .ambient),
                YapChangelogHighlight("Meeting Audio Playback & Speaker Tracks", "Listen to Mac meetings on iPhone over encrypted local audio with per-speaker tracks and clean playback handoff.", category: .ambient),
                YapChangelogHighlight("Heritage & Reel Camera Themes", "Two new camera themes bringing classic film-inspired chrome and shutter feel to Yap Camera.", category: .capture)
            ]
        ),
        YapChangelogEntry(
            version: "0.1.88",
            build: 25,
            date: "2026-12-24",
            headline: "Offline Encrypted Chats (voice notes, photos & moments), Automatic Yapper ID & Profile Photo Sync, Yap Server Linux Compute Nodes & Privacy Lock Detail Config, Ambient Editorial Redesign, Camera Optics Pack B & 60fps Viewfinder, Theme-Matched Locked Camera, and Dictation Bar & Next-Message Prediction.",
            highlights: [
                YapChangelogHighlight("Offline Chats, Voice Notes, Photos & Moments", "Send encrypted 1:1 messages, AAC voice notes, EXIF-stripped photos, and Ambient moments nearby over local links with fail-closed Privacy Lock and Ghost Mode silence.", category: .sync),
                YapChangelogHighlight("Automatic Yapper ID, Contacts & Profile Photo Sync", "Your Yapper ID, contacts, and EXIF-stripped profile photo stay automatically synced across your paired Mac and iPhone over sealed local handoff.", category: .privacy),
                YapChangelogHighlight("Yap Server Linux Compute Nodes & Privacy Lock Detail", "Pair self-hosted Linux GPU/CPU compute servers by QR over end-to-end encrypted sessions, and review granular Allow While Locked controls (strictly off by default).", category: .compute),
                YapChangelogHighlight("Ambient Timeline Editorial Redesign", "A calmer editorial day header, week strip, and moment cards with fail-closed Privacy Lock day filtering.", category: .ambient),
                YapChangelogHighlight("Camera Optics Pack B, 60fps Viewfinder & Theme-Matched Locked Camera", "Adds Long Exposure, Manual Focus with peaking, exposure zebras, a 3× loupe, smoother 60fps viewfinder rendering, a live theme picker, and theme-matched locked capture.", category: .capture),
                YapChangelogHighlight("Dictation Bar Redesign, Scratchpad Drafts & Next-Message Prediction", "Capture quick local drafts from the redesigned Dictate bar and get post-send next-message suggestions in Yap Keyboard without ever touching sensitive fields.", category: .keyboard)
            ]
        ),
        YapChangelogEntry(
            version: "0.1.87",
            build: 24,
            date: "2026-12-24",
            headline: "Ghost Mode live Bluetooth radio, Control Center toggle & Ambient pause states, plus the encrypted offline chat core foundation.",
            highlights: [
                YapChangelogHighlight("Ghost Mode Bluetooth Radio & Controls", "Broadcasts anonymous zero-identity Ghost Mode tokens over Bluetooth, pauses nearby Ambient Listening cleanly with clear status pills, and adds a live Control Center switch.", category: .privacy),
                YapChangelogHighlight("Fail-Closed Bluetooth & Privacy Lock Parity", "Stops advertising and clears pending frames immediately on Privacy Lock or Bluetooth off, with clean background state restoration.", category: .ambient),
                YapChangelogHighlight("Offline E2EE Chat Core Foundation", "Ships the local-first encrypted peer-to-peer chat protocol core, Double Ratchet sessions, and sealed local storage behind a rehearsal gate ahead of Chats.", category: .sync)
            ]
        ),
        YapChangelogEntry(
            version: "0.1.87",
            build: 23,
            date: "2026-12-23",
            headline: "Global & All-Days Ambient Search, 20 Keyboard Themes with Glide Trails & Per-Button Function Keys, Native iOS 26 Gallery & Media Viewer, Ghost Mode Foundation, and Spotlight & Deep-Link Wiring.",
            highlights: [
                YapChangelogHighlight("Global & All-Days Ambient Search", "Search every day of Ambient Listening, meetings, photos, and notes in milliseconds with on-device FTS5 indexing and strict fail-closed Privacy Lock enforcement.", category: .ambient),
                YapChangelogHighlight("20 Keyboard Themes, Glide Trails & Function Keys", "Pick from twenty curated keyboard themes, eight glide trail styles across eight colors, and per-button styling for Space, Delete, and Return.", category: .keyboard),
                YapChangelogHighlight("Native iOS 26 Gallery & Media Viewer", "Browse an All Photos grid and swipe through a smooth native zoomable photo and clip viewer with integrated sticker lifting and instant Privacy Lock hiding.", category: .capture),
                YapChangelogHighlight("Ghost Mode Foundation", "Adds the anonymous local-first Ghost Mode protocol foundation with rotating zero-identity frames and settle-window privacy protection.", category: .privacy),
                YapChangelogHighlight("Spotlight, Deep Links & Sync History Refresh", "Find your meetings, marks, and whiteboards in Search when unlocked, jump straight to exact timestamps via links, and see Sync History refresh automatically on unlock.", category: .meetings)
            ]
        ),
        YapChangelogEntry(
            version: "0.1.87",
            build: 22,
            date: "2026-12-23",
            headline: "Yapper ID v1 Foundation with per-device keys, Top 5 Apple SDK Quick Wins (Nod to Keep, Keeper & Smudge Hint, Cut & Keep Stickers, Shelf Tags, Ask the Tape), and 60-minute Mac Voice Clean-Up with dual-attached photo privacy.",
            highlights: [
                YapChangelogHighlight("Yapper ID v1 Foundation", "Cryptographic per-device identity, printable Recovery Kits, sealed local Mac-iPhone handoff, and verified contact cards — 100% local-first and fail-closed under Privacy Lock.", category: .privacy),
                YapChangelogHighlight("Ask the Tape & Shelf Tags", "Ask on-device Apple Intelligence questions across your transcripts with jump-to-line playback citations, and browse meetings automatically organized with local Shelf Tags.", category: .meetings),
                YapChangelogHighlight("Nod to Keep, Photo Keeper & Cut & Keep Stickers", "Confirm Ambient moments hands-free with AirPods head gestures, get on-device Vision cover suggestions and lens smudge hints, and lift subject stickers directly into Yap Keyboard.", category: .capture),
                YapChangelogHighlight("60-Minute Mac Voice Clean-Up & Stateless Compute", "Clean up voices on your paired Mac for meetings up to 60 minutes with automatic hang-up cancellation, stateless compute even when your Mac vault is locked, and strict dual-attached photo privacy.", category: .compute)
            ]
        ),
        YapChangelogEntry(
            version: "0.1.87",
            build: 21,
            date: "2026-12-23",
            headline: "Seamless Mac-to-iPhone People & Voiceprint sync, spacious 4-row Emoji Picker with sharp iOS 26 search, Camera Optics & .cube Film Recipes, Catch-Up on Apple Intelligence, Silent & Fast Typing, and up to 200 synced Mac meetings.",
            highlights: [
                YapChangelogHighlight("Seamless People & Voiceprint Sync", "Your Mac Voice ID (“You”) and named speakers now sync automatically over end-to-end encrypted local sync with fail-closed Privacy Lock enforcement.", category: .sync),
                YapChangelogHighlight("Spacious 4-Row Emoji Picker & Crisp Search", "Four full rows of emoji (9 across) with whole-row scroll snap, cleaner two-bar layout, and sharp unblurred iOS 26 emoji search results.", category: .keyboard),
                YapChangelogHighlight("Camera Optics & .cube Film Recipes", "Shoot with Natural optics, import custom .cube 3D LUT film recipes with live Metal viewfinder preview, and frame in 4:3, 16:9, 1:1, or 65:24.", category: .capture),
                YapChangelogHighlight("Catch-Up on Apple Intelligence & Silent Typing", "Default on-device Apple Intelligence Catch-Up that strictly excludes forgotten or muted audio, plus integrated Silent & Fast Typing and lower dictation latency.", category: .ambient),
                YapChangelogHighlight("Up to 200 Synced Mac Meetings", "Pull down directly on the Meetings tab to refresh up to 200 synced meetings from your paired Mac.", category: .meetings)
            ]
        ),
        YapChangelogEntry(
            version: "0.1.87",
            build: 20,
            date: "2026-12-23",
            headline: "Camera Themes, Live QR & UPI Launcher, Day Look 33³ LUTs, iOS Share Extension, People & Voices Hub, Ambient Trace, In-Keyboard Note Card, Custom Keyboard Haptics, and Sync Version Gate with Remote Mac Updates.",
            highlights: [
                YapChangelogHighlight("Yap Camera Themes", "Switch between Plate, Light Meter, Grid, Glass, and Data Back camera decks with an interactive Theme Selector and fail-closed Privacy Lock protection.", category: .capture),
                YapChangelogHighlight("Live QR Scanner & Fast UPI Launcher", "Instant in-viewfinder QR code detection with one-tap native app opening and configurable default UPI payment app launching, strictly paused under Privacy Lock.", category: .capture),
                YapChangelogHighlight("Day Look, Room Look & Original Peek", "Apply 33³ color LUTs across captured moments, peek at the original with a hold, and automatically disable looks on scanned documents.", category: .capture),
                YapChangelogHighlight("Share Extension & Gallery Upload", "Send photos and snippets straight into Yap from the iOS Share Sheet or pick existing gallery photos into your timeline.", category: .capture),
                YapChangelogHighlight("People & Voices Hub & Sync History", "Organize recognized speakers with Quick Sort, inspect encrypted Sync History with revert protection, and verify peer compatibility with automatic version gating and one-tap Remote Mac Updates.", category: .sync),
                YapChangelogHighlight("Ambient Trace, Note Card & Keyboard Haptics", "Opt into private local place context for your day, jot quick notes straight from the keyboard Note Card, and feel crisp custom keyboard haptics.", category: .keyboard)
            ]
        ),
        YapChangelogEntry(
            version: "0.1.87",
            build: 19,
            date: "2026-12-23",
            headline: "Best-in-class emoji picker with an always-on Recent tab, Mobile Vibes 2.0 with synced desktop cover art, Yap Notes with checklists, speed-adaptive swipe delete, and opt-in Raise-to-Talk.",
            highlights: [
                YapChangelogHighlight("Best-in-Class Emoji Picker", "Opens straight to an always-visible Recent tab blending pinned, recent, and most-used emoji with zero mid-tap jumping, continuous multi-section scrolling with category drag-scrub, ~300 everyday search aliases, per-emoji skin tone memory, and an anchored long-press tone and pin popover.", category: .keyboard),
                YapChangelogHighlight("Mobile Vibes 2.0 and Cover Art Parity", "A calmer editorial redesign for Vibes on iPhone with end-to-end encrypted cover art synced from your desktop and strict ETag verification under Privacy Lock.", category: .vibes),
                YapChangelogHighlight("Yap Notes", "Capture, dictate, and check off quick notes right inside Yap with clean live editing and full Privacy Lock support.", category: .app),
                YapChangelogHighlight("Speed-Adaptive Delete Scrub, Emoji Ribbon and Morphing Guess", "Swipe left on Delete to sweep whole words fast or slow down to single letters, pick favourite emoji from a thumb-reach ribbon, watch the main prediction morph smoothly, and enjoy a full-size spacebar in Instagram and social comment fields with a compact @ key (hold for #).", category: .keyboard),
                YapChangelogHighlight("Raise-to-Talk and Flip-to-Pause Ambient", "Opt in under Settings to raise your iPhone to speak or flip it face-down to pause Ambient listening quietly.", category: .dictation)
            ]
        ),
        YapChangelogEntry(
            version: "0.1.87",
            build: 18,
            date: "2026-12-23",
            headline: "Two-surface Snap and Scan camera with full-bleed Live Text viewer, 100% offline bilingual subtitles and translation, zero-download semantic search, and AirPods stem pinch with live mic switching.",
            highlights: [
                YapChangelogHighlight("Snap and Scan Camera with Live Text Viewer", "Switch cleanly between Snap and Scan to capture documents or whiteboards straight to the keyboard Incoming Chip, and inspect synced photos in a full-bleed Live Text viewer with non-destructive redaction and per-item lock.", category: .capture),
                YapChangelogHighlight("100% Offline Bilingual Subtitles and Translation", "See live translated subtitles beneath Ambient and meeting turns and translate keyboard drafts offline using Apple’s on-device language packs, always respecting Privacy Lock.", category: .ambient),
                YapChangelogHighlight("Zero-Download Local Semantic Search", "Search Meetings and Ambient by idea as well as exact words, with a Related section below keyword hits computed strictly in memory on this iPhone.", category: .meetings),
                YapChangelogHighlight("AirPods Stem Pinch and Live Mic Picker", "Opt in to AirPods stem pinch controls for mute and moment marking, and switch live microphones mid-session directly from the recorder deck.", category: .meetings)
            ]
        ),
        YapChangelogEntry(
            version: "0.1.87",
            build: 17,
            date: "2026-12-23",
            headline: "Live Ink dictation with tactile CoreHaptics, zero-banner Incoming Chips, silent field-aware vocabulary, and direct zero-Wi-Fi Mac proximity sync.",
            highlights: [
                YapChangelogHighlight("Live Ink and Tactile Haptics", "Dictated words land smoothly as live marked text with three subtle CoreHaptics tactile patterns and strict field-fingerprint safety so nothing lands in passwords or switched fields.", category: .keyboard),
                YapChangelogHighlight("Zero-Permission Incoming Chip", "Insert recent clipboard copies, desktop drafts, and in-app captures with one tap from the keyboard bar without triggering repeated iOS permission banners, always gated behind Privacy Lock.", category: .keyboard),
                YapChangelogHighlight("Silent Field-Aware Lexicon", "Yap Keyboard quietly adapts predictions to the kind of field you are typing in—ordinary messages, emails, or notes—without ever learning from sensitive fields.", category: .keyboard),
                YapChangelogHighlight("Zero-Wi-Fi Mac Proximity Sync", "Pair and sync directly with your nearby Mac over Apple peer-to-peer Wi-Fi even on airplane or guest networks, secured with mutual-auth match codes and Keychain-pinned end-to-end encryption.", category: .sync)
            ]
        ),
        YapChangelogEntry(
            version: "0.1.87",
            build: 16,
            date: "2026-12-23",
            headline: "Hold-Space precision cursor canvas with four drag styles, a redesigned mobile Ambient console and journal, experimental silent lip-reading, and cleaner keyboard ergonomics.",
            highlights: [
                YapChangelogHighlight("Hold-Space Canvas and Drag Animations", "Hold Space to enter a precision cursor canvas with Loupe Lens, three speed Gears, Fault Lines that snap straight to doubtful words, and Grip editing, paired with Spool, Rule, Frost, and Beads drag styles in Keyboard Studio.", category: .keyboard),
                YapChangelogHighlight("Redesigned Mobile Ambient Mode", "Ambient now splits cleanly into a compact live Console, a scannable Journal with day switching, and a thumb-reach hardware dock across all three deck housings.", category: .ambient),
                YapChangelogHighlight("Experimental Silent Lip-Reading", "Try silent phrase recognition with an ARKit TrueDepth and Vision dual-engine benchmark, quick calibration, and direct delivery back to Yap Keyboard.", category: .dictation),
                YapChangelogHighlight("Keyboard Polish and Memory Hardening", "Toggle the Emoji and Drawers key in Keyboard Studio, keep crisp unblurred top-row controls and cleaner Sentence Mode pills, avoid unwanted all-caps everyday glide words, and run lighter in the keyboard extension.", category: .keyboard)
            ]
        ),
        YapChangelogEntry(
            version: "0.1.87",
            build: 15,
            date: "2026-12-22",
            headline: "Yap Keyboard finishes whole sentences, suggests the next word right after a swipe, opens alternates on every letter, and lets you set how fast swipe delete goes.",
            highlights: [
                YapChangelogHighlight("Full-Sentence Prediction", "Swipe sideways across the suggestion bar to switch from words to whole sentences, drawn from what you have written before and, if you allow it, your unlocked Ambient moments. Everything stays on this iPhone, and Privacy Lock turns it off.", category: .keyboard),
                YapChangelogHighlight("Next Words Right After a Swipe", "The bar moves on to the next word as soon as you lift, and a tap adds the space for you. Tap Delete once to take the word back and pick another reading. Everyday words no longer pick up a capital from a contact’s name.", category: .keyboard),
                YapChangelogHighlight("Alternates on Every Letter", "Hold any letter for its accents, number or symbol. The row now opens on time even when your thumb rolls a little on the key.", category: .keyboard),
                YapChangelogHighlight("Delete Swipe Sensitivity", "Set how far you pull left from Delete for each word, from gentle to fast, in Settings under Keyboard.", category: .keyboard),
                YapChangelogHighlight("A Learning Indicator That Explains Itself", "The green dot above the keys is now a small brain that says whether Yap is learning in this kind of field, with one tap to pause it or hide it.", category: .privacy)
            ]
        ),
        YapChangelogEntry(
            version: "0.1.87",
            build: 14,
            date: "2026-12-22",
            headline: "Native Keyboard is now the default, alongside Keyboard Studio, Reed one-row compact mode, minimal swipe trails, Blank Canvas backdrops, and Shortcuts keyboard profiles.",
            highlights: [
                YapChangelogHighlight("Native Keyboard by Default", "Native Keyboard graduates out of beta as the default keyboard mode, while Voice-Only remains one tap away in Settings.", category: .keyboard),
                YapChangelogHighlight("Keyboard Studio and Alternate Layouts", "Customize keycap craft, patina wear, Colemak-DH, Dvorak, Workman, AZERTY, QWERTZ, Ortholinear, Thumb Arc calibration, programmer rows, modular command bar, gestures, and procedural switch voices with a live preview.", category: .design),
                YapChangelogHighlight("Reed One-Row Mode", "Pull down on the command bar to fold the full deck into Reed, a compact one-row strip with predictive tap decoding, flick gestures, precision loupe, and automatic expansion in password and URL fields.", category: .keyboard),
                YapChangelogHighlight("Minimal Trails, Phantom Parity and Blank Canvas", "Five subtle swipe trails, full Glass Blank utility-key parity on Phantom, and six Blank Canvas backdrops.", category: .design),
                YapChangelogHighlight("Shortcuts and Focus Keyboard Profiles", "Switch or reset your keyboard profile automatically from Shortcuts or Focus filters.", category: .shortcuts)
            ]
        ),
        YapChangelogEntry(
            version: "0.1.87",
            build: 13,
            date: "2026-12-22",
            headline: "Keyboard drawers, searchable Settings, more sound packs, a brief before each meeting, and closer teamwork with your Mac.",
            highlights: [
                YapChangelogHighlight("Keyboard Drawers", "Yap Keyboard adds drawers for extra tools, smoother swipe trails, more consistent haptics, and a chip that continues a draft from your Mac.", category: .keyboard),
                YapChangelogHighlight("Settings Search and Presets", "Search Settings to find any switch, start from a keyboard preset, and preview every sound pack in one place. Choosing a hardware deck brings its matching sounds and keyboard theme.", category: .design),
                YapChangelogHighlight("Stronger Privacy Lock", "Settings, widget artwork, photos and playback are stored more safely, and anything Yap cannot confirm is unlocked stays hidden.", category: .privacy),
                YapChangelogHighlight("More for Meetings", "Read a short brief before a meeting, knock to mark a moment, lift the iPhone to your ear to hear a turn, split a receipt by voice, and get your last meeting’s summary from Shortcuts.", category: .mac)
            ]
        ),
        YapChangelogEntry(
            version: "0.1.87",
            build: 12,
            date: "2026-12-21",
            headline: "Meetings tab first with a tactile Recorder Deck, paired Mac control from the Ambient deck, Glass Blank keyboard with dock blending, 7 synthesized sound packs, and faster dictation over Mac sync.",
            highlights: [
                YapChangelogHighlight(
                    "Meetings First and Hardware Recorder Deck",
                    "Meetings now opens first in the tab bar alongside a compact hardware Recorder Deck for starting, pausing and tagging live sessions with a single tap.",
                    category: .meetings
                ),
                YapChangelogHighlight(
                    "Paired Mac Control From Ambient",
                    "Pick your paired Mac right in the Ambient deck to start or stop Ambient listening remotely, with smooth day scrolling and instant Privacy Lock redaction across devices.",
                    category: .mac
                ),
                YapChangelogHighlight(
                    "Glass Blank Keyboard and Dock Blending",
                    "Native Keyboard adds a minimal Blank Glass theme plus Blend with Bottom Dock so keys float cleanly over the system bottom bar.",
                    category: .keyboard
                ),
                YapChangelogHighlight(
                    "Seven Synthesized Sound Packs",
                    "Choose from seven procedural sound packs across dictation, meetings and Ambient, with tactile feedback synthesized on the device.",
                    category: .design
                ),
                YapChangelogHighlight(
                    "Faster, Cleaner Mac-Assisted Dictation",
                    "Chunk ordering, open-ended phrasing and traffic-noise detection are tightened so dictated sentences finish faster with fewer dropped words.",
                    category: .compute
                )
            ]
        ),
        YapChangelogEntry(
            version: "0.1.87",
            build: 11,
            date: "2026-12-21",
            headline: "Hardware decks across Camera, Ambient and Meetings, video capture with a rotary lens dial, meeting audio kept by default for platter playback, and a faster, swipeable Yap Keyboard.",
            highlights: [
                YapChangelogHighlight(
                    "Hardware Decks in Three Styles",
                    "Camera, Ambient, Live Meeting and Playback now share a tactile hardware deck. Monolith Disc is the default, and Settings → Appearance switches live between Monolith Disc, TE Composer and Alabaster.",
                    category: .design
                ),
                YapChangelogHighlight(
                    "Meeting Audio Kept by Default",
                    "New meetings now keep their audio on this iPhone by default so the playback platter scrubs straight through the recording. You can turn Keep Meeting Audio off at any time in Settings → Ambient & Meetings; older meetings scrub their transcript as before, and Privacy Lock stops and hides playback immediately.",
                    category: .meetings
                ),
                YapChangelogHighlight(
                    "Camera Video, Rotary Lens Dial and Undo",
                    "Switch between Photo and Video in the camera deck, dial lenses smoothly across 0.5× to 5×, and tap Undo right after a snap to remove it from this iPhone and paired Macs. Photos taken during a meeting stay attached to both the meeting and Ambient.",
                    category: .capture
                ),
                YapChangelogHighlight(
                    "Yap Keyboard: Slide to Type, Glass and Themes",
                    "Native Keyboard adds swipe typing, spacebar cursor trackpad and slide-to-delete gestures, native iOS glass styling, 14 Light and Dark themes, and faster key latency.",
                    category: .keyboard
                ),
                YapChangelogHighlight(
                    "Smoother Resume, Dynamic Island and Paired Devices",
                    "Switching back to Yap no longer stalls on queued speech work. The Dynamic Island stays compact with icon-only controls, connected devices can pick their own icons, and your Mac can view this iPhone’s resource telemetry.",
                    category: .app
                )
            ]
        ),
        YapChangelogEntry(
            version: "0.1.87",
            build: 10,
            date: "2026-12-21",
            headline: "Yap Keyboard at full width again, speakers told apart in meetings recorded on iPhone, a cover for every meeting, and fixes in the Dynamic Island and the Today’s Vibe widget.",
            highlights: [
                YapChangelogHighlight(
                    "Yap Keyboard at Full Width",
                    "In Build 9, Yap Keyboard could open with no width in other apps: Voice-Only sat half off the left edge and Native Keyboard had no keys. Both fill the width of the screen again.",
                    category: .keyboard
                ),
                YapChangelogHighlight(
                    "Speakers Told Apart on iPhone",
                    "A meeting recorded on this iPhone names each turn Speaker 1, Speaker 2 and so on as it is written down, worked out on the device. With the Speaker Separation pack downloaded Yap uses its speaker model, and without it the pitch and tone of each voice. Rename a speaker and every turn of theirs follows.",
                    category: .meetings
                ),
                YapChangelogHighlight(
                    "A Cover for Every Meeting",
                    "A meeting with no painted cover gets one composed on this iPhone from its moods, speakers, length and hour. New Cover draws another, and a photo taken in the meeting can be its cover.",
                    category: .meetings
                ),
                YapChangelogHighlight(
                    "A Meeting Page at Home on iPhone",
                    "A meeting’s page is redrawn with the system’s own controls. The cover is centered with the title, the facts and three actions under it, then who spoke and how much, the mood ribbon, and Brief, Transcript and Moments & Notes.",
                    category: .design
                ),
                YapChangelogHighlight(
                    "Dynamic Island, Inside Its Edges",
                    "In the expanded Dynamic Island, Quick Catch-Up and the buttons under it stay inside the island instead of being cut off at its bottom, and a paired computer’s name has more room.",
                    category: .liveActivity
                ),
                YapChangelogHighlight(
                    "Today’s Vibe on Clear and Tinted Home Screens",
                    "The Today’s Vibe widget shows its cover on a clear or tinted Home Screen, where it was a solid white square.",
                    category: .vibes
                )
            ]
        ),
        YapChangelogEntry(
            version: "0.1.87",
            build: 9,
            date: "2026-12-20",
            headline: "Meetings and Ambient rebuilt on the Mac’s design, a keyboard that stays put, and Yap’s camera on the Lock Screen.",
            highlights: [
                YapChangelogHighlight(
                    "Meetings and Ambient, Redesigned",
                    "Both tabs are rebuilt on the editorial design of Yap for Mac. Every meeting and every day has a cover sleeve and a mood ribbon, the Ambient day runs down a time rail with a day scrubber above it, and Catch-Up opens as a sheet.",
                    category: .design
                ),
                YapChangelogHighlight(
                    "A New Tab Bar",
                    "Ambient, Meetings, Vibes and Settings. Dictation is the second half of the Meetings tab: switch between Meetings and Dictation at its top.",
                    category: .app
                ),
                YapChangelogHighlight(
                    "Live Meeting Workspace",
                    "A meeting being recorded has a page of its own, with the transcript, notes you can timestamp, bookmarks and Snap. Notes are saved the moment you stop, and Privacy Lock hides them along with the transcript.",
                    category: .meetings
                ),
                YapChangelogHighlight(
                    "Yap Keyboard Stays Put",
                    "Yap Keyboard no longer bounces back to the system keyboard as it opens.",
                    category: .keyboard
                ),
                YapChangelogHighlight(
                    "Voice-Only and Native Keyboard",
                    "Yap Keyboard is two keyboards now. Voice-Only, upgraded, is the default. Native Keyboard (Beta) is the full letter layout with hold-to-talk on its Mic key and an indicator while the microphone wakes. Choose one in Settings → Keyboard, where the sandbox switches between the Live Keyboard and a Preview of both.",
                    category: .keyboard
                ),
                YapChangelogHighlight(
                    "Camera on the Lock Screen",
                    "Yap’s camera can open from the Lock Screen and from Camera Control, without unlocking your iPhone. Pick Yap in Settings → Camera → Camera Control.",
                    category: .capture
                ),
                YapChangelogHighlight(
                    "Cleaner Shortcut and Control Names",
                    "In Shortcuts and Control Center, Yap’s actions are named for what they do: Dictate, Record Meeting, Ambient and Snap Whiteboard.",
                    category: .shortcuts
                )
            ]
        ),
        YapChangelogEntry(
            version: "0.1.87",
            build: 8,
            date: "2026-12-20",
            headline: "A full keyboard, widgets, your Mac’s sessions on your iPhone, and dictation that streams to your Mac.",
            highlights: [
                YapChangelogHighlight(
                    "Native ABC Keyboard",
                    "Yap Keyboard has a full letter layout that looks and feels like the built-in one, so you can type and dictate without switching keyboards. Key callouts, accents on a long press, a space bar that moves the cursor, autocorrect and a bar of three predictions are all there.",
                    category: .keyboard
                ),
                YapChangelogHighlight(
                    "Keyboard Settings",
                    "Settings → Keyboard has a switch for everything the keyboard does: autocorrect, capitals, smart punctuation, clicks, haptics and the deck it opens on. Each one takes effect the moment you flip it, and a sandbox lets you try the keyboard without leaving Yap.",
                    category: .keyboard
                ),
                YapChangelogHighlight(
                    "Ambient First",
                    "Yap opens on Ambient, with Dictate, Vibes and Settings beside it. Settings is one list of pages, the keyboard’s among them, and the setup guide is new.",
                    category: .design
                ),
                YapChangelogHighlight(
                    "Seven Widgets",
                    "Launchpad, Quick Catch-Up, Recent Dictations, Today’s Vibe, Voice Rhythm, Visual Notes and Compute & Sync, for the Home Screen and the Lock Screen. With Privacy Lock on, none of them shows what was said.",
                    category: .app
                ),
                YapChangelogHighlight(
                    "Ambient and Meeting Shortcuts",
                    "Start or stop Ambient Listening and a meeting recording from Shortcuts, and from the new Yap Ambient control on the Lock Screen and in Control Center.",
                    category: .shortcuts
                ),
                YapChangelogHighlight(
                    "Your Mac’s Sessions, Live",
                    "A meeting or Ambient session running on a paired Mac shows on this iPhone as a Live Activity of its own, beside the one for your iPhone, and as a card on the Ambient tab. Start a meeting, pause it, mark a moment, catch up or stop it without going to the Mac.",
                    category: .liveActivity
                ),
                YapChangelogHighlight(
                    "Catch-Up From Your Mac",
                    "When this iPhone is not listening and a paired Mac is, Quick Catch-Up asks that Mac for the last few minutes.",
                    category: .mac
                ),
                YapChangelogHighlight(
                    "Streaming to Your Mac",
                    "With a paired Mac in reach, your voice streams to it while you talk and its models do the work, so this iPhone does not load its own. If the Mac drops out or is busy, Yap finishes on this iPhone with nothing lost.",
                    category: .compute
                ),
                YapChangelogHighlight(
                    "What’s New",
                    "This page. A dot in Settings tells you when a new build has something to read.",
                    category: .app
                )
            ]
        ),
        YapChangelogEntry(
            version: "0.1.86",
            build: 7,
            date: "2026-12-20",
            headline: "Record first and transcribe after, more than one Mac, and photos.",
            highlights: [
                YapChangelogHighlight(
                    "Record First, Transcribe After",
                    "A dictation from the Action Button, Control Center or the Lock Screen records while you talk and is transcribed in one pass when you stop. Pause and Resume keep everything you said.",
                    category: .dictation
                ),
                YapChangelogHighlight(
                    "A Live Activity That Looks Like a Recording",
                    "A waveform, a clock and Pause, Done and Cancel for a dictation; Pause, Catch-Up, Mark and Stop for a meeting. The result opens the Dynamic Island by itself.",
                    category: .liveActivity
                ),
                YapChangelogHighlight(
                    "Several Macs",
                    "Pair more than one Mac. One of them is the Primary Sync Mac, where history, vocabulary, Vibes and Auto-Paste go.",
                    category: .mac
                ),
                YapChangelogHighlight(
                    "Paired Mac Compute",
                    "Any paired Mac can transcribe and polish a dictation with its own models. Choose Automatic, a specific Mac, or This iPhone Only.",
                    category: .compute
                ),
                YapChangelogHighlight(
                    "Photos",
                    "A camera for whiteboards, slides, Ambient moments and Vibes day covers, sent to your Mac, with a Yap Snap control to open it.",
                    category: .capture
                ),
                YapChangelogHighlight(
                    "Yap Meeting Control",
                    "A second control for Control Center and the Lock Screen that starts a meeting recording and stops and saves it.",
                    category: .meetings
                ),
                YapChangelogHighlight(
                    "Setup Guide",
                    "A guide for new installs that pairs your Mac and asks where your voice should be processed.",
                    category: .app
                )
            ]
        ),
        YapChangelogEntry(
            version: "0.1.85",
            build: 6,
            date: "2026-12-19",
            headline: "Action Button, keyboard and Mac dictation that hold up.",
            highlights: [
                YapChangelogHighlight(
                    "Press to Start, Press to Stop",
                    "An Action Button dictation starts on one press and stops on the next, and no longer hangs, loses its audio or ends in the middle of a sentence.",
                    category: .dictation
                ),
                YapChangelogHighlight(
                    "Unhurried Stopping",
                    "The short pause cut-off is gone. Seven seconds of quiet after speech shows a countdown before a dictation finishes, with better voice detection behind it.",
                    category: .dictation
                ),
                YapChangelogHighlight(
                    "Typed at Your Cursor",
                    "With Yap Keyboard on screen, an Action Button dictation is typed where the cursor is, with one-tap Undo and no app switch.",
                    category: .keyboard
                ),
                YapChangelogHighlight(
                    "Faster Paste to Your Mac",
                    "Every address of your Mac is checked while you talk, and the paste goes to the one that answers.",
                    category: .mac
                ),
                YapChangelogHighlight(
                    "Stay Ready For",
                    "Keep the voice bridge warm for 2, 5, 10, 15 or 30 minutes.",
                    category: .keyboard
                )
            ]
        ),
        YapChangelogEntry(
            version: "0.1.84",
            build: 5,
            date: "2026-12-19",
            headline: "The Mac’s dictation clean-up, sounds and moods, Ambient Alerts and Vibes.",
            highlights: [
                YapChangelogHighlight(
                    "Five-Stage Dictation Clean-Up",
                    "The formatter Yap for Mac uses, on-device models for fillers, punctuation, paragraphs and abandoned sentences, and a light polish that is kept only when it is safe.",
                    category: .dictation
                ),
                YapChangelogHighlight(
                    "Sounds and Moods",
                    "Ambient and meeting turns show the sounds that were heard, such as laughter, a doorbell or an alarm, and a mood.",
                    category: .ambient
                ),
                YapChangelogHighlight(
                    "Ambient Alerts",
                    "A notification when a word you watch for is said or a sound you watch for is heard. With Privacy Lock on it never shows what was said.",
                    category: .ambient
                ),
                YapChangelogHighlight(
                    "Vibes",
                    "A new tab with your voice persona, the last 7 or 30 days, and covers for your days and meetings from your Mac.",
                    category: .vibes
                ),
                YapChangelogHighlight(
                    "Learned Corrections",
                    "Sound-alike corrections sync both ways with your Mac, and Settings lists them.",
                    category: .sync
                ),
                YapChangelogHighlight(
                    "Speech Models",
                    "Settings lists every on-device engine and whether it is in use.",
                    category: .models
                )
            ]
        ),
        YapChangelogEntry(
            version: "0.1.83",
            build: 4,
            date: "2026-12-19",
            headline: "One control per job, a safer keyboard, and logs you can read on your Mac.",
            highlights: [
                YapChangelogHighlight(
                    "A Tidier App",
                    "Every screen was gone over: one switch for Voice Bridge, and simpler Dictate, Ambient, Settings and Mac Sync pages.",
                    category: .design
                ),
                YapChangelogHighlight(
                    "A Safer Keyboard",
                    "Undo only removes text the keyboard wrote, and a finished dictation goes in by itself only in the field it was asked for.",
                    category: .keyboard
                ),
                YapChangelogHighlight(
                    "Privacy Lock",
                    "One switch in Settings that hides transcripts and summaries, in Live Activities too, and stops a summary being read aloud.",
                    category: .privacy
                ),
                YapChangelogHighlight(
                    "A Microphone for Dictation",
                    "A dictation, Ambient, a meeting and the voice bridge each have their own symbol in the Dynamic Island.",
                    category: .liveActivity
                ),
                YapChangelogHighlight(
                    "Diagnostic Logs on Your Mac",
                    "What this iPhone did can be read on your Mac. Events only, never what was said.",
                    category: .sync
                )
            ]
        ),
        YapChangelogEntry(
            version: "0.1.82",
            build: 3,
            date: "2026-12-19",
            headline: "Dictate from the Dynamic Island without opening Yap.",
            highlights: [
                YapChangelogHighlight(
                    "Dictation Without Opening Yap",
                    "An Action Button dictation records from the Dynamic Island, and a Yap Dictate control starts one from Control Center.",
                    category: .dictation
                ),
                YapChangelogHighlight(
                    "Catch-Up in the Live Activity",
                    "Catch-Up bullets and a Start Meeting button inside the Live Activity.",
                    category: .liveActivity
                ),
                YapChangelogHighlight(
                    "Real Microphone Capture",
                    "Ambient and meetings capture turns from the microphone with voice activity detection.",
                    category: .ambient
                ),
                YapChangelogHighlight(
                    "Tailscale Fills Itself In",
                    "Your Mac’s Tailscale address is filled in under Away From This Wi-Fi when you pair or sync.",
                    category: .mac
                ),
                YapChangelogHighlight(
                    "A Quieter Voice Ready",
                    "The Voice Ready activity is a small badge that stays out of the way.",
                    category: .liveActivity
                )
            ]
        ),
        YapChangelogEntry(
            version: "0.1.81",
            build: 2,
            date: "2026-12-19",
            headline: "A redesigned keyboard, Mac Sync with Auto-Paste, model tiers and Live Activities.",
            highlights: [
                YapChangelogHighlight(
                    "Redesigned Keyboard and App",
                    "Yap Keyboard and the app were rebuilt to look and behave like built-in ones, with a voice bridge that stays warm in the background.",
                    category: .design
                ),
                YapChangelogHighlight(
                    "Hold to Dictate",
                    "Hold the voice key to dictate, or have the keyboard listen as soon as it appears.",
                    category: .keyboard
                ),
                YapChangelogHighlight(
                    "Mac Sync and Auto-Paste",
                    "Pair with a 6-digit PIN over Wi-Fi or Tailscale. History, vocabulary and snippets sync, and an Action Button dictation pastes straight into your Mac.",
                    category: .mac
                ),
                YapChangelogHighlight(
                    "Model Tiers",
                    "Core, Smart and Studio speech models, with storage you can see and manage.",
                    category: .models
                ),
                YapChangelogHighlight(
                    "Live Activities",
                    "Interactive Live Activities in the Dynamic Island and on the Lock Screen, and model downloads that finish in the background.",
                    category: .liveActivity
                )
            ]
        ),
        YapChangelogEntry(
            version: "0.1.80",
            build: 1,
            date: "2026-12-19",
            headline: "Yap comes to iPhone.",
            highlights: [
                YapChangelogHighlight(
                    "Yap for iPhone",
                    "The first build: a native app and a lightweight dictation keyboard.",
                    category: .app
                ),
                YapChangelogHighlight(
                    "On-Device Speech",
                    "Parakeet runs on this iPhone, with Apple’s on-device speech as a fallback and local clean-up of fillers and restarts.",
                    category: .dictation
                ),
                YapChangelogHighlight(
                    "Ambient and Meetings",
                    "Keep a timeline of what was said around you, or record a meeting.",
                    category: .ambient
                ),
                YapChangelogHighlight(
                    "Quick Catch-Up in the Keyboard",
                    "A summary of the last 5, 10 or 15 minutes, right from the keyboard.",
                    category: .keyboard
                )
            ]
        )
    ]

    public static var latest: YapChangelogEntry? {
        entries.first
    }

    /// `entries` with the newest in front, whatever order they were written in.
    public static func sorted(_ entries: [YapChangelogEntry]) -> [YapChangelogEntry] {
        entries.sorted { $0.marker > $1.marker }
    }

    /// The entry for the running build: the one with its version, and of several the one
    /// with its build. `nil` for a version the history does not have, which then has no
    /// "Current" mark.
    public static func current(
        version: String?,
        build: String? = nil,
        in entries: [YapChangelogEntry] = YapChangelog.entries
    ) -> YapChangelogEntry? {
        guard let running = running(version: version, build: build) else { return nil }
        let sameVersion = entries.filter { $0.marker.matches(YapChangelogVersion(version: running.versionString)) }
        // A build of this version made again under a higher number is still this version.
        return sameVersion.first { $0.marker.matches(running) } ?? sameVersion.first
    }

    /// What `CFBundleShortVersionString` and `CFBundleVersion` say, as something to compare.
    public static func running(version: String?, build: String?) -> YapChangelogVersion? {
        guard let version, var marker = YapChangelogVersion(label: version) else { return nil }
        if let build, let number = Int(build.trimmingCharacters(in: .whitespaces)) {
            marker.build = number
        }
        return marker
    }

    /// Entries newer than `seen`, the newest first. All of them when nothing was seen.
    public static func entries(
        newerThan seen: YapChangelogVersion?,
        in entries: [YapChangelogEntry] = YapChangelog.entries
    ) -> [YapChangelogEntry] {
        guard let seen else { return entries }
        return entries.filter { $0.marker > seen }
    }

    // MARK: Search

    /// The entries that have something to do with `query`, with only the changes that match.
    ///
    /// A build can be asked for by name: "0.1.86", "0.1.86 (7)" and "build 7" find that
    /// build with everything in it. Anything else is looked for in the changes: every word
    /// of the query has to be in one, in any order and whatever its case or accents, so
    /// "mac paste" finds Auto-Paste. A build whose headline alone has the words is shown
    /// whole.
    public static func search(
        _ query: String,
        in entries: [YapChangelogEntry] = YapChangelog.entries
    ) -> [YapChangelogEntry] {
        let words = fold(query).split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !words.isEmpty else { return entries }

        let phrase = words.joined(separator: " ")
        let named = entries.filter { entry in
            entry.version.hasPrefix(phrase)
                || fold(entry.label) == phrase
                || "build \(entry.build)" == phrase
                || "v\(entry.version)" == phrase
        }
        if !named.isEmpty { return named }

        return entries.compactMap { entry in
            let matching = entry.highlights.filter { highlight in
                let text = fold("\(entry.version) \(highlight.title) \(highlight.detail) \(highlight.category.title)")
                return words.allSatisfy { text.contains($0) }
            }
            guard matching.isEmpty else {
                var found = entry
                found.highlights = matching
                return found
            }
            let headline = fold("\(entry.version) \(entry.headline)")
            return words.allSatisfy { headline.contains($0) } ? entry : nil
        }
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .replacingOccurrences(of: "\u{2019}", with: "'")
    }
}

// MARK: - What Has Been Read

/// Remembers the newest build whose entry the user has seen, so Settings can show a dot
/// when a build with more to read is installed.
///
/// On an iPhone where What's New was never opened, everything up to the running build is
/// unread. An app that would rather not greet a new user with a dot calls `markSeen` when
/// its setup guide ends.
public struct YapChangelogTracker {
    /// `String`, a build as "0.1.87 (8)".
    public static let lastSeenKey = "yap.lastSeenChangelogVersion"

    private let defaults: UserDefaults
    private let entries: [YapChangelogEntry]

    public init(defaults: UserDefaults = .standard, entries: [YapChangelogEntry] = YapChangelog.entries) {
        self.defaults = defaults
        self.entries = YapChangelog.sorted(entries)
    }

    /// "0.1.86 (7)", or `nil` when What's New was never opened.
    public var lastSeenChangelogVersion: String? {
        guard let stored = defaults.string(forKey: Self.lastSeenKey),
              YapChangelogVersion(label: stored) != nil else { return nil }
        return stored
    }

    private var lastSeen: YapChangelogVersion? {
        lastSeenChangelogVersion.flatMap(YapChangelogVersion.init(label:))
    }

    /// Entries the running build has and the user has not seen, the newest first. An entry
    /// for a build newer than the one running is never among them.
    public func unreadEntries(runningVersion: String?, build: String? = nil) -> [YapChangelogEntry] {
        let known = inRunningBuild(runningVersion: runningVersion, build: build)
        guard let lastSeen else { return known }
        return known.filter { $0.marker > lastSeen }
    }

    public func hasUnread(runningVersion: String?, build: String? = nil) -> Bool {
        !unreadEntries(runningVersion: runningVersion, build: build).isEmpty
    }

    /// What's New was opened: everything the running build has is read. The mark never
    /// moves back, so going back to an older build and forward again shows nothing twice.
    public func markSeen(runningVersion: String?, build: String? = nil) {
        guard let newest = inRunningBuild(runningVersion: runningVersion, build: build).first?.marker else { return }
        if let lastSeen, lastSeen >= newest { return }
        defaults.set(newest.label, forKey: Self.lastSeenKey)
    }

    /// Forgets what was read. For tests and for "Reset" in a debug menu.
    public func reset() {
        defaults.removeObject(forKey: Self.lastSeenKey)
    }

    /// The entries up to and including the running build. A running version that cannot be
    /// read is taken to be the newest one there is an entry for.
    private func inRunningBuild(runningVersion: String?, build: String?) -> [YapChangelogEntry] {
        guard let running = YapChangelog.running(version: runningVersion, build: build) else { return entries }
        return entries.filter { $0.marker <= running }
    }
}
