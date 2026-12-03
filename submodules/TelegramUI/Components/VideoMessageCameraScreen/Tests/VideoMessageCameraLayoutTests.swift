import XCTest
import UIKit
import Display
@testable import VideoMessageCameraScreen

final class VideoMessageCameraLayoutTests: XCTestCase {
    // iPhone Duo, folded portrait (466x678): right strip of 84pt, the status corner 84x170 at its top.
    private let foldedSafeInsets = UIEdgeInsets(top: 0.0, left: 0.0, bottom: 0.0, right: 84.0)
    private let foldedCorners = ContainerViewLayoutCorners(topLeft: nil, topRight: CGSize(width: 84.0, height: 170.0), bottomLeft: nil, bottomRight: nil)

    // The phone placement above a bot keyboard (the report's screenshot): a 358pt circle from y 92 reaches 178pt below
    // the panel's top at 272. It shrinks to end 20pt above the panel, from the top margin, centred on the band.
    func testFoldedCircleAboveBotKeyboardFitsAbovePanel() {
        let phoneFrame = CGRect(x: 12.0, y: 92.0, width: 358.0, height: 358.0)
        let frame = videoMessageCameraPreviewFrameAbovePanel(frame: phoneFrame, bandMinX: 0.0, bandMaxX: 382.0, topY: 12.0, panelTop: 272.0)
        XCTAssertEqual(frame, CGRect(x: 71.0, y: 12.0, width: 240.0, height: 240.0))
        XCTAssertLessThanOrEqual(frame.maxY, 272.0 - 20.0)
        XCTAssertEqual(frame.midX, 191.0)
        // The flash button beside the circle's lower-left corner (40pt, 28pt above the panel, after the flip button)
        // stays clear of the circle with either side inset the screen uses (26 without input, 8 with the keyboard).
        for flashCenter in [CGPoint(x: 97.0, y: 244.0), CGPoint(x: 79.0, y: 244.0)] {
            let distance = hypot(flashCenter.x - frame.midX, flashCenter.y - frame.midY)
            XCTAssertGreaterThanOrEqual(distance, frame.width / 2.0 + 20.0)
        }
    }

    // A circle that only slightly reaches the panel keeps its size and moves up just enough.
    func testCircleMovesUpBeforeShrinking() {
        let phoneFrame = CGRect(x: 12.0, y: 92.0, width: 358.0, height: 358.0)
        let frame = videoMessageCameraPreviewFrameAbovePanel(frame: phoneFrame, bandMinX: 0.0, bandMaxX: 382.0, topY: 12.0, panelTop: 430.0)
        XCTAssertEqual(frame, CGRect(x: 12.0, y: 52.0, width: 358.0, height: 358.0))
    }

    // Above the panel at the bottom of the screen (no keyboard) the phone placement stays.
    func testCircleAbovePanelIsUnchanged() {
        let phoneFrame = CGRect(x: 12.0, y: 92.0, width: 358.0, height: 358.0)
        let frame = videoMessageCameraPreviewFrameAbovePanel(frame: phoneFrame, bandMinX: 0.0, bandMaxX: 382.0, topY: 12.0, panelTop: 610.0)
        XCTAssertEqual(frame, phoneFrame)
    }

    // iPhone 18 Pro (402x874) without a keyboard: the 369pt circle from y 165.1 starts above the teleprompter's
    // bottom (208 with the 8pt spacing below the 186pt island). It moves down and keeps its size, well above the panel at 764.
    func testCircleMovesBelowTopContent() {
        let phoneFrame = CGRect(x: 16.5, y: 165.1, width: 369.0, height: 369.0)
        let frame = videoMessageCameraPreviewFrameBelowTopContent(frame: phoneFrame, minY: 208.0, maxY: 764.0)
        XCTAssertEqual(frame, CGRect(x: 16.5, y: 208.0, width: 369.0, height: 369.0))
    }

