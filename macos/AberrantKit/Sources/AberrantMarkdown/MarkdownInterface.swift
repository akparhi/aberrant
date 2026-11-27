import MarkdownUI
import AberrantCore
import SwiftUI

/// Renders markdown in the type scale the mocks use for PR descriptions, comments and notes: Inter 14.5 pt
/// paragraphs on 21 pt lines, 18 pt list and table lines, JetBrains Mono 13.5 pt code, 6 pt between blocks,
/// drawn bullets and checkboxes.
/// AberrantUI bundles both fonts and registers them on first `TextStyle` use, so host this view under one.
public struct MarkdownView: View {
    private let markdown: String
    private let chrome: ChromeTheme
    private let paragraphLine: CGFloat
    @Environment(\.lineSpacing) private var callerLineSpacing

    /// MarkdownUI resets the inherited foreground style, so colours come from `chrome` instead.
    /// Before macOS 26 a caller's `.lineSpacing` sets the paragraph leading.
    /// `paragraphLine` is the pen.dev line box of one paragraph line: 21 pt for PR descriptions (line height 1.45), 20 for comments (1.4).
    public init(markdown: String, chrome: ChromeTheme, paragraphLine: CGFloat = 21) {
        self.markdown = markdown
        self.chrome = chrome
        self.paragraphLine = paragraphLine
    }

    private enum Metric {
        static let bodySize: CGFloat = 14.5
        static let codeSize: CGFloat = 13.5
        /// pen.dev line boxes: Inter 14.5 to 18, Inter 18 to 22, Inter 16 to 19.
        static let bodyLine: CGFloat = 18
        static let title1Line: CGFloat = 22
        static let titleLine: CGFloat = 19
        static let blockGap: CGFloat = 6
        static let headingGap: CGFloat = 8
        /// The mocks type bullets as "•  ", 16.3 pt of Inter 14.5, so item text starts there.
        static let markerWidth: CGFloat = 16.3
        /// The gap MarkdownUI's list Label puts between marker and text; marker frames subtract it.
        static let labelSpacing: CGFloat = 8
        static let bulletSize: CGFloat = 4
        static let doneMarkerWidth: CGFloat = 21
        static let openMarkerWidth: CGFloat = 20
        static let bulletInset: CGFloat = 1.5
        static let checkedBoxSize: CGFloat = 13
        static let openBoxSize: CGFloat = 12
    }

    /// MarkdownUI margins take only em and rem units; rem is the 14.5 pt body size set at the root.
    private func points(_ value: CGFloat) -> RelativeSize { .rem(value / Metric.bodySize) }

    /// Leading added around paragraph lines; zero where `lineBox` gives each line its full height.
    private var leading: CGFloat {
        if #available(macOS 26, *) { return 0 }
        // Before macOS 26, paragraphs set AppKit's 18 pt Inter line and add the rest as spacing.
        return callerLineSpacing > 0 ? callerLineSpacing : paragraphLine - Metric.bodyLine
    }

    private var text: Color { chrome.mutedForeground.color }
    private var strong: Color { chrome.strongForeground.color }
    private var faint: Color { chrome.faintForeground.color }
    private var wash: Color { chrome.wash.color }

