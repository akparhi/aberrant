import { mkdtempSync, realpathSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, relative } from "node:path";
import { repoRoot, toolEnv } from "./env";

type Step = { name: string; command: string[] };

const bun = process.execPath;
const uiLock = `/tmp/resonant-ui-${process.getuid?.()}.lock`;
const kitPackageArgs = ["--package-path", "macos/ResonantKit", "--scratch-path", join(repoRoot, "macos/build/ResonantKit")];
const kitSteps: Step[] = [
  { name: "Fork surface", command: [bun, "resonant/scripts/check-fork-surface.ts"] },
  { name: "Chrome rules", command: [bun, "resonant/scripts/check-chrome-rules.ts"] },
  { name: "Script tests", command: [bun, "test", "resonant/scripts"] },
  {
    name: "ResonantKit tests",
    command: ["/usr/bin/swift", "test", ...kitPackageArgs],
  },
  {
    name: "Gallery renders",
    command: ["/usr/bin/swift", "run", ...kitPackageArgs, "resonant-gallery", "--check-all"],
  },
];
const appSteps: Step[] = [
  { name: "App build", command: [bun, "resonant/scripts/dev.ts", "build"] },
  { name: "App smoke", command: ["/usr/bin/lockf", "-k", uiLock, bun, "resonant/scripts/dev.ts", "smoke"] },
];

function selectScenarios(args: string[]): Step[] {
  if (args.length === 0) return [];
  const [flag, value] = args;
  const phase = flag === "--phase" && /^p\d+$/.test(value ?? "");
  const named = flag === "--scenario" && /^p\d+-[a-z0-9]+(?:-[a-z0-9]+)*$/.test(value ?? "");
  if (args.length !== 2 || !value || (!phase && !named)) {
    throw new Error("Usage: bun resonant/scripts/gate.ts [--kit | --scenario NAME | --phase PHASE]");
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

let lintConfigDir: string | undefined;
try {
  const args = Bun.argv.slice(2);
  const kitOnly = args.length === 1 && args[0] === "--kit";
  const steps = kitOnly ? kitSteps : [...kitSteps, ...appSteps, ...selectScenarios(args)];

  lintConfigDir = mkdtempSync(join(realpathSync(tmpdir()), "resonant-swiftlint-"));
  const lintConfig = join(lintConfigDir, "swiftlint.yml");
  writeFileSync(lintConfig, JSON.stringify({
    child_config: relative(lintConfigDir, join(repoRoot, ".swiftlint.yml")),
    excluded: [relative(lintConfigDir, join(repoRoot, "macos/ResonantKit/.build"))],
  }));
  const lintStep: Step = {
    name: "SwiftLint",
    command: ["swiftlint", "lint", "--strict", "--quiet", "--config", lintConfig],
  };

  for (const { name, command } of [lintStep, ...steps]) {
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
} finally {
  if (lintConfigDir) rmSync(lintConfigDir, { recursive: true, force: true });
}
