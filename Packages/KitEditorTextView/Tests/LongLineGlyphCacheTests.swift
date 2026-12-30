import AppKit
import QuartzCore
import XCTest
@testable import EditorTextView

private final class SpaceReplaceDelegate: InvisibleCharactersDelegate {
    private(set) var callCount = 0
    var triggerCharacters: Set<UInt16> { [32] }

    func invisibleStyle(for character: UInt16, at range: NSRange, lineRange: NSRange) -> InvisibleCharacterStyle? {
        callCount += 1
        return .replace(
            replacementCharacter: "·",
            color: .gray,
            font: .monospacedSystemFont(ofSize: 13, weight: .regular)
        )
    }

    func invisibleStyleShouldClearCache() -> Bool { false }
}

private func makeHighlightedStorage(length: Int = 467_197) -> NSTextStorage {
    let unit = "{\"u\":\"/en/courses/\",\"t\":\"Cloudflare course\",\"d\":\"Learn networking\"},"
    var text = ""
    text.reserveCapacity(length + unit.count)
    while text.utf16.count < length {
        text += unit
    }
    text = (text as NSString).substring(to: length)
    let fullLength = (text as NSString).length
    let font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
    let attr = NSMutableAttributedString(
        string: text,
        attributes: [.font: font, .foregroundColor: NSColor.labelColor]
    )
    let palette: [NSColor] = [.systemBlue, .systemOrange, .systemGreen, .labelColor]
    var index = 0
    var segment = 0
    while index < fullLength {
        let segLength = min((segment % 4) + 3, fullLength - index)
        attr.addAttribute(
            .foregroundColor,
            value: palette[segment % palette.count],
            range: NSRange(location: index, length: segLength)
        )
        index += segLength
        segment += 1
    }
    return NSTextStorage(attributedString: attr)
}

private func makeBitmapContext(width: Int, height: Int) -> CGContext? {
    CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )
}

private func makeLineFragment(in storage: NSTextStorage) -> LineFragment? {
    let line = TextLine()
    line.prepareForDisplay(
        displayData: TextLine.DisplayData(
            maxWidth: .greatestFiniteMagnitude,
            lineHeightMultiplier: 1.0,
            estimatedLineHeight: 18
        ),
        range: NSRange(location: 0, length: storage.length),
        stringRef: storage,
        markedRanges: nil,
        attachments: []
    )
    let fragment = line.lineFragments.first?.data
    fragment?.documentRange = NSRange(location: 0, length: storage.length)
    return fragment
}

@MainActor
final class LongLineGlyphCacheTests: XCTestCase {
    func testPositionAndHitTestOnHighlightedLongLineAreFastAndConsistent() throws {
        let storage = makeHighlightedStorage()
        let fragment = try XCTUnwrap(makeLineFragment(in: storage))
        let length = storage.length

        let warmupStart = Date()
        let firstX = fragment._xPos(for: 50_000)
        let warmupElapsed = Date().timeIntervalSince(warmupStart)
        XCTAssertLessThan(warmupElapsed, 0.3, "initial glyph table build took \(warmupElapsed)s")

        let lookupStart = Date()
        for step in 1...2_000 {
            let offset = (step * 233) % (length - 1)
            let xPos = fragment._xPos(for: offset)
            XCTAssertGreaterThan(xPos, 0)
        }
        let lookupElapsed = Date().timeIntervalSince(lookupStart)
        XCTAssertLessThan(lookupElapsed, 0.1, "2000 _xPos lookups took \(lookupElapsed)s")
        XCTAssertEqual(fragment._xPos(for: 50_000), firstX, accuracy: 0.001)

        let startX = fragment._xPos(for: 10_000)
        let endX = fragment._xPos(for: 20_000)
        XCTAssertGreaterThan(endX, startX + 1_000)
    }

