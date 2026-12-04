import AppKit
import Carbon.HIToolbox
import Foundation

// Dependency-free property tests for the Mac app's pure logic. `swift test`
// needs XCTest from Xcode, and this repo builds with Command Line Tools alone,
// so this file is a plain executable compiled by scripts/test-swift.sh.
//
// Every fixed bug that is expressible as a pure invariant has a property here:
//   0012  a cold Chromium AX read retries a bounded number of times
//   0d6ba39  re-presenting starts from the compact toolbar height
//   0d6ba39  secure fields are refused by role or subrole
//   0016  gateway sessions never inherit the system proxy
//   0018  a point anchor uses the release point, not the live pointer
//   speech  the speak control acknowledges the press before audio exists
//   drag  a blank-background drag moves the window by the pointer travel
//   menu  the status menu advertises the Carbon hot key's modifiers, not ⌘

struct SplitMix64: RandomNumberGenerator {
    var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

struct Gen {
    var rng: SplitMix64

    mutating func int(_ range: ClosedRange<Int>) -> Int {
        let span = UInt64(range.upperBound - range.lowerBound + 1)
        return range.lowerBound + Int(rng.next() % span)
    }

    mutating func double(_ range: ClosedRange<Double>) -> Double {
        let unit = Double(rng.next() >> 11) / Double(1 << 53)
        return range.lowerBound + unit * (range.upperBound - range.lowerBound)
    }

    mutating func cg(_ range: ClosedRange<CGFloat>) -> CGFloat {
        CGFloat(double(Double(range.lowerBound)...Double(range.upperBound)))
    }

    mutating func bool() -> Bool {
        rng.next() & 1 == 0
    }

