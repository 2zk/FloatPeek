import AppKit
import ApplicationServices

/// 前面のアプリで文字を入力している位置を、アクセシビリティ API で求める
@MainActor
enum CaretLocator {
    /// ポップアップを出す基準の矩形（AppKit のグローバル座標）。
    /// キャレット → 入力欄 → マウス位置の順に、取れたものを使う
    static func anchorRect() -> CGRect {
        let primaryScreenHeight = NSScreen.screens.first?.frame.height ?? 0
        if let axRect = caretRectInAXCoordinates() ?? focusedElementRectInAXCoordinates() {
            return cocoaRect(fromAXRect: axRect, primaryScreenHeight: primaryScreenHeight)
        }

        let mouseLocation = NSEvent.mouseLocation
        return CGRect(x: mouseLocation.x, y: mouseLocation.y, width: 0, height: 0)
    }

    // MARK: - 座標の計算

    /// AX の座標（主画面の左上が原点、下向きが正）を AppKit の座標（主画面の左下が原点、上向きが正）にする
    nonisolated static func cocoaRect(fromAXRect rect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(
            x: rect.minX,
            y: primaryScreenHeight - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }

    /// 基準の下にパネルを置く。下に収まらなければ上へ、横は画面内に収める
    nonisolated static func panelOrigin(
        anchor: CGRect,
        panelSize: CGSize,
        visibleFrame: CGRect,
        gap: CGFloat = 4
    ) -> CGPoint {
        var y = anchor.minY - gap - panelSize.height
        if y < visibleFrame.minY {
            let above = anchor.maxY + gap
            y = above + panelSize.height <= visibleFrame.maxY
                ? above
                : visibleFrame.minY
        }
        y = min(max(y, visibleFrame.minY), max(visibleFrame.maxY - panelSize.height, visibleFrame.minY))

        let maxX = max(visibleFrame.maxX - panelSize.width, visibleFrame.minX)
        let x = min(max(anchor.minX, visibleFrame.minX), maxX)
        return CGPoint(x: x, y: y)
    }

    /// 基準の位置を含む画面。どこにも含まれなければ主画面
    static func screen(containing anchor: CGRect) -> NSScreen? {
        let point = CGPoint(x: anchor.midX, y: anchor.midY)
        return NSScreen.screens.first { $0.frame.contains(point) }
            ?? NSScreen.screens.first { $0.frame.intersects(anchor) }
            ?? NSScreen.main
    }

    // MARK: - アクセシビリティ API

    /// 応答しないアプリで待ち続けないよう、問い合わせの待ち時間を短くする
    private static let messagingTimeout: Float = 0.2

    private static func focusedElement() -> AXUIElement? {
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, messagingTimeout)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            systemWide,
            kAXFocusedUIElementAttribute as CFString,
            &value
        ) == .success,
            let value,
            CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return nil
        }
        let element = value as! AXUIElement
        AXUIElementSetMessagingTimeout(element, messagingTimeout)
        return element
    }

    private static func caretRectInAXCoordinates() -> CGRect? {
        guard let element = focusedElement() else {
            return nil
        }

        var rangeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            element,
            kAXSelectedTextRangeAttribute as CFString,
            &rangeValue
        ) == .success,
            let rangeValue,
            CFGetTypeID(rangeValue) == AXValueGetTypeID() else {
            return nil
        }

        var range = CFRange()
        guard AXValueGetValue(rangeValue as! AXValue, .cfRange, &range) else {
            return nil
        }

        if let rect = bounds(for: range, in: element) {
            return rect
        }

        // 選択の長さが 0 だと矩形を返さないアプリがあるので、直前の1文字の右端を使う
        guard range.location > 0,
              let previousCharacter = bounds(for: CFRange(location: range.location - 1, length: 1), in: element) else {
            return nil
        }
        return CGRect(x: previousCharacter.maxX, y: previousCharacter.minY, width: 0, height: previousCharacter.height)
    }

    private static func bounds(for range: CFRange, in element: AXUIElement) -> CGRect? {
        var range = range
        guard let rangeValue = AXValueCreate(.cfRange, &range) else {
            return nil
        }

        var boundsValue: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXBoundsForRangeParameterizedAttribute as CFString,
            rangeValue,
            &boundsValue
        ) == .success,
            let boundsValue,
            CFGetTypeID(boundsValue) == AXValueGetTypeID() else {
            return nil
        }

        var rect = CGRect.zero
        guard AXValueGetValue(boundsValue as! AXValue, .cgRect, &rect),
              rect.height > 0,
              rect.origin != .zero else {
            return nil
        }
        return rect
    }

    /// キャレットが取れない入力欄では、入力欄の左下を基準にする
    private static func focusedElementRectInAXCoordinates() -> CGRect? {
        guard let element = focusedElement(),
              let position: CGPoint = attributeValue(kAXPositionAttribute, of: element, type: .cgPoint, initial: .zero),
              let size: CGSize = attributeValue(kAXSizeAttribute, of: element, type: .cgSize, initial: .zero),
              size.width > 0, size.height > 0 else {
            return nil
        }
        // 大きな入力欄（エディタ全体など）の下端だと遠すぎるので、高さは1行ぶんに抑える
        return CGRect(x: position.x, y: position.y, width: size.width, height: min(size.height, 24))
    }

    private static func attributeValue<Value>(
        _ attribute: String,
        of element: AXUIElement,
        type: AXValueType,
        initial: Value
    ) -> Value? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let value,
              CFGetTypeID(value) == AXValueGetTypeID() else {
            return nil
        }
        var result = initial
        guard AXValueGetValue(value as! AXValue, type, &result) else {
            return nil
        }
        return result
    }
}
