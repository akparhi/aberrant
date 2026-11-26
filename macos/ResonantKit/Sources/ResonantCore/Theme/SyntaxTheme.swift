public struct SyntaxTheme: Equatable, Sendable {
    public enum Token: Sendable {
        case plain, keyword, string, number, comment, type, function, variable, member, constant, operatorSymbol, punctuation
    }

    public let background: ThemeColor
    public let foreground: ThemeColor
    private let colors: [Token: ThemeColor]

    public init(background: ThemeColor, foreground: ThemeColor, colors: [Token: ThemeColor]) {
        self.background = background
        self.foreground = foreground
        self.colors = colors
    }

    public subscript(_ token: Token) -> ThemeColor {
        colors[token] ?? foreground
    }
}