    func testHugeDirtyRectIsStillClampedToBoundedSlice() throws {
        let storage = makeHighlightedStorage()
        let fragment = try XCTUnwrap(makeLineFragment(in: storage))
        let delegate = SpaceReplaceDelegate()
        let renderer = LineFragmentRenderer(textStorage: storage, invisibleCharacterDelegate: delegate)
        let context = try XCTUnwrap(makeBitmapContext(width: 1200, height: 32))
        context.clip(to: CGRect(x: -10_000_000, y: -100, width: 20_000_000, height: 232))

        let fullWidthRect = NSRect(x: 0, y: 0, width: fragment.width, height: 32)
        renderer.draw(lineFragment: fragment, in: context, yPos: 0.0, visibleRect: fullWidthRect)

        let before = delegate.callCount
        let start = Date()
        for _ in 0..<20 {
            renderer.draw(lineFragment: fragment, in: context, yPos: 0.0, visibleRect: fullWidthRect)
        }
        let avgElapsed = Date().timeIntervalSince(start) / 20.0
        let perDraw = (delegate.callCount - before) / 20
        XCTAssertLessThan(avgElapsed, 0.05, "huge dirtyRect draw took \(avgElapsed)s")
        XCTAssertGreaterThan(perDraw, 0)
        XCTAssertLessThan(perDraw, 2_000, "expected bounded spaces per draw, got \(perDraw)")
    }

    func testScrolledLongLineDrawsMainTextPixelsAtEveryScrollOffset() throws {
        let storage = makeHighlightedStorage()
        let fragment = try XCTUnwrap(makeLineFragment(in: storage))
        let renderer = LineFragmentRenderer(textStorage: storage, invisibleCharacterDelegate: nil)

        for scrollX in [CGFloat(0), 500_000, 1_500_000, fragment.width - 1_300] where scrollX >= 0 {
            let context = try XCTUnwrap(makeBitmapContext(width: 1200, height: 32))
            context.saveGState()
            context.translateBy(x: -scrollX, y: 0)
            renderer.draw(
                lineFragment: fragment,
                in: context,
                yPos: 0.0,
                visibleRect: NSRect(x: scrollX, y: 0, width: 1200, height: 32)
            )
            context.restoreGState()
            let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
            var opaqueCount = 0
            for pixel in 0..<(1200 * 32) where bytes[pixel * 4 + 3] > 0 {
                opaqueCount += 1
            }
            XCTAssertGreaterThan(opaqueCount, 100, "expected visible glyphs at scrollX=\(scrollX)")
        }

        let context = try XCTUnwrap(makeBitmapContext(width: 1200, height: 32))
        let start = Date()
        for step in 0..<50 {
            let scrollX = CGFloat(step) * 10_000
            context.saveGState()
            context.translateBy(x: -scrollX, y: 0)
            renderer.draw(
                lineFragment: fragment,
                in: context,
                yPos: 0.0,
                visibleRect: NSRect(x: scrollX, y: 0, width: 1200, height: 32)
            )
            context.restoreGState()
        }
        let avgElapsed = Date().timeIntervalSince(start) / 50.0
        XCTAssertLessThan(avgElapsed, 0.02, "scrolled cropped draw took \(avgElapsed)s")
    }
}

@MainActor
final class LongLineScrollingTests: XCTestCase {
    private struct ScrolledEditor {
        let window: NSWindow
        let scrollView: NSScrollView
        let textView: TextView
    }

