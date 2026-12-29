import AppKit
import XCTest

@testable import yap_helper

final class MenuBarIconTests: XCTestCase {
    private typealias State = MenuBarIcon.State
    private typealias Badge = MenuBarIcon.NearbyAmbientBadge

    // MARK: - The drawing

    func testTheStrokesAreTheOnesInTheBrandFiles() throws {
        let brand = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("brand/svg")
        let lettering = try String(contentsOf: brand.appendingPathComponent("lettering.svg"), encoding: .utf8)
        let accent = try String(contentsOf: brand.appendingPathComponent("accent.svg"), encoding: .utf8)
        typealias Lettering = MenuBarIcon.Lettering
        XCTAssertTrue(lettering.contains("\"\(Lettering.aBowl)\""))
        XCTAssertTrue(lettering.contains("\"\(Lettering.aStem) \(Lettering.lLoop)\""))
        XCTAssertTrue(lettering.contains("\"\(Lettering.oBowl)\""))
        XCTAssertTrue(accent.contains("\"\(Lettering.tail)\""))

        let tail = Lettering.path(Lettering.tail)
        XCTAssertEqual(tail.currentPoint, CGPoint(x: 859.7, y: 501.2))
        XCTAssertEqual(tail.boundingBoxOfPath.minX, 743.1, accuracy: 0.01)
    }

    func testTheLetteringIsUpright() throws {
        // The l is the only tall letter and stands left of the middle; the tail leaves to the right, low down.
        let idle = try Raster(.idle)
        XCTAssertGreaterThan(idle.ink(x: 10..<15, y: 0..<6), 1)
        XCTAssertEqual(idle.ink(x: 0..<8, y: 0..<6), 0, accuracy: 0.01)
        XCTAssertEqual(idle.ink(x: 18..<26, y: 0..<6), 0, accuracy: 0.01)
    }

    func testEveryStateIsADifferentPictureThatFits() throws {
        for scale in [1, 2] {
            var seen: [State: [UInt8]] = [:]
            for state in State.allCases {
                let raster = try Raster(state, scale: scale)
                XCTAssertGreaterThan(raster.total, 15, "\(state) at \(scale)x")
                for (other, alpha) in seen {
                    XCTAssertGreaterThan(raster.difference(from: alpha), 5, "\(state) looks like \(other) at \(scale)x")
                }
                seen[state] = raster.alpha
            }
        }
    }

    func testNothingIsCutOffAtTheEdges() throws {
        for state in State.allCases {
            for badge in [Badge.none, .listening, .muted] {
                for step in 0..<12 {
                    let raster = try Raster(state, badge, unread: true, phase: CGFloat(step) / 12, scale: 4)
                    XCTAssertEqual(raster.edgeInk, 0, "\(state) \(badge) \(step)")
                }
            }
        }
    }

    func testAttentionBreaksTheLIntoAStemAndADot() throws {
        // Down the middle of the mark: ink, a gap, ink again.
        let column = try Raster(.attention, scale: 4).column(x: 11)
        XCTAssertEqual(column.runs, 2)
        // The o and the tail are left as they are.
        let idle = try Raster(.idle), attention = try Raster(.attention)
        XCTAssertEqual(attention.ink(x: 17..<26, y: 0..<18), idle.ink(x: 17..<26, y: 0..<18), accuracy: 0.5)
    }

    func testAMeetingFillsTheOAndDictationDoesNot() throws {
        let hole = (x: 17..<19, y: 12..<13)
        XCTAssertEqual(try Raster(.recordingMeeting).ink(x: hole.x, y: hole.y), 2, accuracy: 0.05)
        XCTAssertLessThan(try Raster(.idle).ink(x: hole.x, y: hole.y), 0.5)
        XCTAssertGreaterThan(try Raster(.recording).difference(from: Raster(.recordingMeeting).alpha), 20)
    }

    func testOffIsTheLetteringDimmedEvenlyWhereStrokesCross() throws {
        let off = try Raster(.off), idle = try Raster(.idle)
        XCTAssertEqual(off.total / idle.total, 0.4, accuracy: 0.02)
        XCTAssertLessThanOrEqual(off.alpha.max() ?? 255, 103)
    }