    public var body: some View {
        Markdown(markdown)
            .markdownTextStyle {
                FontFamily(.custom(FontName.text))
                FontSize(Metric.bodySize)
                ForegroundColor(text)
            }
            .markdownTextStyle(\.strong) {
                ForegroundColor(strong)
                ExactFont(family: FontName.strong)
            }
            .markdownTextStyle(\.emphasis) {
                ExactFont(italic: true)
            }
            .markdownTextStyle(\.code) {
                ForegroundColor(strong)
                BackgroundColor(wash)
                ExactFont(family: FontName.code, size: Metric.codeSize)
            }
            .markdownTextStyle(\.link) {
                ForegroundColor(chrome.accent.color)
            }
            .markdownBlockStyle(\.heading1) { heading($0, size: 18, font: FontName.title).lineBox(Metric.title1Line) }
            .markdownBlockStyle(\.heading2) { heading($0, size: 16, font: FontName.strong).lineBox(Metric.titleLine) }
            .markdownBlockStyle(\.heading3) { heading($0, size: 16, font: FontName.strong).lineBox(Metric.titleLine) }
            .markdownBlockStyle(\.heading4) { heading($0, size: 16, font: FontName.strong).lineBox(Metric.titleLine) }
            .markdownBlockStyle(\.heading5) { heading($0, size: 16, font: FontName.strong).lineBox(Metric.titleLine) }
            .markdownBlockStyle(\.heading6) { heading($0, size: 16, font: FontName.strong).lineBox(Metric.titleLine) }
            .markdownBlockStyle(\.paragraph) { configuration in
                configuration.label
                    .markdownTextStyle { ExactFont(size: Metric.bodySize) }
                    .fixedSize(horizontal: false, vertical: true)
                    .lineSpacing(leading)
                    // The mock's 1.45 line height leaves half its leading under the last line. Blocks
                    // keep only a top margin so that leading and the next block's margin add to one 6 pt gap.
                    .padding(.bottom, leading / 2)
                    .markdownMargin(top: points(Metric.blockGap - leading / 2), bottom: .zero)
            }
            .markdownBlockStyle(\.listItem) { configuration in
                configuration.label
                    .lineBox(Metric.bodyLine)
                    .markdownMargin(top: points(Metric.blockGap - leading / 2))
            }
            .markdownBulletedListMarker(BlockStyle { _ in
                Circle()
                    .fill(text)
                    .frame(width: Metric.bulletSize, height: Metric.bulletSize)
                    .padding(.leading, Metric.bulletInset)
                    .frame(width: Metric.markerWidth - Metric.labelSpacing, alignment: .leading)
            })
            .markdownTaskListMarker(BlockStyle { configuration in
                checkbox(done: configuration.isCompleted)
                    .frame(width: (configuration.isCompleted ? Metric.doneMarkerWidth : Metric.openMarkerWidth) - Metric.labelSpacing,
                           alignment: .leading)
            })
            .markdownBlockStyle(\.codeBlock) { configuration in
                ScrollView(.horizontal) {
                    configuration.label
                        .fixedSize(horizontal: true, vertical: false)
                        .markdownTextStyle {
                            FontFamily(.custom(FontName.code))
                            FontSize(Metric.codeSize)
                            ForegroundColor(strong)
                        }
                        .padding(10)
                }
                .background(wash, in: RoundedRectangle(cornerRadius: 6))
                .lineBox(Metric.bodyLine)
                .markdownMargin(top: points(Metric.blockGap), bottom: .zero)
            }
            .markdownBlockStyle(\.table) { configuration in
                configuration.label
                    .fixedSize(horizontal: false, vertical: true)
                    .lineBox(Metric.bodyLine)
                    .markdownMargin(top: points(Metric.blockGap), bottom: .zero)
            }
            .markdownBlockStyle(\.tableCell) { configuration in
                // MarkdownUI's basic header row sets FontWeight, which a custom font named by PostScript name ignores.
                configuration.label
                    .markdownTextStyle { ExactFont(family: configuration.row == 0 ? FontName.strong : nil, size: Metric.bodySize) }
                    .fixedSize(horizontal: false, vertical: true)
                    .relativeLineSpacing(.em(0.15))
                    .relativePadding(.horizontal, length: .em(0.72))
                    .relativePadding(.vertical, length: .em(0.35))
            }
            .markdownTableBorderStyle(.init(color: chrome.border.color))
            .markdownImageProvider(ImagePlaceholder(tint: faint, fill: wash))
            .markdownInlineImageProvider(ImagePlaceholder(tint: faint, fill: wash))
            .lineBox(paragraphLine)
    }

    private func heading(_ configuration: BlockConfiguration, size: CGFloat, font: String) -> some View {
        configuration.label
            .markdownMargin(top: points(Metric.headingGap), bottom: points(Metric.blockGap))
            .markdownTextStyle {
                FontFamily(.custom(font))
                FontSize(size)
                ForegroundColor(strong)
            }
    }

