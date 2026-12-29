// MARK: - PreviewPanelLayout.swift

import CoreGraphics

/// Places the preview panel beside the open menus. Coordinates have their origin at the bottom left.
enum PreviewPanelLayout {
    /// Space between the menus and the panel, and between the panel and the edge of the screen.
    static let gap: CGFloat = 8

    /// `menuSpan`: horizontal extent of all open menus. The panel goes to their right, else to
    /// their left; if it fits on neither side, it goes to the edge of the wider side and covers part of
    /// the menus. It is centered on `pointerY` as far as the screen allows.
    static func frame(
        size: CGSize, menuSpan: ClosedRange<CGFloat>, pointerY: CGFloat, screen: CGRect
    ) -> CGRect {
        let bounds = screen.insetBy(dx: gap, dy: gap)
        let right = menuSpan.upperBound + gap
        let left = menuSpan.lowerBound - gap - size.width
        let x: CGFloat
        if right + size.width <= bounds.maxX {
            x = right
        } else if left >= bounds.minX {
            x = left
        } else {
            let isRightWider = screen.maxX - menuSpan.upperBound >= menuSpan.lowerBound - screen.minX
            x = isRightWider ? bounds.maxX - size.width : bounds.minX
        }
        let y = max(bounds.minY, min(pointerY - size.height / 2, bounds.maxY - size.height))
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }
}
