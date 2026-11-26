// ui: focus
import assert from "node:assert/strict";
import { randomBytes } from "node:crypto";
import { mkdir, mkdtemp, rm, stat, writeFile } from "node:fs/promises";
import { createConnection } from "node:net";
import { join } from "node:path";
import { createInterface } from "node:readline";
import { repoRoot, toolEnv } from "../scripts/env";
import { withInstance } from "../scripts/harness";
import { builtApp, launchDebugApp } from "../scripts/launch";

const scratch = join(repoRoot, ".tmp/verify/c4a");
await mkdir(scratch, { recursive: true });
const app = builtApp(repoRoot, "Debug");
const token = randomBytes(32).toString("hex");
const socketPath = (home: string) => join(home, "state/control.sock");
const screenshot = join(scratch, "skeleton-window.png");

async function checkControl(path: string, harnessToken?: string) {
  assert.equal((await stat(path)).mode & 0o777, 0o600);
  const socket = createConnection(path);
  const lines = createInterface({ input: socket });
  const iterator = lines[Symbol.asyncIterator]();
  const abort = setTimeout(() => socket.destroy(), 5_000);
  socket.on("error", () => lines.close());
  try {
    async function call(id: number, method: string, params?: unknown): Promise<unknown> {
      socket.write(JSON.stringify({ jsonrpc: "2.0", id, method, params }) + "\n");
      const { done, value } = await iterator.next();
      assert.ok(!done, `Connection closed during ${method}`);
      return JSON.parse(value);
    }
    const hello = await call(1, "hello", { protocol: 1, client: "c4", token: harnessToken });
    assert.ok(hello && typeof hello === "object" && "result" in hello);
    assert.ok(hello.result && typeof hello.result === "object" && "capabilities" in hello.result);
    assert.deepEqual(hello.result.capabilities, harnessToken ? ["harness"] : []);
    const snapshot = await call(2, "debug.snapshot");
    assert.ok(snapshot && typeof snapshot === "object");
    if (!harnessToken) {
      assert.ok("error" in snapshot && snapshot.error && typeof snapshot.error === "object" && "code" in snapshot.error);
      assert.equal(snapshot.error.code, -32001);
    } else {
      assert.ok("result" in snapshot && snapshot.result && typeof snapshot.result === "object");
      assert.ok("projects" in snapshot.result && "materializedTabs" in snapshot.result);
      assert.deepEqual(snapshot.result.projects, []);
      assert.deepEqual(snapshot.result.materializedTabs, []);
    }
  } finally {
    clearTimeout(abort);
    lines.close();
    socket.destroy();
  }
}

const probe = String.raw`
import AppKit
import CoreGraphics
let pid = Int32(CommandLine.arguments[1])!
let options: CGWindowListOption = CommandLine.arguments[2] == "onscreen"
    ? [.optionOnScreenOnly, .excludeDesktopElements] : [.excludeDesktopElements]
var id: UInt32?
for _ in 0..<100 {
    let all = CGWindowListCopyWindowInfo(options, kCGNullWindowID)
        as? [[String: Any]] ?? []
    let own = all.filter { $0[kCGWindowOwnerPID as String] as? Int32 == pid }
    if own.contains(where: { $0[kCGWindowName as String] as? String == "Configuration Errors" }) { exit(2) }
    let regular = own.filter {
        let bounds = $0[kCGWindowBounds as String] as? [String: Double] ?? [:]
        return $0[kCGWindowLayer as String] as? Int == 0 && (bounds["Width"] ?? 0) > 100 && (bounds["Height"] ?? 0) > 100
    }
    if regular.count > 1 {
        for window in regular { print(window) }
        exit(3)
    }
    if let current = regular.first?[kCGWindowNumber as String] as? UInt32 {
        if id == current { print(current); exit(0) }
        id = current
    }
    Thread.sleep(forTimeInterval: 0.1)
}
exit(1)
`;

