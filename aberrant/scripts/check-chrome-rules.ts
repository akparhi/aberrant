import { resolve } from "node:path";

const root = resolve(import.meta.dir, "../..");
const shortcutFiles = new Set([
  "AberrantMenu.swift", "ShortcutTooltip.swift", "PaletteCommandSource.swift", "AberrantPaletteView.swift",
  "PaletteTests.swift", "EmptyProjectView.swift", "EmptyProjectTests.swift",
]);
const swiftTokens = /(?<comment>\/\/[^\n]*|\/\*)|(?<literal>(?<hashes>#+)(?<quote>"""|")[\s\S]*?\k<quote>\k<hashes>|"""[\s\S]*?"""|"(?:\\[\s\S]|[^"\\\n])*")|[A-Za-z_][\w]*|[(){}\[\]]|\S/g;
const modifierGlyph = /[⌘⇧⌥⌃]|\\#*u\{(?:2318|21e7|2325|2303)\}/i;

function checkSwift(source: string): number[] {
  const violations: number[] = [];
  const scopes: { shortcut: boolean; menuArguments: boolean }[] = [];
  let shortcutDepth = 0;
  let previous = "";
  let afterMenuArguments = false;

  const tokens = new RegExp(swiftTokens);
  const blockDelimiters = /\/\*|\*\//g;
  for (let token = tokens.exec(source); token; token = tokens.exec(source)) {
    const text = token[0];
    if (text === "/*") {
      let depth = 1;
      blockDelimiters.lastIndex = tokens.lastIndex;
      while (depth > 0) {
        const delimiter = blockDelimiters.exec(source);
        if (!delimiter) break;
        depth += delimiter[0] === "/*" ? 1 : -1;
      }
      tokens.lastIndex = depth === 0 ? blockDelimiters.lastIndex : source.length;
      continue;
    }
    if (token.groups?.comment) continue;
    if (token.groups?.literal && shortcutDepth === 0 && modifierGlyph.test(text)) {
      violations.push(source.slice(0, token.index).split("\n").length);
    }
    let closedMenuArguments = false;
    if (text === "(" || text === "{" || text === "[") {
      const shortcut = (text === "(" && previous === "help") || previous === "contextMenu" ||
        (text === "{" && (previous === "Menu" || afterMenuArguments));
      scopes.push({ shortcut, menuArguments: text === "(" && previous === "Menu" });
      if (shortcut) shortcutDepth += 1;
    } else if (text === ")" || text === "}" || text === "]") {
      const scope = scopes.pop();
      if (scope?.shortcut) shortcutDepth -= 1;
      closedMenuArguments = scope?.menuArguments ?? false;
    }
    afterMenuArguments = closedMenuArguments;
    previous = text;
  }
  return violations;
}

/// Lines of `.font(.system(` or a semantic font (`.caption`, `.body`) on text. Symbol sizing is allowed: the modifier chain it ends belongs to an
/// `Image(systemName:)` or `ChromeIcon(`. Text uses `TextStyle` from AberrantUI/Theme/Typography.swift.
const systemFont = /\.font\(\s*\.(?:system\(|(?:largeTitle|title[23]?|headline|subheadline|body|callout|footnote|caption[2]?)\b)/;

function checkSystemFonts(source: string): number[] {
  const lines = source.split("\n").map((line) => line.replace(/\/\/.*$/, ""));
  const violations: number[] = [];
  lines.forEach((line, index) => {
    if (!systemFont.test(line)) return;
    let root = index;
    while (root > 0 && lines[root].trimStart().startsWith(".")) root -= 1;
    if (!/systemName:|ChromeIcon\(/.test(lines.slice(root, index + 1).join("\n"))) violations.push(index + 1);
  });
  return violations;
}

const paths = ["macos/AberrantKit", "macos/Sources/Features/Aberrant"]
  .flatMap((directory) => [...new Bun.Glob(`${directory}/**/*.swift`).scanSync({ cwd: root })])
  .sort();
const violations: string[] = [];
for (const path of paths) {
  if (shortcutFiles.has(path.split("/").at(-1) ?? "")) continue;
  const source = await Bun.file(resolve(root, path)).text();
  for (const line of checkSwift(source)) {
    violations.push(`${path}:${line}: modifier glyph in chrome; show shortcuts in a tooltip or menu`);
  }
  // yagni: AberrantEditor sits below AberrantUI, so it cannot see TextStyle; move the type down to lift this.
  const belowTextStyle = path.includes("/AberrantEditor/");
  for (const line of belowTextStyle ? [] : checkSystemFonts(source)) {
    violations.push(`${path}:${line}: system font on text; use a TextStyle token (AberrantUI/Theme/Typography.swift)`);
  }
}
if (violations.length > 0) {
  process.stderr.write(`${violations.join("\n")}\n`);
  process.exitCode = 1;
} else {
  process.stdout.write("Chrome shortcut check passed.\n");
}
