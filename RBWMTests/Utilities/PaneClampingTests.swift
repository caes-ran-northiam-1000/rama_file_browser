import XCTest
@testable import RBWM

/// Pane widths stay inside their ranges, and the terminal is capped at half the window (brief §7, §11 M1).
final class PaneClampingTests: XCTestCase {

    func testWidthBelowRangeIsRaisedToMinimum() {
        XCTAssertEqual((100 as CGFloat).clamped(to: Metrics.sidebarRange), Metrics.sidebarRange.lowerBound)
    }

    func testWidthAboveRangeIsLoweredToMaximum() {
        XCTAssertEqual((900 as CGFloat).clamped(to: Metrics.sidebarRange), Metrics.sidebarRange.upperBound)
    }

    func testWidthInsideRangeIsUnchanged() {
        XCTAssertEqual((250 as CGFloat).clamped(to: Metrics.sidebarRange), 250)
    }

    func testInspectorDefaultIsInsideItsRange() {
        XCTAssertTrue(Metrics.inspectorRange.contains(Metrics.inspectorDefaultWidth))
    }

    func testInlineInspectorShrinksToPreserveMinimumBrowserWidth() {
        let range = Metrics.inlineInspectorRange(containerWidth: 900, sidebarWidth: 180)

        XCTAssertEqual(range.lowerBound, Metrics.inspectorRange.lowerBound)
        XCTAssertEqual(range.upperBound, 348)
        XCTAssertEqual(
            180 + Metrics.contentMinWidth + range.upperBound + Metrics.paneResizeHandleWidth,
            900
        )
    }

    func testInlineInspectorDoesNotExceedConfiguredMaximum() {
        let range = Metrics.inlineInspectorRange(containerWidth: 1_600, sidebarWidth: 320)

        XCTAssertEqual(range.upperBound, Metrics.inspectorRange.upperBound)
    }

    func testSidebarIdealIsInsideItsRange() {
        XCTAssertTrue(Metrics.sidebarRange.contains(Metrics.sidebarIdealWidth))
    }

    func testTerminalMaximumIsHalfTheWindow() {
        let windowWidth: CGFloat = 1_400
        let cap = windowWidth * Metrics.terminalMaxFraction
        XCTAssertEqual(cap, 700)
    }

    func testContentKeepsMinimumWhenBothRightPanesOpen() {
        // Brief §9.1: if opening a pane would shrink content below 360 pt, the other pane collapses.
        let windowWidth: CGFloat = Metrics.windowMinWidth
        let available = windowWidth - Metrics.sidebarRange.lowerBound
            - Metrics.inspectorDefaultWidth - Metrics.terminalMinWidth
        XCTAssertLessThan(available, Metrics.contentMinWidth,
                          "At minimum window width both right panes cannot fit, so the collapse rule is required")
    }
}
