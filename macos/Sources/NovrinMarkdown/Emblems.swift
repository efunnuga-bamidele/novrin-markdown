import NovrinUI

extension Emblem {
    /// A sheet with a heading sign and lines of writing.
    static let markdown = Emblem(light: 0xB9FFF3, middle: 0x2AA195, dark: 0x0C4650, body: folded, marks: [
        .init("M82 74l-8 52M112 74l-8 52M64 90h58M60 110h58", stroke: 10),
        .init("M66 150h84M66 176h52", stroke: 11, opacity: 0.7),
    ])
}