    @ViewBuilder
    private func checkbox(done: Bool) -> some View {
        if done {
            Image(systemName: "checkmark.square.fill")
                .resizable()
                .symbolRenderingMode(.palette)
                .foregroundStyle(chrome.background.color, chrome.success.color)
                .frame(width: Metric.checkedBoxSize, height: Metric.checkedBoxSize)
        } else {
            RoundedRectangle(cornerRadius: 3)
                .fill(chrome.background.color)
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(faint, lineWidth: 1.5))
                .frame(width: Metric.openBoxSize, height: Metric.openBoxSize)
        }
    }
}

/// PostScript names: a weight applied to a custom SwiftUI font by family name falls back to Helvetica.
private enum FontName {
    static let text = "Inter-Regular"
    static let strong = "Inter-SemiBold"
    static let title = "Inter-Bold"
    static let code = "JetBrainsMono-Regular"
}

/// MarkdownUI 2.4.1 rounds font sizes to whole points when it turns its `fontProperties` attribute into a font,
/// which would draw the mocks' 14.5 pt body at 15. This style makes the font itself at the exact size and moves the
/// properties to `ExactFontProperties`, so MarkdownUI finds nothing to round. Put it last: MarkdownUI's own font styles
/// (`FontFamily`, `FontSize`, `FontStyle`) applied after it, or inside a block that applied it, change nothing.
/// Body text passes its size because `Markdown` sets the root size through `@ScaledMetric`, which gives 15 at 1x.
private struct ExactFont: TextStyle {
    var family: String?
    var size: CGFloat?
    var italic = false

    func _collectAttributes(in attributes: inout AttributeContainer) {
        guard var properties = attributes[MarkdownUIFontProperties.self] ?? attributes[ExactFontProperties.self] else { return }
        if let family { properties.family = .custom(family) }
        if let size {
            properties.size = size
            properties.scale = 1
        }
        if italic { properties.style = .italic }
        attributes[MarkdownUIFontProperties.self] = nil
        attributes[ExactFontProperties.self] = properties
        attributes.font = properties.exactFont
    }
}

/// Aliases MarkdownUI's internal attribute by its name, the key `AttributeContainer` stores values under.
/// MarkdownTests fail if a MarkdownUI release renames it.
private enum MarkdownUIFontProperties: AttributedStringKey {
    typealias Value = FontProperties
    static let name = "fontProperties"
}

private enum ExactFontProperties: AttributedStringKey {
    typealias Value = FontProperties
    static let name = "aberrant.exactFontProperties"
}

private extension FontProperties {
    /// MarkdownUI's `Font.withProperties` without the rounding, limited to the variants this theme sets.
    var exactFont: Font {
        let points = size * scale
        var font: Font = switch family {
        case let .system(design): .system(size: points, design: design)
        case let .custom(name): .custom(name, fixedSize: points)
        }
        if familyVariant == .monospaced { font = font.monospaced() }
        if weight != .regular { font = font.weight(weight) }
        if style == .italic { font = font.italic() }
        return font
    }
}

private extension View {
    /// Every line exactly `points` tall, as pen.dev lays text out, and no caller spacing on top; macOS 26 and later.
    @ViewBuilder
    func lineBox(_ points: CGFloat) -> some View {
        if #available(macOS 26, *) {
            lineHeight(.exact(points: points)).lineSpacing(0)
        } else {
            self
        }
    }
}

private extension ThemeColor {
    var color: Color {
        Color(.sRGB, red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255, opacity: Double(alpha) / 255)
    }
}

private struct ImagePlaceholder: ImageProvider, InlineImageProvider {
    let tint: Color
    let fill: Color

    func makeImage(url _: URL?) -> some View {
        Label("Image not loaded", systemImage: "photo.fill")
            .font(.custom(FontName.text, fixedSize: 14.5))
            .foregroundStyle(tint)
            .padding(10)
            .background(fill, in: RoundedRectangle(cornerRadius: 6))
    }

    func image(with _: URL, label _: String) async throws -> Image {
        Image(systemName: "photo.fill")
    }
}