    private func residentMemoryBytes() -> UInt64 {
        var info = task_basic_info_64()
        var count = mach_msg_type_number_t(MemoryLayout<task_basic_info_64>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPointer in
                task_info(mach_task_self_, task_flavor_t(TASK_BASIC_INFO_64), intPointer, &count)
            }
        }
        return result == KERN_SUCCESS ? UInt64(info.resident_size) : 0
    }

    private func makeScrolledEditor(storage: NSTextStorage) -> ScrolledEditor {
        let textView = TextView(
            string: storage.string,
            font: .monospacedSystemFont(ofSize: 13, weight: .regular),
            wrapLines: false,
            isEditable: false,
            isSelectable: true
        )
        textView.textStorage?.setAttributedString(storage)
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 1200, height: 400))
        scrollView.hasHorizontalScroller = true
        scrollView.hasVerticalScroller = true
        scrollView.documentView = textView
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 400),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = scrollView
        textView.frame = NSRect(x: 0, y: 0, width: 1200, height: 400)
        textView.layoutManager.layoutLines()
        textView.updateFrameIfNeeded()
        textView.layoutManager.layoutLines()
        textView.displayIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        return ScrolledEditor(window: window, scrollView: scrollView, textView: textView)
    }

    func testLayoutManagerHitTestingAndRectsOnLongLineAreFast() throws {
        let storage = makeHighlightedStorage()
        let editor = makeScrolledEditor(storage: storage)
        defer { editor.window.orderOut(nil) }
        let layoutManager = try XCTUnwrap(editor.textView.layoutManager)

        let probeX: CGFloat = 5_000
        let warmupStart = Date()
        let warmOffset = layoutManager.textOffsetAtPoint(CGPoint(x: probeX, y: 8))
        let warmupElapsed = Date().timeIntervalSince(warmupStart)
        XCTAssertLessThan(warmupElapsed, 0.3, "first hit test took \(warmupElapsed)s")

        let start = Date()
        var lastOffset = -1
        for step in 0..<500 {
            let xPos = CGFloat(step) * 3_000 + 10
            let offset = layoutManager.textOffsetAtPoint(CGPoint(x: xPos, y: 8))
            XCTAssertNotNil(offset)
            if let offset {
                XCTAssertGreaterThanOrEqual(offset, lastOffset)
                lastOffset = offset
            }
        }
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertLessThan(elapsed, 0.2, "500 hit tests took \(elapsed)s")
        let unwrapped = try XCTUnwrap(warmOffset)
        let rect = try XCTUnwrap(layoutManager.rectForOffset(unwrapped))
        XCTAssertGreaterThan(rect.width, 0)
    }

    func testScrollViewHorizontalScrollingWithTextViewStaysFastAndLowMemory() throws {
        let storage = makeHighlightedStorage()
        let delegate = SpaceReplaceDelegate()
        let editor = makeScrolledEditor(storage: storage)
        let window = editor.window
        let scrollView = editor.scrollView
        let textView = editor.textView
        defer { window.orderOut(nil) }
        textView.layoutManager.invisibleCharacterDelegate = delegate

        let memoryBefore = residentMemoryBytes()
        let maxScrollX = max(0, textView.frame.width - 1200)
        XCTAssertGreaterThan(maxScrollX, 1_000_000)

        var maxStepElapsed: TimeInterval = 0
        let totalStart = Date()
        for step in 0..<120 {
            let fraction = CGFloat(step % 60) / 60.0
            let stepStart = Date()
            scrollView.contentView.scroll(to: NSPoint(x: maxScrollX * fraction, y: 0))
            scrollView.reflectScrolledClipView(scrollView.contentView)
            textView.layoutManager.layoutLines()
            textView.displayIfNeeded()
            textView.layer?.displayIfNeeded()
            CATransaction.flush()
            RunLoop.current.run(until: Date().addingTimeInterval(0.004))
            maxStepElapsed = max(maxStepElapsed, Date().timeIntervalSince(stepStart))
        }
        let totalElapsed = Date().timeIntervalSince(totalStart)
        let memoryAfter = residentMemoryBytes()

        XCTAssertGreaterThan(delegate.callCount, 0, "visible text should draw spaces via delegate")
        XCTAssertLessThan(maxStepElapsed, 0.5, "slowest scroll step took \(maxStepElapsed)s")
        XCTAssertLessThan(totalElapsed, 8.0, "120 scroll steps took \(totalElapsed)s")
        if memoryBefore > 0, memoryAfter > memoryBefore {
            let growthMB = Double(memoryAfter - memoryBefore) / 1_048_576.0
            XCTAssertLessThan(growthMB, 300.0, "RSS grew by \(growthMB) MB during scrolling")
        }
    }
}
