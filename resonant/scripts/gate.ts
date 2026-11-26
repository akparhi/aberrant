import { existsSync, mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, relative } from "node:path";
import { repoRoot, toolEnv } from "./env";
import { sharedXcodeArgs } from "./worktree";

type Step = {
  name: string;
  command: string[];
  env?: typeof toolEnv;
  captureStdout?: true;
  executedCount?: (stdout: string) => number;
};

const usage = "Usage: bun resonant/scripts/gate.ts [--kit [--filter SUITE] | --app-tests | --scenario NAME | --phase PHASE]";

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
/** A scenario whose source has this line runs against the Release app, which the gate then builds too. */
const releaseMarker = /^\/\/ gate: release$/m;
const releaseBuild: Step = { name: "App build (Release)", command: [bun, "resonant/scripts/dev.ts", "build", "--release"] };
const appSteps: Step[] = [
  { name: "App build", command: [bun, "resonant/scripts/dev.ts", "build"] },
  { name: "App smoke", command: ["/usr/bin/lockf", "-k", uiLock, bun, "resonant/scripts/dev.ts", "smoke"] },
];

function reportOutput(command: string[]) {
  const result = Bun.spawnSync(command, { cwd: repoRoot, env: toolEnv });
  if (!result.success) throw new Error(result.stderr.toString().trim() || `${command[0]} exited with ${result.exitCode}`);
  return result.stdout.toString().trim();
}

