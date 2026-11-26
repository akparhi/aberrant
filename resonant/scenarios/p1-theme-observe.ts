// ui: background
import { writeFileSync } from "node:fs";
import { join } from "node:path";
import { withInstance } from "../scripts/harness";

type Tokens = {
  terminal: { background: string; foreground: string; ansi: string[] };
  chrome: Record<string, string>;
};

const noctis = {
  background: "#052529",
  foreground: "#B2CACD",
  ansi: [
    "#324A4D", "#E66533", "#49E9A6", "#E4B781", "#49ACE9", "#DF769B", "#49D6E9", "#B2CACD",
    "#4E6B6E", "#E97749", "#60EBB1", "#E69533", "#60B6EB", "#E798B3", "#60DBEB", "#C1D4D7",
  ],
};

function assert(condition: unknown, message: string): asserts condition {
  if (!condition) throw new Error(message);
}

function tokensOf(snapshot: unknown): Tokens {
  const tokens = (snapshot as { tokens?: Tokens }).tokens;
  assert(tokens?.terminal && tokens.chrome, "snapshot has theme tokens");
  return tokens;
}

const same = (a: unknown, b: unknown) => Bun.deepEquals(a, b);

try {
  await withInstance({}, async instance => {
    await instance.withControl(async control => {
      const before = tokensOf(await control.call("debug.snapshot"));
      assert(before.terminal.background !== noctis.background, "fixture starts on a different theme");

      const theme = join(instance.home, "config/p1-noctis.theme");
      writeFileSync(theme, [
        `background = ${noctis.background}`,
        `foreground = ${noctis.foreground}`,
        ...noctis.ansi.map((color, index) => `palette = ${index}=${color}`),
      ].join("\n") + "\n");
      // theme.ghostty loads after the user config (seam S2), so the theme switcher's file is the one that wins.
      writeFileSync(join(instance.home, "state/theme.ghostty"), `theme = ${theme}\n`);
      process.kill(instance.pid, "SIGUSR2");

      let after = before;
      for (let attempt = 0; attempt < 50 && same(after, before); attempt++) {
        await Bun.sleep(100);
        after = tokensOf(await control.call("debug.snapshot"));
      }
      assert(!same(after.chrome, before.chrome), "chrome tokens changed after the reload");
      assert(same(after.terminal, noctis), `terminal tokens match the new theme: ${JSON.stringify(after.terminal)}`);
      assert(after.chrome.background === noctis.background, "chrome background follows the terminal background");
      assert(after.chrome.foreground === noctis.foreground, `chrome text keeps the theme foreground: ${after.chrome.foreground}`);
      process.stdout.write(`before ${JSON.stringify(before.chrome)}\nafter  ${JSON.stringify(after.chrome)}\n`);
      process.stdout.write("p1-theme-observe: reload published new terminal and chrome tokens\n");
    });
  });
} catch (error) {
  console.error(error instanceof Error ? error.message : "p1-theme-observe failed");
  process.exitCode = 1;
}