    mutating func string(length: Int, alphabet: [Character]) -> String {
        guard length > 0, !alphabet.isEmpty else { return "" }
        var out = ""
        out.reserveCapacity(length)
        for _ in 0..<length {
            out.append(alphabet[Int(rng.next() % UInt64(alphabet.count))])
        }
        return out
    }
}

@MainActor var failures = 0
@MainActor var checks = 0

@MainActor
func verify(_ name: String, _ condition: Bool) {
    checks += 1
    if !condition {
        failures += 1
        print("FAIL  \(name)")
    }
}

@MainActor
func verifyPlacement() {
    var gen = Gen(rng: SplitMix64(seed: 0xA11CE))
    for i in 0..<800 {
        let visible = CGRect(
            x: gen.cg(-400...400), y: gen.cg(-400...400),
            width: gen.cg(300...1200), height: gen.cg(300...900)
        )
        let size = CGSize(
            width: min(gen.cg(80...500), visible.width),
            height: min(gen.cg(24...400), visible.height)
        )

        // A point anchor is centered on the release point and sits above it.
        let point = CGPoint(
            x: gen.cg((visible.minX - 100)...(visible.maxX + 100)),
            y: gen.cg((visible.minY - 100)...(visible.maxY + 100))
        )
        let origin = PanelGeometry.origin(
            anchor: CGRect(origin: point, size: .zero), size: size, visible: visible
        )
        let frame = CGRect(origin: origin, size: size)
        verify(
            "point anchor stays on screen #\(i)",
            frame.minX >= visible.minX - 0.001 && frame.maxX <= visible.maxX + 0.001
                && frame.minY >= visible.minY - 0.001 && frame.maxY <= visible.maxY + 0.001
        )
        if origin.x > visible.minX + 0.001 && origin.x < visible.maxX - size.width - 0.001 {
            verify("point anchor is centered #\(i)", abs(frame.midX - point.x) <= 0.001)
        }
        if origin.y > visible.minY + 0.001 {
            verify(
                "point anchor clears the pointer #\(i)",
                frame.maxY <= point.y - PanelGeometry.pointGap + 0.001
            )
        }

        // A rect anchor sits below the selection, or above when there is no room.
        let rectWidth = gen.cg(20...min(400, visible.width))
        let rectHeight = gen.cg(10...min(200, visible.height))
        let rect = CGRect(
            x: gen.cg(visible.minX...max(visible.minX, visible.maxX - rectWidth)),
            y: gen.cg(visible.minY...max(visible.minY, visible.maxY - rectHeight)),
            width: rectWidth, height: rectHeight
        )
        let rectOrigin = PanelGeometry.origin(anchor: rect, size: size, visible: visible)
        let rectFrame = CGRect(origin: rectOrigin, size: size)
        verify(
            "rect anchor stays on screen #\(i)",
            rectFrame.minX >= visible.minX - 0.001 && rectFrame.maxX <= visible.maxX + 0.001
                && rectFrame.minY >= visible.minY - 0.001
                && rectFrame.maxY <= visible.maxY + 0.001
        )
        if rect.maxY + PanelGeometry.rectGap + size.height <= visible.maxY + 0.001 {
            verify(
                "rect anchor sits below when there is room #\(i)",
                abs(rectOrigin.y - (rect.maxY + PanelGeometry.rectGap)) <= 0.001
            )
        } else if rect.minY - size.height - PanelGeometry.rectGap >= visible.minY - 0.001 {
            verify(
                "rect anchor flips above when it overflows #\(i)",
                abs(rectOrigin.y - (rect.minY - size.height - PanelGeometry.rectGap)) <= 0.001
            )
        }

        // The release point wins over a pointer that moved during the read.
        let live = CGPoint(x: gen.cg(-1000...1000), y: gen.cg(-1000...1000))
        verify(
            "release point beats the live pointer #\(i)",
            PanelGeometry.fallbackPoint(releasePoint: point, livePointer: live) == point
        )
        verify(
            "live pointer is the last resort #\(i)",
            PanelGeometry.fallbackPoint(releasePoint: nil, livePointer: live) == live
        )
    }
}

@MainActor
func verifyReadPolicy() {
    let outcomes: [SelectionReadPolicy.AXOutcome] = [.selection, .secureField, .none]
    var gen = Gen(rng: SplitMix64(seed: 0x5EC0))
    for outcome in outcomes {
        for _ in 0..<200 {
            let trusted = gen.bool()
            let clipboard = gen.bool()

            let first = SelectionReadPolicy.firstStep(after: outcome, isTrusted: trusted)
            switch outcome {
            case .selection:
                verify("a found selection is delivered", first == .deliver)
            case .secureField:
                verify("a secure field stops before the clipboard", first == .stop)
            case .none:
                verify(
                    "an empty first read wakes only when trusted",
                    first == (trusted ? .wakeAndRetry : .stop)
                )
            }

            let second = SelectionReadPolicy.secondStep(
                after: outcome, allowClipboardFallback: clipboard, isTrusted: trusted
            )
            switch outcome {
            case .selection:
                verify("a found selection is delivered after the wake", second == .deliver)
            case .secureField:
                verify("a secure field stops after the wake too", second == .stop)
            case .none:
                verify(
                    "the clipboard needs both the opt-in and trust",
                    second == (clipboard && trusted ? .clipboard : .stop)
                )
            }
        }
    }
}

@MainActor
func verifyHeights() {
    var gen = Gen(rng: SplitMix64(seed: 0xB0B))
    for _ in 0..<400 {
        var state = PanelHeightState()
        var compact: CGFloat = 0
        for step in 0..<200 {
            switch gen.int(0...4) {
            case 0:
                let measured = gen.cg(-5...80)
                state.measure(measured, hasResult: false)
                if measured > 1 { compact = measured }
                verify("toolbar measurement is cached #\(step)", state.compactHeight == compact)
            case 1:
                let before = state.compactHeight
                state.measure(gen.cg(2...600), hasResult: true)
                verify("result height never pollutes the toolbar #\(step)", state.compactHeight == before)
            case 2:
                state.present()
                verify("present starts compact #\(step)", state.contentHeight == compact)
            case 3:
                state.reset()
                verify("reset starts compact #\(step)", state.contentHeight == compact)
            default:
                let before = state.contentHeight
                state.measure(gen.cg(-10...1), hasResult: gen.bool())
                verify("degenerate heights are ignored #\(step)", state.contentHeight == before)
            }
        }
    }
}

@MainActor
func verifyRetryBudget() {
    var gen = Gen(rng: SplitMix64(seed: 0xC0DE))
    for _ in 0..<300 {
        let retry = SelectionRetry(
            retries: gen.int(0...8),
            initialDelay: gen.double(0.01...0.5),
            retryDelay: gen.double(0.01...0.5)
        )
        verify("max attempts is retries plus one", retry.maxAttempts == retry.retries + 1)
        verify("first delay is the initial delay", retry.delay(afterAttempt: 0) == retry.initialDelay)
        verify("later delays are the retry delay", retry.delay(afterAttempt: 1) == retry.retryDelay)

        var attempts: [Int] = []
        var attempt = 0
        while attempts.count < 100 {
            attempts.append(attempt)
            guard let next = retry.nextAttempt(after: attempt, found: false) else { break }
            verify("attempts advance one at a time", next == attempt + 1)
            attempt = next
        }
        verify("a failure chain is bounded", attempts.count == retry.maxAttempts)
        verify("success stops the loop", retry.nextAttempt(after: gen.int(0...20), found: true) == nil)
        verify("the last attempt never reschedules", retry.nextAttempt(after: retry.retries, found: false) == nil)
    }
    verify("the production budget is seven attempts", SelectionRetry.standard.maxAttempts == 7)
    verify("the first attempt waits 0.12 s", SelectionRetry.standard.initialDelay == 0.12)
    verify("each retry waits 0.07 s", SelectionRetry.standard.retryDelay == 0.07)
}

@MainActor
func verifySecureFields() {
    let vocabulary = [
        "AXTextField", "AXSecureTextField", "AXTextArea", "AXButton", "AXStaticText", "",
    ]
    var gen = Gen(rng: SplitMix64(seed: 0xF00D))
    for _ in 0..<1000 {
        let role: String? = gen.bool()
            ? vocabulary[vocabulary.indices].randomElement(using: &gen.rng)
            : gen.string(length: gen.int(0...12), alphabet: Array("AXSecureTextField "))
        let subrole: String? = gen.bool()
            ? vocabulary[vocabulary.indices].randomElement(using: &gen.rng)
            : gen.string(length: gen.int(0...12), alphabet: Array("AXSecureTextField "))
        let expected = role == "AXSecureTextField" || subrole == "AXSecureTextField"
        verify(
            "secure field rule matches role or subrole \(role ?? "nil")/\(subrole ?? "nil")",
            SecureFieldRule.isSecure(role: role, subrole: subrole) == expected
        )
    }
}

@MainActor
func verifyProxyBypass() {
    let config = APIClient.sessionConfiguration()
    verify(
        "the gateway session ignores the system proxy",
        config.connectionProxyDictionary?.isEmpty == true
    )
    verify("the gateway session does not wait for connectivity", !config.waitsForConnectivity)
    verify(
        "the gateway session identifies the app",
        ((config.httpAdditionalHeaders?["User-Agent"] as? String) ?? "").hasPrefix("Glint/")
    )
}

@MainActor
func verifySpeech() {
    let alphabet = Array("abc XYZ。！？；…!?;\n\t中文字")
    var gen = Gen(rng: SplitMix64(seed: 0x5EEC))
    let strip: (String) -> String = { $0.filter { !$0.isWhitespace } }
    for _ in 0..<500 {
        let text = gen.string(length: gen.int(0...120), alphabet: alphabet)
        let limit = gen.int(10...200)
        let chunks = SentenceSplitter.split(text, limit: limit)
        verify(
            "sentences are never empty",
            chunks.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        )
        verify(
            "sentences stay near the limit",
            chunks.allSatisfy { $0.count <= limit + 4 }
        )
        verify(
            "sentence splitting preserves the text",
            chunks.map(strip).joined() == strip(text)
        )
    }
    for _ in 0..<200 {
        let text = gen.string(length: gen.int(0...80), alphabet: alphabet)
        let chunks = SentenceSplitter.split(text, limit: gen.int(1...9))
        verify(
            "small limits still preserve the text",
            chunks.map(strip).joined() == strip(text)
        )
    }

    // The press is acknowledged synchronously, before any network or audio.
    MainActor.assumeIsolated {
        let settings = AppSettings()
        let speech = SpeechService()
        speech.speak("hello", settings: settings, client: nil)
        verify("speaking is acknowledged before audio", speech.phase == .preparing)
        speech.stop()
        verify("stopping returns to idle", speech.phase == .idle)
        speech.speak("  \n\t ", settings: settings, client: nil)
        verify("blank text does not start speech", speech.phase == .idle)
    }
}

@MainActor
func verifyPanelDrag() {
    var gen = Gen(rng: SplitMix64(seed: 0xD4A6))
    for _ in 0..<800 {
        let start = CGPoint(x: gen.cg(-20_000...20_000), y: gen.cg(-20_000...20_000))
        let press = CGPoint(x: gen.cg(-20_000...20_000), y: gen.cg(-20_000...20_000))

        var session = PanelDragSession()
        verify(
            "a drag has no origin before the press",
            session.windowOrigin(pointerNow: press) == nil
        )

        // A press also resets an abandoned drag: a missed release must not
        // let the next drag teleport the window by the stale travel.
        let abandonedOrigin = CGPoint(
            x: gen.cg(-20_000...20_000), y: gen.cg(-20_000...20_000)
        )
        let abandonedPress = CGPoint(
            x: gen.cg(-20_000...20_000), y: gen.cg(-20_000...20_000)
        )
        session.begin(windowOrigin: abandonedOrigin, pointer: abandonedPress)
        session.begin(windowOrigin: start, pointer: press)
        if let moved = session.windowOrigin(pointerNow: press) {
            verify(
                "a new press replaces an abandoned drag",
                abs(moved.x - start.x) <= 0.001 && abs(moved.y - start.y) <= 0.001
            )
        } else {
            verify("a new press replaces an abandoned drag", false)
        }

        // Drive a generated pointer path through the same seam the controller
        // uses. Screen coordinates are y-up, so both terms add; flipping the
        // y term is how the first moving-window attempt split the travel.
        var pointer = press
        for _ in 0..<gen.int(1...6) {
            pointer = CGPoint(
                x: pointer.x + gen.cg(-800...800),
                y: pointer.y + gen.cg(-800...800)
            )
            guard let moved = session.windowOrigin(pointerNow: pointer) else {
                verify("a drag moves the window by the pointer travel", false)
                continue
            }
            verify(
                "a drag moves the window by the pointer travel",
                abs(moved.x - (start.x + pointer.x - press.x)) <= 0.001
                    && abs(moved.y - (start.y + pointer.y - press.y)) <= 0.001
            )
        }

        if let back = session.windowOrigin(pointerNow: press) {
            verify(
                "returning the pointer returns the window",
                abs(back.x - start.x) <= 0.001 && abs(back.y - start.y) <= 0.001
            )
        } else {
            verify("returning the pointer returns the window", false)
        }

        session.end()
        verify(
            "a released drag has no origin",
            session.windowOrigin(pointerNow: pointer) == nil
        )
    }
}

@MainActor
func verifyHotKeyMenu() {
    let production: [(HotKeyCenter.Shortcut, String, String, UInt32)] = [
        (HotKeyCenter.translate, "t", "⌃⌥T", UInt32(kVK_ANSI_T)),
        (HotKeyCenter.explain, "e", "⌃⌥E", UInt32(kVK_ANSI_E)),
        (HotKeyCenter.readAloud, "r", "⌃⌥R", UInt32(kVK_ANSI_R)),
    ]
    for (shortcut, key, label, keyCode) in production {
        verify("\(label) keeps its Carbon key code", shortcut.keyCode == keyCode)
        verify(
            "\(label) registers control+option",
            shortcut.modifiers == UInt32(controlKey | optionKey)
        )
        verify("\(label) menu key is \(key)", shortcut.keyEquivalent == key)
        verify(
            "\(label) menu mask matches Carbon",
            shortcut.menuModifiers == [.control, .option]
        )
        verify(
            "\(label) menu never advertises command",
            !shortcut.menuModifiers.contains(.command)
        )
    }

    // Every combination of the four Carbon modifier bits must map to exactly
    // the matching AppKit flags, so the two sides cannot drift for a future
    // shortcut even if it is not one of the three production chords.
    let bits: [(Int, NSEvent.ModifierFlags)] = [
        (controlKey, .control), (optionKey, .option),
        (shiftKey, .shift), (cmdKey, .command),
    ]
    var gen = Gen(rng: SplitMix64(seed: 0x4B45_5943)) // "KESC"
    for _ in 0..<800 {
        var carbon = 0
        var expected: NSEvent.ModifierFlags = []
        for (bit, flag) in bits where gen.bool() {
            carbon |= bit
            expected.insert(flag)
        }
        verify(
            "Carbon \(carbon) maps to its AppKit flags",
            HotKeyCenter.Shortcut.menuModifiers(forCarbon: UInt32(carbon)) == expected
        )
    }
}

@MainActor
func run() {
    verifyPlacement()
    verifyHeights()
    verifyRetryBudget()
    verifyReadPolicy()
    verifySecureFields()
    verifyProxyBypass()
    verifySpeech()
    verifyPanelDrag()
    verifyHotKeyMenu()

    if failures == 0 {
        print("swift property tests: PASS (\(checks) checks)")
    } else {
        print("swift property tests: FAIL (\(failures) of \(checks) checks)")
        exit(1)
    }
}

MainActor.assumeIsolated { run() }