    // Without room for the whole circle below the content it shrinks, centred where it was.
    func testCircleShrinksBelowTopContentOnShortScreen() {
        let phoneFrame = CGRect(x: 16.0, y: 62.0, width: 368.0, height: 368.0)
        let frame = videoMessageCameraPreviewFrameBelowTopContent(frame: phoneFrame, minY: 208.0, maxY: 508.0)
        XCTAssertEqual(frame, CGRect(x: 50.0, y: 208.0, width: 300.0, height: 300.0))
    }

    func testCircleBelowTopContentIsUnchanged() {
        let phoneFrame = CGRect(x: 16.5, y: 220.0, width: 369.0, height: 369.0)
        XCTAssertEqual(videoMessageCameraPreviewFrameBelowTopContent(frame: phoneFrame, minY: 208.0, maxY: 764.0), phoneFrame)
    }

    // Above a bot keyboard's panel (top 272) the view-once button while recording (rows 122..162), and the column of
    // view-once and record-more in the preview (rows 157..250), reach the status corner: the column keeps clear of the
    // strip, both buttons together. Lower down, below the corner (rows 450..540, no keyboard), it stays in the strip.
    func testTrailingControlsKeepClearOfStatusCorner() {
        XCTAssertEqual(videoMessageCameraTrailingControlInset(minY: 122.0, maxY: 162.0, containerHeight: 678.0, safeInsets: self.foldedSafeInsets, reservedCorners: self.foldedCorners), 84.0)
        XCTAssertEqual(videoMessageCameraTrailingControlInset(minY: 157.0, maxY: 250.0, containerHeight: 678.0, safeInsets: self.foldedSafeInsets, reservedCorners: self.foldedCorners), 84.0)
        XCTAssertEqual(videoMessageCameraTrailingControlInset(minY: 450.0, maxY: 540.0, containerHeight: 678.0, safeInsets: self.foldedSafeInsets, reservedCorners: self.foldedCorners), 0.0)
    }

    // Every other device keeps the controls where they were, whatever its side insets.
    func testTrailingControlsUnchangedWithoutReservedCorners() {
        let insets = UIEdgeInsets(top: 0.0, left: 59.0, bottom: 21.0, right: 59.0)
        XCTAssertEqual(videoMessageCameraTrailingControlInset(minY: 122.0, maxY: 162.0, containerHeight: 402.0, safeInsets: insets, reservedCorners: .none), 0.0)
    }

    // Above a bot keyboard the panel's rows take touches (Cancel, trash, send); the keyboard below stays covered.
    func testTouchesReachPanelAboveInputNode() {
        let panelFrame = CGRect(x: 0.0, y: 272.0, width: 466.0, height: 40.0)
        XCTAssertTrue(videoMessageCameraPassesTouchToInputPanel(y: 290.0, layoutHeight: 678.0, bottomInset: 0.0, inputPanelFrame: panelFrame, hasInputNode: true))
        XCTAssertFalse(videoMessageCameraPassesTouchToInputPanel(y: 400.0, layoutHeight: 678.0, bottomInset: 0.0, inputPanelFrame: panelFrame, hasInputNode: true))
        XCTAssertFalse(videoMessageCameraPassesTouchToInputPanel(y: 200.0, layoutHeight: 678.0, bottomInset: 0.0, inputPanelFrame: panelFrame, hasInputNode: true))
    }

    // Without an input node the area from the panel's height above the reported input down passes, as before.
    func testTouchesWithoutInputNodeUnchanged() {
        let panelFrame = CGRect(x: 0.0, y: 798.0, width: 402.0, height: 42.0)
        XCTAssertTrue(videoMessageCameraPassesTouchToInputPanel(y: 810.0, layoutHeight: 874.0, bottomInset: 34.0, inputPanelFrame: panelFrame, hasInputNode: false))
        XCTAssertFalse(videoMessageCameraPassesTouchToInputPanel(y: 790.0, layoutHeight: 874.0, bottomInset: 34.0, inputPanelFrame: panelFrame, hasInputNode: false))
        XCTAssertFalse(videoMessageCameraPassesTouchToInputPanel(y: 290.0, layoutHeight: 678.0, bottomInset: 0.0, inputPanelFrame: CGRect(x: 0.0, y: 272.0, width: 466.0, height: 40.0), hasInputNode: false))
    }

