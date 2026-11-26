// ui: background
import { cpSync, existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { repoRoot } from "../scripts/env";
import { withInstance } from "../scripts/harness";
import { builtApp } from "../scripts/launch";

type Terminal = { background: string; foreground: string; ansi: string[] };
type Snapshot = { theme: { ghostty: string; claude: string }; tokens?: { terminal: Terminal; chrome: Record<string, string> } };
type Pair = { ghostty: string; claude: string };

const customThemes = join(repoRoot, "resonant/themes");
const bundledThemes = join(builtApp(repoRoot, "Debug"), "Contents/Resources/ghostty/themes");

function assert(condition: unknown, message: string): asserts condition {
  if (!condition) throw new Error(message);
}

function catalog(): Pair[] {
  const source = readFileSync(join(repoRoot, "macos/ResonantKit/Sources/ResonantCore/Theme/ThemeCatalog.swift"), "utf8");
  const pairs = [...source.matchAll(/\.init\(ghostty: "([^"]+)", claude: "([^"]+)"\)/g)]
    .map(([, ghostty, claude]) => ({ ghostty: ghostty!, claude: claude! }));
  assert(pairs.length === 8, `ThemeCatalog lists eight pairs, found ${pairs.length}`);
  return pairs;
}

function terminalOf(name: string): Terminal {
  const file = [join(customThemes, name), join(bundledThemes, name)].find(existsSync);
  assert(file, `theme file for ${name}`);
  const hex = (value: string) => "#" + value.replace(/^#/, "").toUpperCase();
  const terminal: Terminal = { background: "", foreground: "", ansi: Array(16).fill("") };
  for (const line of readFileSync(file, "utf8").split("\n")) {
    const match = /^\s*([a-z-]+)\s*=\s*(.+?)\s*$/.exec(line);
    if (!match) continue;
    const [, key, value] = match;
    if (key === "background") terminal.background = hex(value!);
    if (key === "foreground") terminal.foreground = hex(value!);
    const entry = key === "palette" ? /^(\d+)=(.+)$/.exec(value!) : null;
    if (entry && Number(entry[1]) < 16) terminal.ansi[Number(entry[1])] = hex(entry[2]!);
  }
  assert(terminal.background && terminal.foreground && terminal.ansi.every(Boolean), `${name} defines all 18 colors`);
  return terminal;
}

const same = (a: unknown, b: unknown) => Bun.deepEquals(a, b);
const pairs = catalog();
const expected = pairs.map(pair => terminalOf(pair.ghostty));
pairs.forEach((pair, index) => {
  assert(!same(expected[index], expected[(index + 1) % pairs.length]), `${pair.ghostty} differs from the next theme`);
});

try {
  await withInstance({}, async instance => {
    cpSync(customThemes, join(instance.home, "config/ghostty/themes"), { recursive: true });
    const settings = join(instance.home, "claude/settings.json");
    mkdirSync(join(instance.home, "claude"), { recursive: true });
    writeFileSync(settings, `{\n  "model": "opus",\n  "theme": "dark"\n}\n`);
    const themeFile = join(instance.home, "state/theme.ghostty");

    await instance.withControl(async control => {
      const snapshot = async () => (await control.call("debug.snapshot")) as Snapshot;
      const initial = await snapshot();
      let previous = initial.tokens;
      assert(previous, "snapshot has theme tokens");
      // A fresh home starts on the first-launch theme, so the eight cycles begin at the pair after it.
      const start = pairs.findIndex(pair => same(pair, initial.theme));

      for (let index = 0; index < pairs.length; index++) {
        const at = (start + 1 + index) % pairs.length;
        const pair = pairs[at]!;
        await control.call("workspace.theme.cycle", {}, { client: "p2-theme-cycle", key: `cycle-${index}` });
        let current = await snapshot();
        for (let attempt = 0; attempt < 50 && !same(current.tokens?.terminal, expected[at]); attempt++) {
          await Bun.sleep(100);
          current = await snapshot();
        }
        const tokens = current.tokens!;
        assert(same(current.theme, pair), `cycle ${index + 1} selects ${pair.ghostty}: ${JSON.stringify(current.theme)}`);
        assert(same(tokens.terminal, expected[at]),
          `terminal follows ${pair.ghostty}: ${JSON.stringify(tokens.terminal)}`);
        assert(tokens.chrome.background === expected[at]!.background, `chrome background follows ${pair.ghostty}`);
        assert(!same(tokens.chrome, previous.chrome), `chrome tokens changed for ${pair.ghostty}`);
        assert(readFileSync(themeFile, "utf8") === `theme = ${pair.ghostty}\n`, `theme.ghostty names ${pair.ghostty}`);
        const claude = JSON.parse(readFileSync(settings, "utf8"));
        assert(same(claude, { model: "opus", theme: `custom:aberrant:${pair.claude}` }),
          `Claude settings follow ${pair.claude}: ${JSON.stringify(claude)}`);
        process.stdout.write(`${index + 1} ${pair.ghostty}: terminal ${tokens.terminal.background}, ` +
          `chrome ${tokens.chrome.background}/${tokens.chrome.accent}, claude ${claude.theme}\n`);
        previous = tokens;
      }
    });
  });
  process.stdout.write("p2-theme-cycle: eight cycles applied the terminal, chrome and Claude themes\n");
} catch (error) {
  console.error(error instanceof Error ? error.message : "p2-theme-cycle failed");
  process.exitCode = 1;
}
