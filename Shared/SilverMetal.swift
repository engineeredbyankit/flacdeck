import SwiftUI

/// The brushed light silver of FlacDeck's cards, in its windows and on the desktop widget.
enum SilverMetal {
    /// From the top left to the bottom right. On a bright window it's a shade deeper, so a card
    /// stands out there too.
    static func stops(onDark: Bool) -> [Gradient.Stop] {
        onDark ? darkStops : lightStops
    }

    private static let darkStops: [Gradient.Stop] = [
        .init(color: Color(hex: 0xECEEF2), location: 0),
        .init(color: Color(hex: 0xCDD1D8), location: 0.42),
        .init(color: Color(hex: 0xB7BCC5), location: 0.78),
        .init(color: Color(hex: 0xC6CAD2), location: 1),
    ]
    private static let lightStops: [Gradient.Stop] = [
        .init(color: Color(hex: 0xE2E5EA), location: 0),
        .init(color: Color(hex: 0xCCD0D8), location: 0.45),
        .init(color: Color(hex: 0xBDC2CC), location: 0.8),
        .init(color: Color(hex: 0xC9CDD5), location: 1),
    ]

    /// Fine horizontal lines, lighter and darker, like on brushed metal. Made once.
    static let grain: CGImage? = {
        let width = 256, height = 192
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        var random = SystemRandomNumberGenerator()
        for y in 0..<height {
            let line = Double.random(in: -1...1, using: &random)
            var drift = 0.0
            for x in 0..<width {
                drift = drift * 0.96 + Double.random(in: -0.12...0.12, using: &random)
                let value = min(max(line * 0.75 + drift, -1), 1)
                let alpha = UInt8(abs(value) * 11)
                let index = (y * width + x) * 4
                let shade = value > 0 ? alpha : 0
                pixels[index] = shade
                pixels[index + 1] = shade
                pixels[index + 2] = shade
                pixels[index + 3] = alpha
            }
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let data = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: data, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }()
}