    // iPhone 17 Pro above a tall bot keyboard: the preview's 369pt square (y 165..534) reaches into the panel's rows
    // (y 497..549). There a corner of the square, over the panel's trash, is not the preview's; the circle is.
    func testPreviewClaimsOnlyItsCircleOverTheInputPanel() {
        let bounds = CGRect(x: 0.0, y: 0.0, width: 369.0, height: 369.0)
        let lowerLeftCorner = CGPoint(x: 10.0, y: 360.0)
        let circleBottom = CGPoint(x: 184.5, y: 360.0)
        XCTAssertFalse(videoMessageCameraPreviewClaimsTouch(point: lowerLeftCorner, bounds: bounds, overInputPanel: true))
        XCTAssertTrue(videoMessageCameraPreviewClaimsTouch(point: circleBottom, bounds: bounds, overInputPanel: true))
        XCTAssertFalse(videoMessageCameraPreviewClaimsTouch(point: CGPoint(x: 184.5, y: 380.0), bounds: bounds, overInputPanel: true))
    }

    // Away from the input panel the preview keeps its whole square, as before.
    func testPreviewClaimsItsSquareElsewhere() {
        let bounds = CGRect(x: 0.0, y: 0.0, width: 369.0, height: 369.0)
        XCTAssertTrue(videoMessageCameraPreviewClaimsTouch(point: CGPoint(x: 10.0, y: 360.0), bounds: bounds, overInputPanel: false))
        XCTAssertTrue(videoMessageCameraPreviewClaimsTouch(point: CGPoint(x: 184.5, y: 184.5), bounds: bounds, overInputPanel: false))
        XCTAssertFalse(videoMessageCameraPreviewClaimsTouch(point: CGPoint(x: 400.0, y: 10.0), bounds: bounds, overInputPanel: false))
    }

    // MARK: - The teleprompter keeps every control where an ordinary recording has it

    /// A phone in portrait, as the recording screen sees it.
    private struct Phone {
        let size: CGSize
        let statusBarHeight: CGFloat
        /// The home indicator's inset (the chat's resting bottom inset); also the screen's safe bottom inset.
        let bottomInset: CGFloat
        let keyboardHeight: CGFloat
        /// The teleprompter's bottom plus its 8pt spacing (`ChatController.teleprompterTopInset`).
        let teleprompterTopInset: CGFloat
    }

    // iPhone 18 Pro: the island expands from its cutout (top 41.75/3, height 110.5/3) to 186pt tall, so it ends at
    // 199.9 and the circle keeps below 207.9.
    private let iPhone18Pro = Phone(size: CGSize(width: 402.0, height: 874.0), statusBarHeight: 54.0, bottomInset: 20.0, keyboardHeight: 336.0, teleprompterTopInset: 41.75 / 3.0 + 186.0 + 8.0)
    // iPhone SE (3rd generation), the smallest screen iOS 27 runs on: no island, so the teleprompter is a 161pt panel
    // 4pt below the 20pt status bar, ending at 185.
    private let iPhoneSE3 = Phone(size: CGSize(width: 375.0, height: 667.0), statusBarHeight: 20.0, bottomInset: 0.0, keyboardHeight: 260.0, teleprompterTopInset: 20.0 + 4.0 + 161.0 + 8.0)

    /// The chat's input panel with one line, the height it has while recording (the timer and Cancel bar).
    private let oneLinePanelHeight: CGFloat = 40.0

