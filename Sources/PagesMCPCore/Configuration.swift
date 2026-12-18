import Foundation

public enum Configuration {

    public static let offsetRange = 0...10_000_000

    public static let documentLimitRange = 1...50
    public static let defaultDocumentLimit = 10

    public static let templateLimitRange = 1...200
    public static let defaultTemplateLimit = 50

    public static let textRowLimitRange = 1...100
    public static let defaultTextRowLimit = 30

    public static let itemLimitRange = 1...100
    public static let defaultItemLimit = 30

    public static let windowLimitRange = 1...50
    public static let defaultWindowLimit = 10

    public static let cellLimitRange = 1...200
    public static let defaultCellLimit = 40

    public static let writeCellLimit = 200

    public static let maxCharactersRange = 1...(ToolStandard.longestResult / 2)
    public static let defaultMaxCharacters = ToolStandard.usualPage

    public static let rowFieldWidth = 200
    public static let labelWidth = 60
    public static let sortedValuesShown = 30
    public static let objectTextWidth = 500

    public static let copiesRange = 1...9999
    public static let sheetLayoutRange = 1...16

    public static let sizeRange = 0.0...100_000.0

    public static let callTimeout = Duration.seconds(120)
    public static let eventTimeout = Duration.seconds(30)
    public static let openWait = Duration.seconds(45)
    public static let readBudget = Duration.seconds(60)
}