    func testNearbyBadgesAndTheUnreadDotShowInEveryState() throws {
        for state in State.allCases {
            let plain = try Raster(state)
            let listening = try Raster(state, .listening), muted = try Raster(state, .muted)
            let unread = try Raster(state, unread: true)
            let least = state == .off ? 1.0 : 3.0
            XCTAssertGreaterThan(listening.difference(from: plain.alpha), least, "\(state)")
            XCTAssertGreaterThan(muted.difference(from: plain.alpha), least, "\(state)")
            XCTAssertGreaterThan(listening.difference(from: muted.alpha), least / 3, "\(state)")
            // One dot over the a, and nothing else moves.
            XCTAssertGreaterThan(unread.ink(x: 0..<8, y: 0..<6), least, "\(state)")
            XCTAssertEqual(unread.ink(x: 8..<26, y: 0..<18), plain.ink(x: 8..<26, y: 0..<18), accuracy: 0.05, "\(state)")
        }
    }

    func testOnlyTheMovingStatesDependOnThePhaseAndACycleClosesOnItself() throws {
        for state in State.allCases {
            let still = try Raster(state)
            XCTAssertEqual(try Raster(state, phase: 1).difference(from: still.alpha), 0, accuracy: 0.1, "\(state)")
            for step in 1..<12 {
                let raster = try Raster(state, phase: CGFloat(step) / 12)
                XCTAssertGreaterThan(raster.total, 5)
                if MenuBarIconAnimator.cycle(of: state) == nil { XCTAssertEqual(raster.alpha, still.alpha, "\(state)") }
            }
            if MenuBarIconAnimator.cycle(of: state) != nil {
                XCTAssertGreaterThan(try Raster(state, phase: 0.4).difference(from: still.alpha), 1, "\(state)")
            }
        }
    }

    // MARK: - The image

    func testEveryImageIsATemplateOfTheSameSize() {
        for state in State.allCases {
            for badge in [Badge.none, .listening, .muted] {
                for unread in [false, true] {
                    let image = MenuBarIcon.image(for: state, nearbyAmbient: badge, hasUnread: unread, phase: 0.3)
                    XCTAssertTrue(image.isTemplate)
                    XCTAssertEqual(image.size, NSSize(width: 26, height: 18))
                    XCTAssertNotNil(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
                }
            }
        }
    }

    func testDescriptions() {
        XCTAssertEqual(MenuBarIcon.image(for: .idle).accessibilityDescription, "alo")
        XCTAssertEqual(MenuBarIcon.image(for: .recording).accessibilityDescription, "alo — Dictating")
        XCTAssertEqual(MenuBarIcon.image(for: .recordingMeeting).accessibilityDescription, "alo — Recording a meeting")
        XCTAssertEqual(
            MenuBarIcon.image(for: .idle, nearbyAmbient: .muted).accessibilityDescription, "alo — Muted from nearby Ambient")
        XCTAssertEqual(
            MenuBarIcon.image(for: .ambient, nearbyAmbient: .listening, hasUnread: true).accessibilityDescription,
            "alo — Listening in Ambient, Someone nearby is listening in Ambient, Unread chats")
        var all = Set<String>()
        for state in State.allCases {
            let text = MenuBarIcon.accessibilityDescription(for: state, hasUnread: true)
            XCTAssertTrue(text.hasPrefix("alo — "))
            XCTAssertFalse(text.contains("Yap") || text.contains("Alo"))
            // That there is something new, and never how much.
            XCTAssertTrue(text.hasSuffix("Unread chats"))
            XCTAssertNil(text.rangeOfCharacter(from: .decimalDigits))
            all.insert(text)
        }
        XCTAssertEqual(all.count, State.allCases.count)
    }

    // MARK: - Moving

    func testATimerRunsOnlyInTheMovingStates() {
        let animator = MenuBarIconAnimator(reduceMotion: { false }, display: { _ in })
        XCTAssertFalse(animator.isAnimating)
        for active in [State.recording, .recordingMeeting, .transcribing] {
            for resting in [State.idle, .off, .attention, .ambient] {
                animator.show(.init(state: active))
                XCTAssertTrue(animator.isAnimating, "\(active)")
                animator.show(.init(state: resting))
                XCTAssertFalse(animator.isAnimating, "\(resting)")
            }
        }
        animator.show(.init(state: .recording))
        animator.stop()
        XCTAssertFalse(animator.isAnimating)
    }

    func testAnUnchangedIconIsNotHandedOverAgain() {
        var shown = 0
        let animator = MenuBarIconAnimator(reduceMotion: { false }, display: { _ in shown += 1 })
        for _ in 0..<5 { animator.show(.init(state: .idle)) }
        XCTAssertEqual(shown, 1)
        animator.show(.init(state: .idle, hasUnread: true))
        XCTAssertEqual(shown, 2)
        let quiet = expectation(description: "nothing while resting")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { quiet.fulfill() }
        wait(for: [quiet], timeout: 5)
        XCTAssertEqual(shown, 2)
    }

    func testTheTimerMovesTheIcon() {
        var shown = 0
        let moved = expectation(description: "three frames")
        let animator = MenuBarIconAnimator(reduceMotion: { false }, display: { _ in
            shown += 1
            if shown == 4 { moved.fulfill() }
        })
        animator.show(.init(state: .recording))
        wait(for: [moved], timeout: 10)
        animator.stop()
    }

    func testReduceMotionKeepsEveryStateStill() {
        var reduce = true
        var shown: [NSImage] = []
        let animator = MenuBarIconAnimator(reduceMotion: { reduce }, display: { shown.append($0) })
        for state in State.allCases {
            animator.show(.init(state: state))
            XCTAssertFalse(animator.isAnimating, "\(state)")
        }
        XCTAssertEqual(shown.count, State.allCases.count)

        // Switched on in the middle of a dictation: back to the still picture, and the timer is gone.
        reduce = false
        animator.show(.init(state: .recording))
        animator.advance()
        XCTAssertTrue(animator.isAnimating)
        reduce = true
        animator.advance()
        XCTAssertFalse(animator.isAnimating)
        XCTAssertEqual(shown.last?.tiffRepresentation, MenuBarIcon.image(for: .recording).tiffRepresentation)
    }

    func testTheTimerDoesNotKeepTheAnimatorAlive() {
        weak var gone: MenuBarIconAnimator?
        autoreleasepool {
            let animator = MenuBarIconAnimator(reduceMotion: { false }, display: { _ in })
            animator.show(.init(state: .transcribing))
            gone = animator
        }
        XCTAssertNil(gone)
    }
}

/// The alpha of an icon, one byte per pixel, with the first row at the top. Areas are in points.
private struct Raster {
    let alpha: [UInt8]
    let scale: Int
    let width: Int
    let height: Int

