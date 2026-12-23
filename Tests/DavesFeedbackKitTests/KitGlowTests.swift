import Testing
@testable import DavesFeedbackKit

struct KitGlowTests {
    private typealias Colour = KitGlow.Colour
    private let black = KitGlow.Colour(red: 0, green: 0, blue: 0)
    private let blue = KitGlow.Colour(red: 0.25, green: 0.55, blue: 1)

    private func screen(_ fill: KitGlow.Colour, _ change: (Int, Int) -> KitGlow.Colour? = { _, _ in nil }) -> [KitGlow.Colour] {
        (0..<KitGlow.sampleRows).flatMap { row in
            (0..<KitGlow.sampleColumns).map { column in change(column, row) ?? fill }
        }
    }

    @Test func aBlackScreenGivesThePlainBackdrop() {
        let glow = KitGlow.colours(from: screen(black))
        #expect(glow.count == KitGlow.columns * KitGlow.rows)
        #expect(glow.allSatisfy { $0 == KitGlow.backdrop })
    }

    @Test func aSmallBrightFigureOnBlackStillShows() {
        let glow = KitGlow.colours(from: screen(black) { column, row in
            (11...12).contains(column) && (18...26).contains(row) ? blue : nil
        })
        let beside = glow[(KitGlow.rows / 2) * KitGlow.columns]
        #expect(beside.blue > KitGlow.backdrop.blue + 0.03)
        #expect(beside.blue > beside.red)
    }

    @Test func eachColourGlowsOnItsOwnSide() {
        let red = Colour(red: 1, green: 0.1, blue: 0.1)
        let glow = KitGlow.colours(from: screen(black) { column, _ in
            column < 6 ? red : (column >= KitGlow.sampleColumns - 6 ? blue : nil)
        })
        let left = glow[0], right = glow[KitGlow.columns - 1]
        #expect(left.red > left.blue && right.blue > right.red)
    }

    @Test func whiteWordsStayReadableOverTheBrightestScreens() {
        for fill in [Colour(red: 1, green: 1, blue: 1), Colour(red: 1, green: 1, blue: 0), Colour(red: 0, green: 1, blue: 0)] {
            for colour in KitGlow.colours(from: screen(fill)) {
                #expect(1.05 / (colour.luminance + 0.05) >= 7)
            }
        }
    }

    @Test func theWrongNumberOfColoursGivesThePlainBackdrop() {
        #expect(KitGlow.colours(from: []).allSatisfy { $0 == KitGlow.backdrop })
    }
}
