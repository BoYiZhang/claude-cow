import Foundation
import Testing
@testable import ClaudeCowCore

struct BubbleDragGeometryTests {
    // MARK: - exceededThreshold

    @Test func exceededThresholdBelowThresholdReturnsFalse() {
        let result = BubbleDragGeometry.exceededThreshold(
            start: CGPoint(x: 100, y: 100),
            current: CGPoint(x: 102.9, y: 100)
        )
        #expect(result == false)
    }

    @Test func exceededThresholdExactlyAtThresholdReturnsTrue() {
        let result = BubbleDragGeometry.exceededThreshold(
            start: CGPoint(x: 100, y: 100),
            current: CGPoint(x: 103, y: 100)
        )
        #expect(result == true)
    }

    @Test func exceededThresholdBeyondThresholdReturnsTrue() {
        let result = BubbleDragGeometry.exceededThreshold(
            start: CGPoint(x: 0, y: 0),
            current: CGPoint(x: 3, y: 4)
        )
        #expect(result == true)
    }

    @Test func exceededThresholdNoMovementReturnsFalse() {
        let result = BubbleDragGeometry.exceededThreshold(
            start: CGPoint(x: 50, y: 50),
            current: CGPoint(x: 50, y: 50)
        )
        #expect(result == false)
    }

    @Test func exceededThresholdCustomThreshold() {
        let result = BubbleDragGeometry.exceededThreshold(
            start: CGPoint(x: 0, y: 0),
            current: CGPoint(x: 5, y: 0),
            threshold: 10
        )
        #expect(result == false)
    }

    // MARK: - proposedOrigin

    @Test func proposedOriginPositiveDelta() {
        let result = BubbleDragGeometry.proposedOrigin(
            startOrigin: CGPoint(x: 800, y: 400),
            mouseDown: CGPoint(x: 900, y: 500),
            mouseNow: CGPoint(x: 950, y: 520)
        )
        #expect(result == CGPoint(x: 850, y: 420))
    }

    @Test func proposedOriginNegativeDelta() {
        let result = BubbleDragGeometry.proposedOrigin(
            startOrigin: CGPoint(x: 800, y: 400),
            mouseDown: CGPoint(x: 900, y: 500),
            mouseNow: CGPoint(x: 850, y: 460)
        )
        #expect(result == CGPoint(x: 750, y: 360))
    }

    @Test func proposedOriginNoMouseMovementKeepsOrigin() {
        let result = BubbleDragGeometry.proposedOrigin(
            startOrigin: CGPoint(x: 123, y: 456),
            mouseDown: CGPoint(x: 100, y: 100),
            mouseNow: CGPoint(x: 100, y: 100)
        )
        #expect(result == CGPoint(x: 123, y: 456))
    }

    // MARK: - clampedOrigin

    private let visibleFrame = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let bubbleSize = CGSize(width: 56, height: 56)
    private let margin: CGFloat = 24

    @Test func clampOriginInsideFrameStaysUnchanged() {
        let origin = CGPoint(x: 700, y: 400)
        let result = BubbleDragGeometry.clampedOrigin(
            origin,
            size: bubbleSize,
            visibleFrame: visibleFrame,
            margin: margin
        )
        #expect(result == origin)
    }

    @Test func clampOriginBeyondTopRightBoundsToMaximum() {
        let result = BubbleDragGeometry.clampedOrigin(
            CGPoint(x: 2000, y: 2000),
            size: bubbleSize,
            visibleFrame: visibleFrame,
            margin: margin
        )
        // 上界 = frame.max - margin - size
        #expect(result == CGPoint(x: 1440 - 24 - 56, y: 900 - 24 - 56))
    }

    @Test func clampOriginBeyondBottomLeftBoundsToMinimum() {
        let result = BubbleDragGeometry.clampedOrigin(
            CGPoint(x: -100, y: -100),
            size: bubbleSize,
            visibleFrame: visibleFrame,
            margin: margin
        )
        #expect(result == CGPoint(x: 24, y: 24))
    }

    @Test func clampOriginWindowLargerThanVisibleFrameFallsBackToFrameMin() {
        let smallFrame = CGRect(x: 100, y: 200, width: 80, height: 60)
        let result = BubbleDragGeometry.clampedOrigin(
            CGPoint(x: 500, y: 500),
            size: CGSize(width: 200, height: 300),
            visibleFrame: smallFrame,
            margin: margin
        )
        #expect(result == CGPoint(x: 100, y: 200))
    }

    @Test func clampOriginRespectsCustomMargin() {
        let result = BubbleDragGeometry.clampedOrigin(
            CGPoint(x: -100, y: -100),
            size: bubbleSize,
            visibleFrame: visibleFrame,
            margin: 10
        )
        #expect(result == CGPoint(x: 10, y: 10))
    }

    @Test func clampOriginOnOffsetScreenUsesFrameAbsoluteCoordinates() {
        let offsetFrame = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        let result = BubbleDragGeometry.clampedOrigin(
            CGPoint(x: 500, y: 500),
            size: bubbleSize,
            visibleFrame: offsetFrame,
            margin: margin
        )
        // x 越界被钳到屏幕 min + margin；y=500 在该屏可视范围内保持不变。
        #expect(result == CGPoint(x: 1440 + 24, y: 500))
    }
}
