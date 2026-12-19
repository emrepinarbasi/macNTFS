import AppKit

/// A template image, rendered at the scale of the active menu bar.
enum BrandIcon {
    static let status: NSImage = {
        let image = NSImage(size: NSSize(width: 19, height: 18), flipped: true) { _ in
            drawStatus()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "MacNTFS"
        return image
    }()

    static func drawStatus() {
        let body = NSBezierPath()
        body.move(to: NSPoint(x: 0.5, y: 10.75))
        body.line(to: NSPoint(x: 2.45, y: 2.5))
        body.curve(to: NSPoint(x: 4.6, y: 1), controlPoint1: NSPoint(x: 2.7, y: 1.45), controlPoint2: NSPoint(x: 3.4, y: 1))
        body.line(to: NSPoint(x: 14.4, y: 1))
        body.curve(to: NSPoint(x: 16.55, y: 2.5), controlPoint1: NSPoint(x: 15.6, y: 1), controlPoint2: NSPoint(x: 16.3, y: 1.45))
        body.line(to: NSPoint(x: 18.5, y: 10.75))
        body.close()
        body.windingRule = .evenOdd
        for x in [5.5, 10.1] {
            for y in [2.55, 6.6] {
                body.appendRoundedRect(NSRect(x: x, y: y, width: 3.4, height: 2.85), xRadius: 0.28, yRadius: 0.28)
            }
        }
        NSColor.black.setFill()
        body.fill()
        let front = NSBezierPath(roundedRect: NSRect(x: 0.5, y: 12, width: 18, height: 5), xRadius: 1.8, yRadius: 1.8)
        front.windingRule = .evenOdd
        front.appendOval(in: NSRect(x: 14, y: 13.5, width: 2, height: 2))
        front.fill()
    }
}