async function windowID(pid: number, signal: AbortSignal, scope = "all") {
  const child = Bun.spawn(["/usr/bin/swift", "-e", probe, String(pid), scope], { env: toolEnv, signal, timeout: 20_000 });
  const output = await new Response(child.stdout).text();
  assert.equal(await child.exited, 0, `Window probe failed for ${pid}: ${output}`);
  return output.trim();
}

const pids: number[] = [];
await withInstance({}, async instance => {
  pids.push(instance.pid);
  await instance.withControl(async ({ hello, call }) => {
    assert.deepEqual(hello.capabilities, ["harness"]);
    const snapshot = await call("debug.snapshot");
    assert.ok(snapshot && typeof snapshot === "object" && "projects" in snapshot);
    assert.deepEqual(snapshot.projects, []);
    // The window controller reports its focus and route counters from launch; nothing has moved focus or routed yet.
    const counters = await call("debug.counters") as Record<string, number>;
    assert.ok(Object.keys(counters).length > 0 && Object.values(counters).every(value => value === 0), JSON.stringify(counters));
  });
  await checkControl(instance.socketPath);
  const id = await windowID(instance.pid, instance.signal);
  const capture = Bun.spawnSync(["/usr/sbin/screencapture", "-x", "-l", id, screenshot]);
  assert.equal(capture.exitCode, 0, capture.stderr.toString());
  process.stdout.write("Baseline: one window, hello granted harness, empty snapshot, zero counters, tokenless debug denied (-32001)\n");
});

const fixtureRoot = await mkdtemp(join(scratch, "c4-fixture-"));
try {
  const fixtureDir = join(fixtureRoot, "resonant/fixtures/base/ghostty");
  await mkdir(fixtureDir, { recursive: true });
  const includeFile = join(fixtureRoot, "included.ghostty");
  await writeFile(includeFile, "initial-window = true\n");
  for (const { name, config, disabled } of [
    { name: "Direct initial-window", config: "initial-window = true", disabled: false },
    { name: "Included initial-window", config: `config-file = ${includeFile}`, disabled: false },
    { name: "Disable switch", config: "initial-window = true", disabled: true },
  ]) {
    await writeFile(join(fixtureDir, "config.ghostty"), `${config}\nwindow-save-state = never\nconfirm-close-surface = false\nquit-after-last-window-closed = true\n`);
    if (disabled) toolEnv.RESONANT_DISABLE = "1";
    try {
      await launchDebugApp({ root: fixtureRoot, app, homePrefix: "/tmp/rsn-", harnessToken: token,
        async inspect(pid, _previous, signal, home) {
          pids.push(pid);
          await windowID(pid, signal, disabled ? "onscreen" : "all");
          if (disabled) {
            await assert.rejects(stat(socketPath(home)), { code: "ENOENT" });
            assert.equal(Bun.spawnSync(["/usr/bin/pgrep", "-P", String(pid), "^(login|zsh)$"]).exitCode, 0, "Stock window did not start the login shell");
          } else {
            await checkControl(socketPath(home), token);
          }
        },
      });
    } finally {
      delete toolEnv.RESONANT_DISABLE;
    }
    process.stdout.write(`${name}: one ${disabled ? "stock" : "Resonant"} window\n`);
  }
} finally {
  await rm(fixtureRoot, { recursive: true, force: true });
}
assert.ok(pids.every(pid => Bun.spawnSync(["/bin/ps", "-p", String(pid), "-o", "pid="]).exitCode !== 0));
const cli = Bun.spawnSync([join(app, "Contents/MacOS/resonant"), "--version"]);
assert.equal(cli.exitCode, 0, cli.stderr.toString());
const version = Bun.spawnSync(["/usr/bin/plutil", "-extract", "CFBundleShortVersionString", "raw", join(app, "Contents/Info.plist")]);
assert.equal(version.exitCode, 0);
assert.equal(cli.stdout.toString().trim().split(/\s+/).at(-1), version.stdout.toString().trim());
process.stdout.write(`Bundled CLI: ${cli.stdout.toString().trim()}; all ${pids.length} app instances stopped\n`);
