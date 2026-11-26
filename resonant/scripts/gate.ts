import { join } from "node:path";
import { repoRoot, toolEnv } from "./env";

type Step = { name: string; command: string[] };

const bun = process.execPath;
const uiLock = `/tmp/resonant-ui-${process.getuid?.()}.lock`;
const steps: Step[] = [
  { name: "SwiftLint", command: ["swiftlint", "lint", "--strict", "--quiet"] },
  { name: "Fork surface", command: [bun, "resonant/scripts/check-fork-surface.ts"] },
  { name: "Chrome rules", command: [bun, "resonant/scripts/check-chrome-rules.ts"] },
  { name: "Script tests", command: [bun, "test", "resonant/scripts"] },
  {
    name: "ResonantKit tests",
    command: ["/usr/bin/swift", "test", "--package-path", "macos/ResonantKit", "--scratch-path", join(repoRoot, "macos/build/ResonantKit")],
  },
  { name: "App build", command: [bun, "resonant/scripts/dev.ts", "build"] },
  { name: "App smoke", command: ["/usr/bin/lockf", "-k", uiLock, bun, "resonant/scripts/dev.ts", "smoke"] },
];

function selectScenarios(args: string[]): Step[] {
  if (args.length === 0) return [];
  const [flag, value] = args;
  const phase = flag === "--phase" && /^p\d+$/.test(value ?? "");
  const named = flag === "--scenario" && /^p\d+-[a-z0-9]+(?:-[a-z0-9]+)*$/.test(value ?? "");
  if (args.length !== 2 || !value || (!phase && !named)) {
    throw new Error("Usage: bun resonant/scripts/gate.ts [--scenario NAME | --phase PHASE]");
  }

  const directory = join(repoRoot, "resonant/scenarios");
  const files = [...new Bun.Glob(phase ? `${value}-*.ts` : `${value}.ts`).scanSync({ cwd: directory })].sort();
  if (files.length === 0) throw new Error(`No scenarios found for ${value}`);

  return files.map((file) => {
    const command = [bun, join(directory, file)];
    if (file.endsWith("-ui.ts")) {
      command.unshift("/usr/bin/lockf", "-k", uiLock);
    }
    return { name: `Scenario ${file.slice(0, -3)}`, command };
  });
}

try {
  for (const { name, command } of [...steps, ...selectScenarios(Bun.argv.slice(2))]) {
    process.stdout.write(`==> ${name}\n`);
    try {
      const child = Bun.spawn(command, { cwd: repoRoot, env: toolEnv, stdout: "inherit", stderr: "inherit" });
      const code = await child.exited;
      if (code !== 0) throw new Error(child.signalCode ?? `exit ${code}`);
    } catch (error) {
      throw new Error(`${name} failed (${error instanceof Error ? error.message : error})`);
    }
  }
  process.stdout.write("Gate passed.\n");
} catch (error) {
  process.stderr.write(`${error instanceof Error ? error.message : error}\n`);
  process.exitCode = 1;
}