function filteredKitTest(filter: string, scratch: string): Step {
  const events = join(scratch, "swift-testing.jsonl");
  return {
    name: "ResonantKit tests",
    command: ["/usr/bin/swift", "test", ...kitPackageArgs, `--filter=${filter}`,
      "--event-stream-output-path", events, "--event-stream-version", "0"],
    captureStdout: true,
    executedCount(stdout) {
      const records = readFileSync(events, "utf8").trim().split("\n");
      let swiftTesting = 0;
      for (const line of records) {
        const record: { kind?: unknown; payload?: { kind?: unknown; testID?: unknown } } = JSON.parse(line);
        if (record.kind === "event" && record.payload?.kind === "testEnded" &&
            typeof record.payload.testID === "string" && record.payload.testID.includes("/")) {
          swiftTesting++;
        }
      }
      const xctest = [...stdout.matchAll(/^Test Case '.+' (?:passed|failed) \(/gm)].length;
      return swiftTesting + xctest;
    },
  };
}

async function appTestSteps(scratch: string): Promise<Step[]> {
  const directory = join(repoRoot, "macos/Tests/Resonant");
  const suites = new Set<string>();
  if (existsSync(directory)) {
    for (const file of new Bun.Glob("**/*.swift").scanSync({ cwd: directory })) {
      const source = readFileSync(join(directory, file), "utf8");
      for (const [, name] of source.matchAll(/\bclass\s+(\w+)\s*:\s*(?:XCTest\.)?XCTestCase\b/g)) suites.add(name);
    }
  }
  if (suites.size === 0) {
    process.stdout.write("App tests: 0 tests executed\n");
    throw new Error(`No XCTestCase classes found in ${directory}`);
  }

  const bundle = join(scratch, "AppTests.xcresult");
  const config = join(scratch, "ghostty.conf");
  writeFileSync(config, "initial-window = false\nwindow-save-state = never\nconfirm-close-surface = false\nquit-after-last-window-closed = true\n");
  return [
    appSteps[0],
    {
      name: "App tests",
      command: ["/usr/bin/lockf", "-k", uiLock, "/usr/bin/xcodebuild",
        "-project", "macos/Ghostty.xcodeproj", "-scheme", "Ghostty", "-configuration", "Debug",
        "-destination", `platform=macOS,arch=${process.arch === "arm64" ? "arm64" : "x86_64"}`,
        "-derivedDataPath", join(repoRoot, "macos/build/DerivedData"),
        ...await sharedXcodeArgs(), `SYMROOT=${join(repoRoot, "macos/build")}`,
        "-parallel-testing-enabled", "NO", "-resultBundlePath", bundle,
        ...[...suites].sort().map((suite) => `-only-testing:GhosttyTests/${suite}`), "test"],
      env: {
        ...toolEnv,
        TEST_RUNNER_GHOSTTY_CONFIG_PATH: config,
        TEST_RUNNER_XDG_CONFIG_HOME: scratch,
        TEST_RUNNER_GHOSTTY_USER_DEFAULTS_SUITE: `resonant.gate.${process.pid}`,
      },
      executedCount() {
        const report: { totalTestCount?: unknown; skippedTests?: unknown } = JSON.parse(reportOutput([
          "/usr/bin/xcrun", "xcresulttool", "get", "test-results", "summary", "--path", bundle,
        ]));
        if (typeof report.totalTestCount !== "number" || typeof report.skippedTests !== "number") {
          throw new Error("Missing test counts in the Xcode result bundle");
        }
        return report.totalTestCount - report.skippedTests;
      },
    },
  ];
}

function selectScenarios(args: string[]): Step[] {
  if (args.length === 0) return [];
  const [flag, value] = args;
  const phase = flag === "--phase" && /^p\d+$/.test(value ?? "");
  const named = flag === "--scenario" && /^p\d+-[a-z0-9]+(?:-[a-z0-9]+)*$/.test(value ?? "");
  if (args.length !== 2 || !value || (!phase && !named)) {
    throw new Error(usage);
  }

  const directory = join(repoRoot, "resonant/scenarios");
  const files = [...new Bun.Glob(phase ? `${value}-*.ts` : `${value}.ts`).scanSync({ cwd: directory })].sort();
  if (files.length === 0) throw new Error(`No scenarios found for ${value}`);

  const scenarios = files.map((file) => {
    const command = [bun, join(directory, file)];
    if (file.endsWith("-ui.ts")) {
      command.unshift("/usr/bin/lockf", "-k", uiLock);
    }
    return { name: `Scenario ${file.slice(0, -3)}`, command };
  });
  const release = files.some((file) => releaseMarker.test(readFileSync(join(directory, file), "utf8")));
  return release ? [releaseBuild, ...scenarios] : scenarios;
}

let scratch: string | undefined;
try {
  const args = Bun.argv.slice(2);
  scratch = mkdtempSync(join(realpathSync(tmpdir()), "resonant-gate-"));
  let steps: Step[];
  if (args[0] === "--kit") {
    if (args.length === 1) {
      steps = kitSteps;
    } else if (args.length === 3 && args[1] === "--filter" && args[2]?.trim()) {
      steps = kitSteps.map((step) => step.name === "ResonantKit tests" ? filteredKitTest(args[2], scratch) : step);
    } else {
      throw new Error(usage);
    }
  } else if (args.length === 1 && args[0] === "--app-tests") {
    steps = await appTestSteps(scratch);
  } else {
    steps = [...kitSteps, ...appSteps, ...selectScenarios(args)];
  }

  const lintConfig = join(scratch, "swiftlint.yml");
  writeFileSync(lintConfig, JSON.stringify({
    child_config: relative(scratch, join(repoRoot, ".swiftlint.yml")),
    excluded: [relative(scratch, join(repoRoot, "macos/ResonantKit/.build"))],
  }));
  const lintStep: Step = {
    name: "SwiftLint",
    command: ["swiftlint", "lint", "--strict", "--quiet", "--config", lintConfig],
  };

  for (const { name, command, env = toolEnv, captureStdout, executedCount } of [lintStep, ...steps]) {
    process.stdout.write(`==> ${name}\n`);
    try {
      const child = Bun.spawn(command, { cwd: repoRoot, env, stdout: captureStdout ? "pipe" : "inherit", stderr: "inherit" });
      const [code, stdout] = await Promise.all([child.exited, new Response(child.stdout ?? null).text()]);
      if (stdout) process.stdout.write(stdout);
      const failure = child.signalCode ?? `exit ${code}`;
      if (executedCount) {
        let count: number;
        try {
          count = executedCount(stdout);
        } catch (error) {
          if (code !== 0) throw new Error(failure, { cause: error });
          throw error;
        }
        if (!Number.isSafeInteger(count) || count < 0) throw new Error(`Invalid executed count: ${count}`);
        process.stdout.write(`${name}: ${count} tests executed\n`);
        if (count === 0) throw new Error("zero tests executed");
      }
      if (code !== 0) throw new Error(failure);
    } catch (error) {
      throw new Error(`${name} failed (${error instanceof Error ? error.message : error})`);
    }
  }
  process.stdout.write("Gate passed.\n");
} catch (error) {
  process.stderr.write(`${error instanceof Error ? error.message : error}\n`);
  process.exitCode = 1;
} finally {
  if (scratch) rmSync(scratch, { recursive: true, force: true });
}
