import Foundation

/// Tables as text: lines them up, goes from cell to cell, adds and removes rows and columns.
/// Reads the lines by itself, so that nothing in them can get lost, also cells that are too many.
public struct TableWork {
    /// More than this is not lined up while writing.
    public static let most = 5_000
    private static let widest = 80

    struct Row { var prefix: String; var cells: [String]; var end: String }
    private(set) var rows: [Row] = []
    private var aligns: [Align] = []
    let range: Range<Int>
    /// The cell in which the selection begins. The second row is the line of dashes.
    public private(set) var row = 0, column = 0

    /// `lines` are the places where the rows of the table begin, behind quotes and spaces, and where they end.
    public init?(_ s: NSString, _ lines: [Range<Int>], at place: Int) {
        guard lines.count >= 2, let first = lines.first, let last = lines.last else { return nil }
        range = first.lowerBound..<last.upperBound
        for (n, l) in lines.enumerated() {
            let text = s.substring(with: NSRange(location: l.lowerBound, length: l.count)), before = n == 0 ? "" : s.substring(with: NSRange(location: lines[n - 1].upperBound, length: l.lowerBound - lines[n - 1].upperBound))
            let (cells, starts) = Self.split(text)
            rows.append(Row(prefix: before, cells: cells, end: ""))
            if place >= l.lowerBound, place <= l.upperBound {
                row = n
                column = max(0, (starts.lastIndex { l.lowerBound + $0 <= place } ?? 0))
            }
        }
        aligns = rows[1].cells.map { c in
            switch (c.hasPrefix(":"), c.hasSuffix(":")) { case (true, true) where c.count > 1: .centre; case (true, _): .left; case (_, true): .right; default: .none }
        }
        guard !aligns.isEmpty, rows[1].cells.allSatisfy({ $0.contains("-") && $0.allSatisfy { $0 == "-" || $0 == ":" } }) else { return nil }
    }
    /// The rows of a table block, for `init`.
    public static func lines(_ s: NSString, _ b: Block, _ base: Int) -> [Range<Int>] {
        var out: [Range<Int>] = []
        for (n, r) in b.children.enumerated() {
            let l = Writing.line(s, at: base + r.range.lowerBound)
            out.append(base + r.range.lowerBound..<l.end)
            if n == 0 {
                // The line of dashes is no row of its own
                var a = 0, e = 0, c = 0
                s.getLineStart(&a, end: &e, contentsEnd: &c, for: NSRange(location: l.end, length: 0))
                let d = Writing.line(s, at: e), u = Array(d.text.utf16)
                // Behind quotes and spaces: dashes, colons and bars from here to the end
                var k = u.count
                while k > 0, [45, 58, 124, 32, 9].contains(u[k - 1]) { k -= 1 }
                while k < u.count, u[k] == 32 || u[k] == 9 { k += 1 }
                out.append(d.start + k..<d.end)
            }
        }
        return out
    }
    public var isSmall: Bool { rows.reduce(0) { $0 + $1.cells.count } <= Self.most }

    /// The cells of a line, and where each begins. Only a backslash keeps a bar from parting cells.
    static func split(_ s: String) -> ([String], [Int]) {
        let u = Array(s.utf16)
        var cells: [String] = [], starts: [Int] = [], k = 0, from = 0
        func isSpace(_ c: UInt16) -> Bool { c == 32 || c == 9 || c == 11 || c == 12 }
        while k < u.count, isSpace(u[k]) { k += 1 }
        if k < u.count, u[k] == 124 { k += 1 }
        from = k
        func add(_ to: Int) {
            var a = from, b = to
            while a < b, isSpace(u[a]) { a += 1 }
            while b > a, isSpace(u[b - 1]) { b -= 1 }
            cells.append(String(decoding: u[a..<b], as: UTF16.self)); starts.append(from)
        }
        while k < u.count {
            if u[k] == 92, k + 1 < u.count { k += 2; continue }
            if u[k] == 124 { add(k); from = k + 1 }
            k += 1
        }
        if u[min(from, u.count)...].contains(where: { !isSpace($0) }) || cells.isEmpty { add(u.count) }
        return (cells, starts)
    }

    /// How wide a text is in a font with one width. Chinese, Japanese and Korean signs and pictures take two places.
    static func width(_ s: String) -> Int {
        var n = 0
        for c in s {
            guard let f = c.unicodeScalars.first else { continue }
            let v = f.value
            n += (0x1100...0x115F).contains(v) || (0x2E80...0xA4CF).contains(v) || (0xAC00...0xD7A3).contains(v) || (0xF900...0xFAFF).contains(v) || (0xFE30...0xFE6F).contains(v) || (0xFF00...0xFF60).contains(v) || (0x1F300...0x1FAFF).contains(v) || (0x20000...0x3FFFD).contains(v) ? 2 : 1
        }
        return n
    }

