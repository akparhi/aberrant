import { resolve } from "node:path";

const root = resolve(import.meta.dir, "../..");
const shortcutFiles = new Set(["ResonantMenu.swift", "ShortcutTooltip.swift"]);
const swiftTokens = /(?<comment>\/\/[^\n]*|\/\*[\s\S]*?\*\/)|(?<literal>(?<hashes>#+)(?<quote>"""|")[\s\S]*?\k<quote>\k<hashes>|"""[\s\S]*?"""|"(?:\\[\s\S]|[^"\\\n])*")|[A-Za-z_][\w]*|[(){}\[\]]|\S/g;
const modifierGlyph = /[⌘⇧⌥⌃]|\\#*u\{(?:2318|21e7|2325|2303)\}/i;

function checkSwift(source: string): number[] {
  const violations: number[] = [];
  const scopes: { shortcut: boolean; menuArguments: boolean }[] = [];
  let shortcutDepth = 0;
  let previous = "";
  let afterMenuArguments = false;

  for (const token of source.matchAll(swiftTokens)) {
    if (token.groups?.comment) continue;
    const text = token[0];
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

const paths = ["macos/ResonantKit", "macos/Sources/Features/Resonant"]
  .flatMap((directory) => [...new Bun.Glob(`${directory}/**/*.swift`).scanSync({ cwd: root })])
  .sort();
const violations: string[] = [];
for (const path of paths) {
  if (shortcutFiles.has(path.split("/").at(-1) ?? "")) continue;
  for (const line of checkSwift(await Bun.file(resolve(root, path)).text())) {
    violations.push(`${path}:${line}: modifier glyph in chrome; show shortcuts in a tooltip or menu`);
  }
}
if (violations.length > 0) {
  process.stderr.write(`${violations.join("\n")}\n`);
  process.exitCode = 1;
} else {
  process.stdout.write("Chrome shortcut check passed.\n");
}
