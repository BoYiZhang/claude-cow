import AppKit
import Foundation

/// 气泡位置的多屏持久化：按屏幕 UUID 保存 `{screenUUID, x, y}` 到 UserDefaults suite。
///
/// 恢复时按 UUID 找屏，找不到回主屏；位置会 clamp 到 `visibleFrame` 内并保留 24pt 边距。
final class ScreenPlacementStore {
    struct Placement: Codable, Equatable {
        var screenUUID: String
        var x: Double
        var y: Double
    }

    static let suiteName = "com.claudecow.app"
    static let margin: CGFloat = 24

    private static let storageKey = "bubblePlacement"

    private let defaults: UserDefaults

    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults ?? UserDefaults(suiteName: Self.suiteName) ?? .standard
    }

    /// 保存窗口（气泡）当前位置。
    func save(frame: CGRect) {
        guard let screen = screen(containingCenterOf: frame) ?? NSScreen.main ?? NSScreen.screens.first,
              let uuid = Self.screenUUID(for: screen) else {
            return
        }
        let placement = Placement(
            screenUUID: uuid,
            x: Double(frame.origin.x),
            y: Double(frame.origin.y)
        )
        guard let data = try? JSONEncoder().encode(placement) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }

    /// 恢复气泡原点；无记录或记录屏幕已拔掉时回主屏并用默认位置。
    func restoreOrigin(size: CGSize) -> CGPoint {
        let placement = loadPlacement()
        let matchedScreen = placement.flatMap { saved in
            NSScreen.screens.first { Self.screenUUID(for: $0) == saved.screenUUID }
        }
        let screen = matchedScreen ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen else { return .zero }

        if let placement {
            // 屏幕 UUID 匹配或回退主屏后，都把记录坐标 clamp 进当前 visibleFrame。
            return clamped(
                CGPoint(x: placement.x, y: placement.y),
                size: size,
                visibleFrame: screen.visibleFrame
            )
        }
        return defaultOrigin(size: size, visibleFrame: screen.visibleFrame)
    }

    // MARK: - 内部

    private func loadPlacement() -> Placement? {
        guard let data = defaults.data(forKey: Self.storageKey) else { return nil }
        return try? JSONDecoder().decode(Placement.self, from: data)
    }

    private func screen(containingCenterOf frame: CGRect) -> NSScreen? {
        let center = CGPoint(x: frame.midX, y: frame.midY)
        return NSScreen.screens.first { $0.frame.contains(center) } ?? NSScreen.main
    }

    private func clamped(_ origin: CGPoint, size: CGSize, visibleFrame: CGRect) -> CGPoint {
        let margin = Self.margin
        let minX = visibleFrame.minX + margin
        let maxX = visibleFrame.maxX - margin - size.width
        let minY = visibleFrame.minY + margin
        let maxY = visibleFrame.maxY - margin - size.height

        let x = maxX >= minX ? min(max(origin.x, minX), maxX) : visibleFrame.minX
        let y = maxY >= minY ? min(max(origin.y, minY), maxY) : visibleFrame.minY
        return CGPoint(x: x, y: y)
    }

    private func defaultOrigin(size: CGSize, visibleFrame: CGRect) -> CGPoint {
        let margin = Self.margin
        let x = max(visibleFrame.minX + margin, visibleFrame.maxX - margin - size.width)
        return CGPoint(x: x, y: visibleFrame.minY + margin)
    }

    static func screenUUID(for screen: NSScreen) -> String? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }
        let displayID = CGDirectDisplayID(number.uint32Value)
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(displayID) else { return nil }
        return CFUUIDCreateString(nil, uuid.takeRetainedValue()) as String
    }
}