    private struct Screen: Equatable {
        var circle: CGRect
        var flip: CGRect
        var flash: CGRect
        var pause: CGRect
        var bar: CGRect
        var send: CGRect
    }

    /// The recording screen once it has settled (the keyboard gone), given the input panel's frame the chat handed
    /// over when recording began. The pause button, the bar and the send button are the chat panel's own, drawn around
    /// its record button (the bar is the panel; the 110pt send circle and the 40pt pause button above it are where an
    /// iPhone 18 Pro recording shows them, relative to the panel's top).
    private func settledScreen(_ phone: Phone, handedOverPanelFrame: CGRect, teleprompter: Bool) -> Screen {
        let containerHeight = videoMessageCameraContainerHeight(layoutHeight: phone.size.height, intrinsicBottomInset: phone.bottomInset, inputHeight: 0.0, additionalBottomInset: 0.0, inputPanelFrame: handedOverPanelFrame, hasInputNode: false)
        var circle = videoMessageCameraPhonePreviewFrame(layoutSize: phone.size, statusBarHeight: phone.statusBarHeight, inputHeight: 0.0, bandMinX: 0.0, bandMaxX: phone.size.width)
        if teleprompter {
            let panelTop = videoMessageCameraRestingPanelTop(layoutHeight: phone.size.height, intrinsicBottomInset: phone.bottomInset, inputPanelHeight: handedOverPanelFrame.height)
            circle = videoMessageCameraPreviewFrameBelowTopContent(frame: circle, minY: phone.teleprompterTopInset, maxY: panelTop - 20.0)
        }
        let buttonSize = CGSize(width: 40.0, height: 40.0)
        let sideInset = videoMessageCameraLeadingControlSideInset(safeBottomInset: phone.bottomInset, inputHeight: 0.0)
        let centers = videoMessageCameraLeadingControlCenters(containerHeight: containerHeight, sideInset: sideInset, flipSize: buttonSize, flashSize: buttonSize)
        let square = { (center: CGPoint, side: CGFloat) in CGRect(x: center.x - side / 2.0, y: center.y - side / 2.0, width: side, height: side) }

        // The chat lays its panel out by itself, at rest above the bottom inset.
        let panelTop = phone.size.height - phone.bottomInset - 8.0 - oneLinePanelHeight
        let recordButtonCenter = CGPoint(x: phone.size.width - 40.0, y: panelTop + 25.5)
        return Screen(
            circle: circle,
            flip: square(centers.flip, 40.0),
            flash: square(centers.flash, 40.0),
            pause: square(CGPoint(x: recordButtonCenter.x - 12.0, y: recordButtonCenter.y - 104.0), 40.0),
            bar: CGRect(x: 8.0, y: panelTop, width: phone.size.width - 16.0, height: oneLinePanelHeight),
            send: square(recordButtonCenter, 110.0)
        )
    }

    /// An ordinary recording starts from the empty composer, its panel resting at the bottom.
    private func ordinaryRecording(_ phone: Phone) -> Screen {
        let panelFrame = CGRect(x: 0.0, y: phone.size.height - phone.bottomInset - 8.0 - oneLinePanelHeight, width: phone.size.width, height: oneLinePanelHeight)
        return settledScreen(phone, handedOverPanelFrame: panelFrame, teleprompter: false)
    }

    /// The teleprompter starts with the keyboard up and the script in the composer. The chat empties the composer and
    /// lays the panel out before it hands its frame over: one line, still above the keyboard.
    private func teleprompterRecording(_ phone: Phone) -> Screen {
        let panelFrame = CGRect(x: 0.0, y: phone.size.height - phone.keyboardHeight - 8.0 - oneLinePanelHeight, width: phone.size.width, height: oneLinePanelHeight)
        return settledScreen(phone, handedOverPanelFrame: panelFrame, teleprompter: true)
    }

