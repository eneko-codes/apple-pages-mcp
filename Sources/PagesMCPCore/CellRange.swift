import Foundation

public struct CellRange: Sendable, Equatable {
    public let firstColumn: Int
    public let firstRow: Int
    public let lastColumn: Int
    public let lastRow: Int

    public var columnCount: Int { lastColumn - firstColumn + 1 }
    public var rowCount: Int { lastRow - firstRow + 1 }
    public var cellCount: Int { columnCount * rowCount }

    public var name: String {
        let first = Self.address(column: firstColumn, row: firstRow)
        return cellCount == 1 ? first : first + ":" + Self.address(column: lastColumn, row: lastRow)
    }

    public static let longestColumnLetters = 3
    public static let largestRow = 1_000_000

    public static func address(column: Int, row: Int) -> String {
        var letters = ""
        var remaining = column
        while remaining > 0 {
            let digit = (remaining - 1) % 26
            letters = String(UnicodeScalar(UInt8(65 + digit))) + letters
            remaining = (remaining - 1) / 26
        }
        return "\(letters)\(row)"
    }

    private static func parse(_ text: Substring) -> (column: Int, row: Int)? {
        let letters = text.prefix { $0.isASCII && $0.isLetter }
        let digits = text.dropFirst(letters.count)
        guard
            (1...longestColumnLetters).contains(letters.count),
            !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }),
            let row = Int(digits), (1...largestRow).contains(row)
        else { return nil }
        let column = letters.uppercased().unicodeScalars.reduce(0) { $0 * 26 + Int($1.value) - 64 }
        return (column, row)
    }

    public init?(_ text: String) {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2, let first = Self.parse(parts[0]) else { return nil }
        let last = parts.count == 2 ? Self.parse(parts[1]) : first
        guard let last else { return nil }
        firstColumn = min(first.column, last.column)
        lastColumn = max(first.column, last.column)
        firstRow = min(first.row, last.row)
        lastRow = max(first.row, last.row)
    }

    public func cellAddresses() -> [String] {
        (firstRow...lastRow).flatMap { row in
            (firstColumn...lastColumn).map { Self.address(column: $0, row: row) }
        }
    }
}
