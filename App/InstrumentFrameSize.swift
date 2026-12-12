import Foundation

struct InstrumentFrameSize: Equatable, Sendable, CustomStringConvertible {
    let width: Int
    let height: Int

    var description: String { "\(width)×\(height)" }

    func fittedRect(for source: CGSize) -> CGRect {
        let canvasWidth = CGFloat(width), canvasHeight = CGFloat(height)
        let scale = min(canvasWidth / source.width, canvasHeight / source.height)
        let w = source.width * scale, h = source.height * scale
        return CGRect(x: (canvasWidth - w) / 2, y: (canvasHeight - h) / 2, width: w, height: h)
    }
}
