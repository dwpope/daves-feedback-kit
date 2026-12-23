import Foundation

/// The soft light behind the framed picture, taken from the picture itself: each part of the backdrop glows with
/// the colours nearest to it. Apart from the views so it can be tested.
enum KitGlow {
    struct Colour: Equatable, Sendable {
        var red, green, blue: Double

        /// WCAG relative luminance.
        var luminance: Double {
            func linear(_ value: Double) -> Double {
                value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        }
    }

    /// The colour behind everything, and all there is behind a black screen.
    static let backdrop = Colour(red: 0.063, green: 0.067, blue: 0.078)
    /// The picture is read at this size, and the glow is made at the smaller one; blurring hides the steps.
    static let sampleColumns = 24, sampleRows = 48
    static let columns = 8, rows = 16

    /// White words on it keep at least 7:1 contrast (1.05 / (0.09 + 0.05) = 7.5).
    private static let brightest = 0.09
    private static let strength = 0.7
    /// How far a colour reaches, as a share of the screen's width and height.
    private static let reach = 0.25
    /// What a grey pixel counts for beside a vivid one, so a small bright figure on black still shows.
    private static let greyWeight = 0.05

    /// `samples` and the result run row by row from the top left.
    static func colours(from samples: [Colour]) -> [Colour] {
        guard samples.count == sampleColumns * sampleRows else {
            return Array(repeating: backdrop, count: columns * rows)
        }
        let across = falloff(from: columns, to: sampleColumns), down = falloff(from: rows, to: sampleRows)
        let vividness = samples.map { max($0.red, $0.green, $0.blue) - min($0.red, $0.green, $0.blue) + greyWeight }
        var result: [Colour] = []
        result.reserveCapacity(columns * rows)
        for row in 0..<rows {
            for column in 0..<columns {
                var red = 0.0, green = 0.0, blue = 0.0, total = 0.0
                for y in 0..<sampleRows {
                    for x in 0..<sampleColumns {
                        let index = y * sampleColumns + x
                        let weight = down[row][y] * across[column][x] * vividness[index]
                        red += samples[index].red * weight
                        green += samples[index].green * weight
                        blue += samples[index].blue * weight
                        total += weight
                    }
                }
                let scale = strength / total
                result.append(dimmed(Colour(red: max(backdrop.red, red * scale),
                                            green: max(backdrop.green, green * scale),
                                            blue: max(backdrop.blue, blue * scale))))
            }
        }
        return result
    }

    private static func falloff(from count: Int, to samples: Int) -> [[Double]] {
        (0..<count).map { index in
            let here = (Double(index) + 0.5) / Double(count)
            return (0..<samples).map { sample in
                let away = ((Double(sample) + 0.5) / Double(samples) - here) / reach
                return exp(-away * away / 2)
            }
        }
    }

    /// The same colour, no brighter than white words can bear.
    private static func dimmed(_ colour: Colour) -> Colour {
        var colour = colour
        while colour.luminance > brightest {
            colour.red *= 0.95
            colour.green *= 0.95
            colour.blue *= 0.95
        }
        return colour
    }
}

#if canImport(UIKit)
import UIKit

extension KitGlow {
    /// A tiny picture of the glow, to be stretched over the backdrop and blurred. Nil if it can't be drawn.
    @MainActor
    static func image(from picture: UIImage) -> UIImage? {
        guard let source = picture.cgImage,
              let read = context(width: sampleColumns, height: sampleRows) else { return nil }
        read.interpolationQuality = .high
        read.draw(source, in: CGRect(x: 0, y: 0, width: sampleColumns, height: sampleRows))
        guard let bytes = read.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let samples = (0..<sampleRows * sampleColumns).map { index in
            let at = index / sampleColumns * read.bytesPerRow + index % sampleColumns * 4
            return Colour(red: Double(bytes[at]) / 255, green: Double(bytes[at + 1]) / 255, blue: Double(bytes[at + 2]) / 255)
        }
        guard let write = context(width: columns, height: rows),
              let out = write.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        for (index, colour) in colours(from: samples).enumerated() {
            let at = index / columns * write.bytesPerRow + index % columns * 4
            out[at] = UInt8((min(colour.red, 1) * 255).rounded())
            out[at + 1] = UInt8((min(colour.green, 1) * 255).rounded())
            out[at + 2] = UInt8((min(colour.blue, 1) * 255).rounded())
            out[at + 3] = 255
        }
        return write.makeImage().map { UIImage(cgImage: $0) }
    }

    private static func context(width: Int, height: Int) -> CGContext? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                         bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    }
}
#endif
