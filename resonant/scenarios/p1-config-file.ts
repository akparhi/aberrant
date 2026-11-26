import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { appendFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { repoRoot, toolEnv } from "../scripts/env";
import { withInstance } from "../scripts/harness";
import { builtApp } from "../scripts/launch";

// Resonant reads its terminal and resonant settings from <config>/config alone. Font sizes planted in Ghostty's own
// config files inside the isolated home must not reach the terminal; edits to the resonant file must, on SIGUSR2,
// with resonant keys and no Configuration Errors window. A first launch writes a template the core accepts.

const uiLock = `/tmp/resonant-ui-${process.getuid?.()}.lock`;
const evidence = join(repoRoot, ".tmp/verify/p1-config-file");
const executable = join(builtApp(repoRoot, "Debug"), "Contents/MacOS/ghostty");
const op = () => ({ client: "p1-config-file", key: randomUUID() });
type Snapshot = { projects: { id: string }[] };
type Loaded = { fontSize: number; launchers: string[]; shortcuts: Record<string, string> };

const windowProbe = String.raw`
import CoreGraphics
let pid = Int32(CommandLine.arguments[1])!
let windows = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
for window in windows where window[kCGWindowOwnerPID as String] as? Int32 == pid {
    print(window[kCGWindowName as String] as? String ?? "")
}
`;

function compileWindowProbe(scratch: string) {
  const source = join(scratch, "window-probe.swift");
  writeFileSync(source, windowProbe);
  const binary = join(scratch, "window-probe");
  const result = Bun.spawnSync(["/usr/bin/swiftc", "-O", "-o", binary, source], { env: toolEnv });
  if (!result.success) throw new Error(`Window probe did not compile:\n${result.stderr}`);
  return binary;
}

async function until<T>(read: () => Promise<T> | T, done: (value: T) => boolean, what: string, timeoutMs = 10_000) {
  const deadline = Date.now() + timeoutMs;
  for (;;) {
    const value = await read();
    if (done(value)) return value;
    if (Date.now() > deadline) throw new Error(`Timed out waiting for ${what}: ${JSON.stringify(value)}`);
    await Bun.sleep(100);
  }
}

const pass = (check: string, detail: string) => process.stdout.write(`PASS ${check}: ${detail}\n`);

async function runningApp(probe: string) {
  const record: Record<string, unknown> = {};
  await withInstance({}, async instance => {
    const config = join(instance.home, "config");
    const windowNames = () => Bun.spawnSync([probe, String(instance.pid)]).stdout.toString().split("\n").filter(Boolean);
    const errorsWindow = () => windowNames().includes("Configuration Errors");
    const project = join(instance.home, "project");
    mkdirSync(project);
    writeFileSync(join(config, "resonant.json"), JSON.stringify({ projects: [{ name: "alpha", cwd: project }] }));

    await instance.withControl(async ({ call }) => {
      const loaded = async () => await call("debug.perform", { action: "config", target: "" }, op()) as Loaded;
      const fontSize = async () => (await loaded()).fontSize;
      const snapshot = async () => await call("debug.snapshot") as Snapshot;

      await until(snapshot, state => state.projects.length === 1, "alpha to load from resonant.json");
      const initial = await fontSize();
      assert.equal(initial, 13, "with no font-size line anywhere the terminal uses defaults.ghostty's 13");
      pass("default", `font-size ${initial} from defaults.ghostty`);

      mkdirSync(join(config, "ghostty"));
      writeFileSync(join(config, "ghostty/config"), "font-size = 21\n");
      writeFileSync(join(config, "ghostty/config.ghostty"), "font-size = 22\n");
      appendFileSync(join(config, "config"), `font-size = 15\nresonant-launcher = name:Probe,run:"echo probe"\nresonant-shortcut = showFiles=shift+super+y\n`);
      process.kill(instance.pid, "SIGUSR2");
      const edited = await until(fontSize, size => size !== 13, "the edited font-size");
      assert.equal(edited, 15, "the resonant file's font-size wins and Ghostty's own files are not read");
      pass("reload", `font-size ${edited} from the resonant file; Ghostty's config (21) and config.ghostty (22) ignored`);

      const { launchers, shortcuts } = await until(loaded, state => state.launchers.includes("Probe"), "the reloaded resonant-launcher");
      assert.equal(shortcuts.showFiles, "shift+super+y", "the reloaded resonant-shortcut binds showFiles");
      pass("resonant keys", `reload applied launchers ${JSON.stringify(launchers)} and showFiles = ${shortcuts.showFiles}`);

      await Bun.sleep(1_000);
      const names = windowNames();
      assert.ok(!names.includes("Configuration Errors"), `resonant keys raise no Configuration Errors window; windows ${JSON.stringify(names)}`);
      pass("no errors window", `windows ${JSON.stringify(names)}`);

      appendFileSync(join(config, "config"), "not-a-ghostty-key = 1\n");
      process.kill(instance.pid, "SIGUSR2");
      await until(errorsWindow, Boolean, "the Configuration Errors window for an unknown Ghostty key");
      pass("control", "an unknown Ghostty key in the same file does open Configuration Errors, so the probe sees it");
      Object.assign(record, { initial, edited, names, launchers, settings: readFileSync(join(config, "config"), "utf8") });
    });
  });
  return record;
}

async function firstLaunch() {
  const home = mkdtempSync("/tmp/rsn-first-");
  let child: ReturnType<typeof Bun.spawn> | undefined;
  try {
    const env = {
      ...toolEnv, RESONANT_HOME: home, XDG_CONFIG_HOME: join(home, "config"), XDG_DATA_HOME: join(home, "data"),
      XDG_STATE_HOME: join(home, "state"), XDG_CACHE_HOME: join(home, "cache"), CFFIXED_USER_HOME: join(home, "user"),
      LLVM_PROFILE_FILE: join(home, "%p.profraw"), GHOSTTY_CONFIG_PATH: undefined, RESONANT_HARNESS_TOKEN: undefined,
    };
    const settings = join(home, "config/config");
    child = Bun.spawn([executable], { cwd: home, env, stdout: "ignore", stderr: "ignore" });
    await until(() => existsSync(settings), Boolean, "the first launch to write the resonant config", 30_000);
    await Bun.sleep(200);
    const template = readFileSync(settings, "utf8");
    const validation = Bun.spawnSync([executable, "+validate-config", `--config-file=${settings}`], { env });
    const output = validation.stdout.toString() + validation.stderr.toString();
    writeFileSync(join(evidence, "first-launch-config"), template);
    writeFileSync(join(evidence, "validate-config.txt"), `exit ${validation.exitCode}\n${output}`);
    assert.equal(validation.exitCode, 0, `+validate-config rejects the created file:\n${output}`);
    assert.ok(template.split("\n").every(line => line === "" || line.startsWith("#")), "the template holds only comments");
    pass("first launch", `wrote ${template.split("\n").length} comment lines; +validate-config exits 0`);
  } finally {
    if (child && child.exitCode === null) {
      const escalation = setTimeout(() => child?.kill("SIGKILL"), 3000);
      child.kill("SIGTERM");
      await child.exited;
      clearTimeout(escalation);
    }
    rmSync(home, { recursive: true, force: true });
  }
}

async function main() {
  mkdirSync(evidence, { recursive: true });
  const scratch = mkdtempSync("/tmp/rsn-config-probe-");
  try {
    const record = await runningApp(compileWindowProbe(scratch));
    await firstLaunch();
    writeFileSync(join(evidence, "p1-config-file.json"), JSON.stringify(record, null, 2));
    process.stdout.write(`p1-config-file: evidence in ${evidence}\n`);
  } finally {
    rmSync(scratch, { recursive: true, force: true });
  }
}

if (process.env.RESONANT_UI_LOCKED !== "1") {
  const locked = Bun.spawn(["/usr/bin/lockf", "-k", uiLock, process.execPath, import.meta.path], {
    env: { ...process.env, RESONANT_UI_LOCKED: "1" }, stdout: "inherit", stderr: "inherit",
  });
  process.exitCode = await locked.exited;
} else {
  try {
    await main();
  } catch (error) {
    console.error(error instanceof Error ? error.message : "Scenario failed");
    process.exitCode = 1;
  }
}