    /// The whole table lined up. The words of one cell are selected.
    private func written(row: Int, column: Int) -> Edit {
        let columns = rows.map(\.cells.count).max() ?? 0
        var wide = [Int](repeating: 3, count: columns)
        for (n, r) in rows.enumerated() where n != 1 { for (k, c) in r.cells.enumerated() { wide[k] = max(wide[k], min(Self.width(c), Self.widest)) } }
        var out = "", select = 0..<0
        for (n, r) in rows.enumerated() {
            out += r.prefix + "|"
            // Never more dashes than before: their number decides whether it is a table
            for k in 0..<(n == 1 ? aligns.count : max(r.cells.count, aligns.count)) {
                let a = k < aligns.count ? aligns[k] : .none
                if n == 1 {
                    let w = wide[k]
                    out += " " + (a == .left || a == .centre ? ":" : "-") + String(repeating: "-", count: w - 2) + (a == .right || a == .centre ? ":" : "-") + " |"
                    continue
                }
                let c = k < r.cells.count ? r.cells[k] : "", room = max(0, wide[k] - Self.width(c)), left = a == .right ? room : a == .centre ? room / 2 : 0
                out += " " + String(repeating: " ", count: left)
                if n == row, k == column { let at = range.lowerBound + out.utf16.count; select = at..<at + c.utf16.count }
                out += c + String(repeating: " ", count: room - left) + " |"
            }
        }
        return Edit(range, out, select: select)
    }

    public func aligned() -> Edit { written(row: row == 1 ? 0 : row, column: column) }

    /// To the next cell, or the one before. After the last cell comes a new row.
    public mutating func move(back: Bool) -> Edit {
        var r = row == 1 ? (back ? 0 : 2) : row, c = row == 1 ? (back ? aligns.count - 1 : 0) : column + (back ? -1 : 1)
        if c >= aligns.count { c = 0; r += 1 }
        if c < 0 { if r == 0 { c = 0 } else { c = aligns.count - 1; r -= 1 } }
        if r == 1 { r += back ? -1 : 1 }
        if r >= rows.count { addRow(rows.count) }
        return written(row: r, column: c)
    }
    /// To the cell below. nil in an empty last row: there writing goes on after the table.
    public mutating func down() -> Edit {
        let r = row < 2 ? 2 : row + 1
        if r >= rows.count { addRow(rows.count) }
        return written(row: r, column: min(column, aligns.count - 1))
    }
    public var isOnEmptyLast: Bool { row == rows.count - 1 && row > 1 && rows[row].cells.allSatisfy(\.isEmpty) }
    /// Takes the empty last row away and leaves the table.
    public func left(_ end: LineEnd) -> Edit {
        let p = rows[row].prefix, quote = String(p.drop { $0 == "\r" || $0 == "\n" || $0 == "\r\n" })
        let from = range.upperBound - rowLength, isNested = !quote.isEmpty
        let t = isNested ? end.rawValue + quote : end.rawValue
        return Edit(from..<range.upperBound, t, select: from + t.utf16.count..<from + t.utf16.count)
    }
    private var rowLength = 0
    public mutating func measure(_ lines: [Range<Int>]) { if lines.count > 1 { rowLength = lines[lines.count - 1].upperBound - lines[lines.count - 2].upperBound } }

    private mutating func addRow(_ at: Int) { rows.insert(Row(prefix: rows[at > 1 ? at - 1 : 1].prefix, cells: Array(repeating: "", count: aligns.count), end: ""), at: at) }

    public enum Step: Sendable { case rowAbove, rowBelow, columnBefore, columnAfter, deleteRow, deleteColumn, left, centre, right }
    /// nil when it cannot be done, like deleting the head.
    public mutating func apply(_ step: Step) -> Edit? {
        let c = min(column, aligns.count - 1)
        switch step {
        case .rowAbove: if row < 2 { return nil }; addRow(row); return written(row: row, column: 0)
        case .rowBelow: let r = max(row, 1) + 1; addRow(r); return written(row: r, column: 0)
        case .columnBefore, .columnAfter:
            guard aligns.count < Limit.columns else { return nil }
            let k = step == .columnBefore ? c : c + 1
            for n in rows.indices { while rows[n].cells.count < k { rows[n].cells.append("") }; rows[n].cells.insert(n == 1 ? "---" : "", at: k) }
            aligns.insert(.none, at: k)
            return written(row: row == 1 ? 0 : row, column: k)
        case .deleteRow:
            guard row > 1 else { return nil }
            rows.remove(at: row)
            return written(row: row < rows.count ? row : row > 2 ? row - 1 : 0, column: c)
        case .deleteColumn:
            guard aligns.count > 1 else { return nil }
            for n in rows.indices where c < rows[n].cells.count { rows[n].cells.remove(at: c) }
            aligns.remove(at: c)
            return written(row: row == 1 ? 0 : row, column: min(c, aligns.count - 1))
        case .left, .centre, .right:
            let a: Align = step == .left ? .left : step == .centre ? .centre : .right
            aligns[c] = aligns[c] == a ? .none : a
            return aligned()
        }
    }

    /// A new table with a head and two rows.
    public static func new(columns: Int = 3, rows: Int = 2, end: LineEnd) -> String {
        let line = "|" + String(repeating: "     |", count: columns)
        return ([line, "|" + String(repeating: " --- |", count: columns)] + Array(repeating: line, count: rows)).joined(separator: end.rawValue)
    }
}
