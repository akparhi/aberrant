// ui: background
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { repoRoot, toolEnv } from "../scripts/env";
import { withInstance } from "../scripts/harness";
import { builtApp } from "../scripts/launch";

type Terminal = { background: string; foreground: string; ansi: string[] };
type Snapshot = { theme: { ghostty: string }; tokens?: { terminal: Terminal } };

const firstTheme = "Oldest House";
const customThemes = join(repoRoot, "resonant/themes");
const app = builtApp(repoRoot, "Debug");
const bundledThemes = join(app, "Contents/Resources/ghostty/themes");

function assert(condition: unknown, message: string): asserts condition {
  if (!condition) throw new Error(message);
}

function terminalOf(file: string): Terminal {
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
  return terminal;
}

/** `+validate-config` in a home with no XDG themes directory, so a theme name can only resolve from the bundle. */
function validates(theme: string) {
  const home = mkdtempSync("/tmp/rsn-theme-");
  try {
    const config = join(home, "config/ghostty/config.ghostty");
    mkdirSync(join(home, "config/ghostty"), { recursive: true });
    writeFileSync(config, `theme = ${theme}\n`);
    const result = Bun.spawnSync([join(app, "Contents/MacOS/ghostty"), "+validate-config", `--config-file=${config}`], {
      env: { ...toolEnv, XDG_CONFIG_HOME: join(home, "config"), CFFIXED_USER_HOME: join(home, "user"),
        LLVM_PROFILE_FILE: join(home, "%p.profraw") },
    });
    return result.exitCode === 0;
  } finally {
    rmSync(home, { recursive: true, force: true });
  }
}

try {
  const names = readdirSync(customThemes).filter(name => !name.startsWith(".")).sort();
  assert(names.length === 5, `resonant/themes holds five themes, found ${names.length}`);
  for (const name of names) {
    const bundled = join(bundledThemes, name);
    assert(existsSync(bundled), `${name} is bundled in the app`);
    assert(readFileSync(bundled, "utf8") === readFileSync(join(customThemes, name), "utf8"), `bundled ${name} matches the source`);
    assert(validates(name), `theme = ${name} resolves from the bundle`);
  }
  assert(existsSync(join(bundledThemes, "Dracula")), "upstream themes are still bundled");
  assert(!validates("Resonant Missing Theme"), "an unknown theme name fails validation");
  process.stdout.write(`bundle: ${names.join(", ")} resolve with no XDG themes; an unknown name fails\n`);

  const expected = terminalOf(join(customThemes, firstTheme));
  await withInstance({}, async instance => {
    const themeFile = join(instance.home, "state/theme.ghostty");
    assert(readFileSync(themeFile, "utf8") === `theme = ${firstTheme}\n`, `theme.ghostty names ${firstTheme}`);
    assert(!existsSync(join(instance.home, "config/ghostty/themes")), "no XDG themes directory");

    await instance.withControl(async control => {
      const snapshot = (await control.call("debug.snapshot")) as Snapshot;
      assert(snapshot.theme.ghostty === firstTheme, `workspace theme is ${firstTheme}: ${JSON.stringify(snapshot.theme)}`);
      assert(Bun.deepEquals(snapshot.tokens?.terminal, expected),
        `terminal shows ${firstTheme}: ${JSON.stringify(snapshot.tokens?.terminal)}`);
      process.stdout.write(`launch: terminal ${expected.background}/${expected.foreground}, theme ${snapshot.theme.ghostty}\n`);
    });
    // Ghostty opens the Configuration Errors window after the first window; windowCount throws if it is showing.
    await instance.windowCount();
  });
  process.stdout.write(`p2-theme-first-launch-ui: a fresh home opens in ${firstTheme} with no configuration errors\n`);
} catch (error) {
  console.error(error instanceof Error ? error.message : "p2-theme-first-launch-ui failed");
  process.exitCode = 1;
}
