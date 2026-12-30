import AppKit
import XCTest
@testable import EditorTextView

@MainActor
final class WrappedLongLineLayoutTests: XCTestCase {
    private func makeStorage(length: Int = 467_197) -> NSTextStorage {
        let unit = "{\"u\":\"/en/courses/\",\"t\":\"Cloudflare course\",\"d\":\"Learn networking\"},"
        var text = ""
        text.reserveCapacity(length + unit.count)
        while text.utf16.count < length {
            text += unit
        }
        text = (text as NSString).substring(to: length)
        let font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        let attr = NSMutableAttributedString(
            string: text,
            attributes: [.font: font, .foregroundColor: NSColor.labelColor]
        )
        let palette: [NSColor] = [.systemBlue, .systemOrange, .systemGreen, .labelColor]
        var index = 0
        var segment = 0
        while index < attr.length {
            let segLength = min((segment % 4) + 3, attr.length - index)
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

    func testTypesetterFragmentRangesMatchCTLineLengthsAndWrapWidth() throws {
        for strategy in [LineBreakStrategy.character, .word] {
            let storage = makeStorage()
            let line = TextLine()
            line.prepareForDisplay(
                displayData: TextLine.DisplayData(
                    maxWidth: 700,
                    lineHeightMultiplier: 1.0,
                    estimatedLineHeight: 18,
                    breakStrategy: strategy
                ),
                range: NSRange(location: 0, length: storage.length),
                stringRef: storage,
                markedRanges: nil,
                attachments: []
            )

            let positions = Array(line.lineFragments)
            XCTAssertGreaterThan(positions.count, 2_000)
            XCTAssertLessThan(positions.count, 20_000)
            XCTAssertEqual(positions.reduce(0) { $0 + $1.range.length }, storage.length)

            for position in positions {
                guard case .text(let ctLine) = position.data.contents.first?.data else {
                    return XCTFail("expected text fragment content")
                }
                XCTAssertEqual(CTLineGetStringRange(ctLine).length, position.range.length)
                XCTAssertLessThanOrEqual(position.data.width, 702)
            }
        }
    }

    private struct ScrolledEditor {
        let window: NSWindow
        let scrollView: NSScrollView
        let textView: TextView
    }

    private func makeWrappedScrolledEditor(storage: NSTextStorage) -> ScrolledEditor {
        let textView = TextView(
            string: storage.string,
            font: .monospacedSystemFont(ofSize: 13, weight: .regular),
            wrapLines: true,
            isEditable: false,
            isSelectable: true
        )
        textView.textStorage?.setAttributedString(storage)
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 1200, height: 600))
        scrollView.hasHorizontalScroller = true
        scrollView.hasVerticalScroller = true
        scrollView.documentView = textView
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 600),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = scrollView
        textView.frame = NSRect(x: 0, y: 0, width: 1200, height: 600)
        return ScrolledEditor(window: window, scrollView: scrollView, textView: textView)
    }

    private func assertMountedViewsBounded(
        _ textView: TextView,
        _ layoutManager: TextLayoutManager,
        atY targetY: CGFloat
    ) throws {
        let mountedViews = textView.subviews.compactMap { $0 as? LineFragmentView }.filter { !$0.isHidden }
        XCTAssertGreaterThan(mountedViews.count, 0)
        XCTAssertLessThan(mountedViews.count, 300, "mounted \(mountedViews.count) fragment views at y=\(targetY)")

        let visible = textView.visibleRect
        let minY = max(visible.minY - layoutManager.verticalLayoutPadding, 0)
        let maxY = visible.maxY + layoutManager.verticalLayoutPadding
        for view in mountedViews {
            XCTAssertGreaterThan(view.frame.maxY, minY)
            XCTAssertLessThan(view.frame.minY, maxY)
            XCTAssertLessThan(view.frame.width, 1_500)
        }
    }

    func testWrappedLongLineMountsOnlyVisibleFragmentViewsAndScrollsVertically() throws {
        let storage = makeStorage()
        let editor = makeWrappedScrolledEditor(storage: storage)
        let scrollView = editor.scrollView
        let textView = editor.textView
        defer { editor.window.orderOut(nil) }

        let layoutManager = try XCTUnwrap(textView.layoutManager)
        layoutManager.layoutLines()
        textView.updateFrameIfNeeded()
        layoutManager.layoutLines()
        textView.displayIfNeeded()

        let estimatedHeight = layoutManager.estimatedHeight()
        XCTAssertGreaterThan(estimatedHeight, 30_000, "wrapped line should produce a tall multi-row layout")
        XCTAssertLessThan(textView.frame.width, 1_500)

        let scrollTargets: [CGFloat] = [
            0, estimatedHeight * 0.25, estimatedHeight * 0.5, estimatedHeight * 0.9, max(0, estimatedHeight - 600)
        ]
        for targetY in scrollTargets {
            let start = Date()
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: targetY))
            scrollView.reflectScrolledClipView(scrollView.contentView)
            textView.layoutManager.layoutLines()
            textView.layout()
            textView.displayIfNeeded()
            let elapsed = Date().timeIntervalSince(start)
            XCTAssertLessThan(elapsed, 1.0, "vertical scroll layout took \(elapsed)s at y=\(targetY)")

            try assertMountedViewsBounded(textView, layoutManager, atY: targetY)
            let probeOffset = try XCTUnwrap(layoutManager.textOffsetAtPoint(CGPoint(x: 40, y: targetY + 60)))
            XCTAssertGreaterThanOrEqual(probeOffset, 0)
            XCTAssertLessThan(probeOffset, storage.length)
            let cursorRect = try XCTUnwrap(layoutManager.rectForOffset(probeOffset))
            XCTAssertGreaterThan(cursorRect.maxY, targetY - 100)
            XCTAssertLessThan(cursorRect.minY, targetY + 700)
            XCTAssertLessThanOrEqual(cursorRect.width, 30)
        }
    }
}
