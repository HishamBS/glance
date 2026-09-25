import CoreGraphics

enum PopupGeometry {
    static func clampedOrigin(
        anchor: CGRect,
        content: CGSize,
        screen: CGRect,
        margin: CGFloat
    ) -> CGPoint {
        let minimumX = screen.minX + margin
        let minimumY = screen.minY + margin
        let maximumX = max(minimumX, screen.maxX - margin - content.width)
        let maximumY = max(minimumY, screen.maxY - margin - content.height)

        let proposedX = anchor.midX - content.width / 2
        let proposedY = anchor.minY - content.height

        return CGPoint(
            x: min(max(proposedX, minimumX), maximumX),
            y: min(max(proposedY, minimumY), maximumY)
        )
    }
}