    init(
        _ state: MenuBarIcon.State, _ badge: MenuBarIcon.NearbyAmbientBadge = .none, unread: Bool = false,
        phase: CGFloat = 0, scale: Int = 2
    ) throws {
        let width = Int(MenuBarIcon.size.width) * scale, height = Int(MenuBarIcon.size.height) * scale
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        MenuBarIcon.draw(state, nearbyAmbient: badge, hasUnread: unread, phase: phase, in: context)
        let pixels = try XCTUnwrap(context.data).bindMemory(to: UInt8.self, capacity: width * height * 4)
        alpha = (0..<(width * height)).map { pixels[$0 * 4 + 3] }
        self.scale = scale
        self.width = width
        self.height = height
    }

    private var pixelArea: Double { 1 / Double(scale * scale) }

    /// Ink in square points.
    var total: Double { alpha.reduce(0.0) { $0 + Double($1) } / 255 * pixelArea }

    func ink(x: Range<Int>, y: Range<Int>) -> Double {
        var sum = 0.0
        for row in (y.lowerBound * scale)..<(y.upperBound * scale) {
            for column in (x.lowerBound * scale)..<(x.upperBound * scale) { sum += Double(alpha[row * width + column]) }
        }
        return sum / 255 * pixelArea
    }

    func difference(from other: [UInt8]) -> Double {
        zip(alpha, other).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / 255 * pixelArea
    }

    /// Ink in the outermost pixels, where a cut-off stroke would leave some.
    var edgeInk: Int {
        alpha.indices.reduce(0) { sum, index in
            let x = index % width, y = index / width
            return x == 0 || y == 0 || x == width - 1 || y == height - 1 ? sum + Int(alpha[index]) : sum
        }
    }

    struct Column { let runs: Int }

    func column(x: Int) -> Column {
        let inked = (0..<height).map { alpha[$0 * width + x * scale] > 127 }
        return Column(runs: zip([false] + inked, inked).filter { !$0 && $1 }.count)
    }
}