    private func assertOnlyCircleMoves(_ phone: Phone, file: StaticString = #filePath, line: UInt = #line) {
        let ordinary = ordinaryRecording(phone)
        let teleprompter = teleprompterRecording(phone)
        XCTAssertEqual(teleprompter.flip, ordinary.flip, "flip", file: file, line: line)
        XCTAssertEqual(teleprompter.flash, ordinary.flash, "flash", file: file, line: line)
        XCTAssertEqual(teleprompter.pause, ordinary.pause, "pause", file: file, line: line)
        XCTAssertEqual(teleprompter.bar, ordinary.bar, "recording bar", file: file, line: line)
        XCTAssertEqual(teleprompter.send, ordinary.send, "send", file: file, line: line)
        // The flip and flash buttons stand just above the bar, as in an ordinary recording.
        XCTAssertEqual(teleprompter.flip.maxY, teleprompter.bar.minY - 8.0, file: file, line: line)

        // The circle starts below the teleprompter and overlaps none of the controls.
        XCTAssertGreaterThanOrEqual(teleprompter.circle.minY, phone.teleprompterTopInset, file: file, line: line)
        for (name, control) in [("flip", teleprompter.flip), ("flash", teleprompter.flash), ("pause", teleprompter.pause), ("recording bar", teleprompter.bar)] {
            XCTAssertFalse(circle(teleprompter.circle, overlaps: control), "circle over \(name)", file: file, line: line)
        }
        XCTAssertFalse(circle(teleprompter.circle, overlapsCircle: teleprompter.send), "circle over send", file: file, line: line)
    }

    private func circle(_ circle: CGRect, overlaps rect: CGRect) -> Bool {
        let x = min(max(circle.midX, rect.minX), rect.maxX)
        let y = min(max(circle.midY, rect.minY), rect.maxY)
        return hypot(x - circle.midX, y - circle.midY) < circle.width / 2.0
    }

    private func circle(_ circle: CGRect, overlapsCircle other: CGRect) -> Bool {
        return hypot(other.midX - circle.midX, other.midY - circle.midY) < (circle.width + other.width) / 2.0
    }

    func testTeleprompterMovesOnlyTheCircleOnIPhone18Pro() {
        assertOnlyCircleMoves(iPhone18Pro)
        // On the simulator the flip button's glass circle spans 757.5 to 797.5 in both recordings (its panel is half a
        // point taller than the nominal 40).
        XCTAssertEqual(teleprompterRecording(iPhone18Pro).flip, CGRect(x: 26.0, y: 758.0, width: 40.0, height: 40.0))
        let circle = teleprompterRecording(iPhone18Pro).circle
        XCTAssertEqual(circle.size, CGSize(width: 369.0, height: 369.0))
        // Centred, floored to the screen's pixels.
        XCTAssertEqual(circle.minX, floorToScreenPixels(16.5))
        XCTAssertEqual(circle.minY, 207.92, accuracy: 0.01)
    }

    func testTeleprompterMovesOnlyTheCircleOnIPhoneSE() {
        assertOnlyCircleMoves(iPhoneSE3)
        XCTAssertEqual(teleprompterRecording(iPhoneSE3).circle, CGRect(x: 12.0, y: 193.0, width: 351.0, height: 351.0))
    }

    // The bug: the chat handed over the panel as it was with the script (here 8 lines, 196pt), and the flip and flash
    // buttons stood that much higher, right under the circle.
    func testScriptPanelHeightWouldLiftTheButtons() {
        for phone in [iPhone18Pro, iPhoneSE3] {
            let scriptPanel = CGRect(x: 0.0, y: phone.size.height - phone.keyboardHeight - 8.0 - 196.0, width: phone.size.width, height: 196.0)
            let lifted = settledScreen(phone, handedOverPanelFrame: scriptPanel, teleprompter: true)
            XCTAssertEqual(lifted.flip.minY, ordinaryRecording(phone).flip.minY - (196.0 - oneLinePanelHeight))
        }
    }
}
