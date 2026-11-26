import MarkdownUI
import ResonantCore
import SwiftUI

/// Renders markdown in the type scale the mocks use for PR descriptions, comments and notes:
/// 12 pt body at a 1.45 line height, 6 pt between blocks, drawn bullets and checkboxes.
public struct MarkdownView: View {
    private let markdown: String
    private let chrome: ChromeTheme
    @Environment(\.lineSpacing) private var callerLineSpacing

    /// MarkdownUI resets the inherited foreground style, so colours come from `chrome` instead.
    /// A caller's `.lineSpacing` overrides the 1.45 line height; font size is fixed at the mocks' 12 pt.
    public init(markdown: String, chrome: ChromeTheme) {
        self.markdown = markdown
        self.chrome = chrome
    }

    private enum Metric {
        static let bodySize: CGFloat = 12
        static let codeSize: CGFloat = 11
        static let lineSpacing: CGFloat = 2.4
        static let blockGap: CGFloat = 6
        static let headingGap: CGFloat = 8
        static let markerWidth: CGFloat = 14
        /// The gap MarkdownUI's list Label puts between marker and text; marker frames subtract it.
        static let labelSpacing: CGFloat = 8
        static let bulletSize: CGFloat = 4
        static let doneMarkerWidth: CGFloat = 21
        static let openMarkerWidth: CGFloat = 20
        static let bulletInset: CGFloat = 1.5
        static let checkedBoxSize: CGFloat = 13
        static let openBoxSize: CGFloat = 12
    }

    /// MarkdownUI margins take only em and rem units; rem is the 12 pt body size set at the root.
    private func points(_ value: CGFloat) -> RelativeSize { .rem(value / Metric.bodySize) }

    private var lineSpacing: CGFloat { callerLineSpacing > 0 ? callerLineSpacing : Metric.lineSpacing }

    private var text: Color { chrome.mutedForeground.color }
    private var strong: Color { chrome.strongForeground.color }
    private var faint: Color { chrome.faintForeground.color }
    private var wash: Color { chrome.wash.color }

    public var body: some View {
        Markdown(markdown)
            .markdownTextStyle {
                FontSize(Metric.bodySize)
                ForegroundColor(text)
            }
            .markdownTextStyle(\.strong) {
                FontWeight(.semibold)
                ForegroundColor(strong)
            }
            .markdownTextStyle(\.code) {
                FontFamilyVariant(.monospaced)
                FontSize(Metric.codeSize)
                ForegroundColor(strong)
                BackgroundColor(wash)
            }
            .markdownTextStyle(\.link) {
                ForegroundColor(chrome.accent.color)
            }
            .markdownBlockStyle(\.heading1) { heading($0, size: 15, weight: .bold) }
            .markdownBlockStyle(\.heading2) { heading($0, size: 13, weight: .semibold) }
            .markdownBlockStyle(\.heading3) { heading($0, size: 13, weight: .semibold) }
            .markdownBlockStyle(\.heading4) { heading($0, size: 13, weight: .semibold) }
            .markdownBlockStyle(\.heading5) { heading($0, size: 13, weight: .semibold) }
            .markdownBlockStyle(\.heading6) { heading($0, size: 13, weight: .semibold) }
            .markdownBlockStyle(\.paragraph) { configuration in
                configuration.label
                    .fixedSize(horizontal: false, vertical: true)
                    .lineSpacing(lineSpacing)
                    // The mock's 1.45 line height leaves half its leading under the last line. Blocks
                    // keep only a top margin so that leading and the next block's margin add to one 6 pt gap.
                    .padding(.bottom, lineSpacing / 2)
                    .markdownMargin(top: points(Metric.blockGap - lineSpacing / 2), bottom: .zero)
            }
            .markdownBlockStyle(\.listItem) { configuration in
                configuration.label.markdownMargin(top: points(Metric.blockGap - lineSpacing / 2))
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
                            FontFamilyVariant(.monospaced)
                            FontSize(Metric.codeSize)
                            ForegroundColor(strong)
                        }
                        .padding(10)
                }
                .background(wash, in: RoundedRectangle(cornerRadius: 6))
                .markdownMargin(top: points(Metric.blockGap), bottom: .zero)
            }
            .markdownBlockStyle(\.table) { configuration in
                configuration.label
                    .fixedSize(horizontal: false, vertical: true)
                    .markdownMargin(top: points(Metric.blockGap), bottom: .zero)
            }
            .markdownTableBorderStyle(.init(color: chrome.border.color))
            .markdownImageProvider(ImagePlaceholder(tint: faint, fill: wash))
            .markdownInlineImageProvider(ImagePlaceholder(tint: faint, fill: wash))
    }

    private func heading(_ configuration: BlockConfiguration, size: CGFloat, weight: Font.Weight) -> some View {
        configuration.label
            .markdownMargin(top: points(Metric.headingGap), bottom: points(Metric.blockGap))
            .markdownTextStyle {
                FontSize(size)
                FontWeight(weight)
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
            .font(.system(size: 12))
            .foregroundStyle(tint)
            .padding(10)
            .background(fill, in: RoundedRectangle(cornerRadius: 6))
    }

    func image(with _: URL, label _: String) async throws -> Image {
        Image(systemName: "photo.fill")
    }
}
