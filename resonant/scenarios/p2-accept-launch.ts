// ui: background
import assert from "node:assert/strict";
import { randomBytes, randomUUID } from "node:crypto";
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, realpathSync, rmSync, writeFileSync } from "node:fs";
import { createConnection } from "node:net";
import { join } from "node:path";
import { createInterface } from "node:readline";
import { repoRoot, toolEnv } from "../scripts/env";
import { withInstance } from "../scripts/harness";
import { builtApp } from "../scripts/launch";
import { backgroundLaunchSource } from "../scripts/ui-lock";
import {
  Agent, agentRun, buildFakeAgents, claudeLaunch, codexLaunch, configure, findTab, pass, underUiLock, workspace,
  type Ready, type Snapshot,
} from "./p2-accept-fixture";

const project = "accept";
const app = builtApp(repoRoot, "Debug");
const cli = join(app, "Contents/MacOS/resonant");
const shot = join(repoRoot, ".tmp/verify/P2-17a/launch.png");
const hookEvents = ["Notification", "PermissionRequest", "PreToolUse", "SessionEnd", "SessionStart", "Stop", "UserPromptSubmit"];

/** The pid, executable and command of each ancestor of `pid`, nearest first, up to launchd. */
function ancestors(pid: number) {
  const chain: { pid: number; comm: string }[] = [];
  for (let current = pid; current > 1;) {
    const row = Bun.spawnSync(["/bin/ps", "-o", "ppid=,comm=", "-p", String(current)]).stdout.toString().trim();
    const match = row.match(/^(\d+)\s+(.+)$/);
    if (!match) break;
    current = Number(match[1]);
    if (current > 1) chain.push({ pid: current, comm: Bun.spawnSync(["/bin/ps", "-o", "comm=", "-p", String(current)]).stdout.toString().trim() });
  }
  return chain;
}

/** The working directory of `pid`, as `lsof` reports it; undefined for a process it cannot read, like root's login. */
function readableCwd(pid: number) {
  const out = Bun.spawnSync(["/usr/sbin/lsof", "-a", "-p", String(pid), "-d", "cwd", "-Fn"]).stdout.toString();
  const path = out.split("\n").find(line => line.startsWith("n"))?.slice(1);
  return path && realpathSync(path);
}

function cwdOf(pid: number) {
  const cwd = readableCwd(pid);
  assert.ok(cwd, `lsof reads the working directory of pid ${pid}`);
  return cwd;
}

/** Every process on the tty of `pid`, as `ps` names them. */
function ttyProcesses(pid: number) {
  const tty = Bun.spawnSync(["/bin/ps", "-o", "tty=", "-p", String(pid)]).stdout.toString().trim();
  assert.ok(tty && tty !== "??", `PID ${pid} has a tty`);
  return Bun.spawnSync(["/bin/ps", "-t", tty, "-o", "comm="]).stdout.toString().trim().split("\n").map(line => line.trim());
}

const isShell = (comm: string) => /(^|\/)-?(zsh|bash|sh|fish|login)$/.test(comm);

function captureWindow(pid: number) {
  mkdirSync(join(repoRoot, ".tmp/verify/P2-17a"), { recursive: true });
  const largest = `import CoreGraphics
let all = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as! [[String: Any]]
let area = { (w: [String: Any]) -> Double in let b = w["kCGWindowBounds"] as! [String: Double]; return b["Width"]! * b["Height"]! }
let mine = all.filter { ($0["kCGWindowOwnerPID"] as? Int) == ${pid} && ($0["kCGWindowLayer"] as? Int) == 0 }
print(mine.max { area($0) < area($1) }!["kCGWindowNumber"]!)`;
  const window = Bun.spawnSync(["/usr/bin/swift", "-e", largest], { env: toolEnv }).stdout.toString().trim();
  assert.match(window, /^\d+$/, "found the workspace window");
  const capture = Bun.spawnSync(["/usr/sbin/screencapture", "-x", "-o", "-l", window, shot]);
  assert.ok(capture.exitCode === 0 && existsSync(shot), `screencapture wrote ${shot}`);
}

async function main() {
  let execClaudeReady: Ready | Error | undefined;
  await withInstance({}, async instance => {
    const projectDir = join(instance.home, "project");
    mkdirSync(projectDir);
    copyFileSync(join(repoRoot, "resonant/fixtures/favicons/mark.svg"), join(projectDir, "favicon.svg"));
    const bin = buildFakeAgents(join(instance.home, "bin"));
    const mail = (name: string) => new Agent(join(instance.home, "mail", name));
    const agents = { claude: mail("claude"), claudeCua: mail("claude-cua"), codex: mail("codex"), exec: mail("exec") };
    const execClaude = mail("exec-claude");
    const agentDir = join(instance.home, "state/agent");
    const longLineRan = join(instance.home, "long-line-ran");
    // Longer than the 1024-byte line a tty holds before the shell's line editor takes over.
    const longLine = `: ${"x".repeat(1500)}; touch '${longLineRan}'`;

    await instance.withControl(async ({ call }) => {
      const ws = workspace(call, "p2-accept-launch");
      await configure(instance.home, {
        projects: [{ name: project, cwd: projectDir, color: "green" }],
        launchers: [
          { name: "Fake Claude", run: agentRun(bin.dir, "claude", agents.claude.mailbox), computerUse: false },
          { name: "Fake Claude CUA", run: agentRun(bin.dir, "claude", agents.claudeCua.mailbox) },
          { name: "Fake Codex", run: agentRun(bin.dir, "codex", agents.codex.mailbox) },
          { name: "Exec Codex", run: agentRun(bin.dir, "codex", agents.exec.mailbox), mode: "exec" },
          { name: "Exec Claude", run: agentRun(bin.dir, "claude", execClaude.mailbox), mode: "exec", computerUse: false },
          { name: "Long Line", run: longLine },
        ],
      }, ws, project);
      const tabs = {
        claude: await ws.newTab(project, "fake-claude"), claudeCua: await ws.newTab(project, "fake-claude-cua"),
        codex: await ws.newTab(project, "fake-codex"), exec: await ws.newTab(project, "exec-codex"),
        execClaude: await ws.newTab(project, "exec-claude"),
        plain: await ws.newTab(project), longLine: await ws.newTab(project, "long-line"),
      };
      const ready: Record<keyof typeof agents, Ready> = {
        claude: await agents.claude.ready(), claudeCua: await agents.claudeCua.ready(),
        codex: await agents.codex.ready(), exec: await agents.exec.ready(),
      };
      for (const name of Object.keys(agents) as (keyof typeof agents)[]) {
        assert.equal(realpathSync(ready[name].cwd), realpathSync(projectDir), `${name} runs in the project's directory`);
        assert.equal(ready[name].env.RESONANT_TAB_ID?.toUpperCase(), tabs[name], `${name} runs in its own tab`);
      }
      pass("1 cwd", "all four launchers run in the project's directory, each in its own tab");

      const settings = join(agentDir, "claude-settings.json");
      const mcpFor = (computerUse: boolean) => join(agentDir, computerUse ? "mcp-computer-use.json" : "mcp.json");
      for (const [name, computerUse] of [["claude", false], ["claudeCua", true]] as const) {
        assert.deepEqual(ready[name].argv, ["--settings", settings, "--strict-mcp-config", "--mcp-config", mcpFor(computerUse)],
          `${name} gets the expanded Claude flags`);
        assert.equal(ready[name].env.CLAUDE_CODE_ENABLE_TODO_TOOLS, "1", `${name} runs with the todo tools enabled`);
      }
      const claude = claudeLaunch(ready.claude.argv);
      assert.deepEqual(Object.keys(claude.hooks).sort(), hookEvents, "the settings file hooks every status event");
      assert.ok(Object.values(claude.hooks).flat().every(command => command === `'${cli}' hook claude`),
        "every hook runs the bundled CLI");
      assert.deepEqual(claude.mcpServers, { resonant: { command: cli, args: ["mcp"] } }, "computerUse false attaches resonant only");
      assert.deepEqual(claudeLaunch(ready.claudeCua.argv).mcpServers,
        { resonant: { command: cli, args: ["mcp"] }, "resonant-cua": { command: cli, args: ["cua", "mcp"] } },
        "computerUse default attaches resonant-cua too");
      pass("2 claude flags", "Claude gets --settings claude-settings.json --strict-mcp-config --mcp-config mcp.json " +
        "(mcp-computer-use.json by default), CLAUDE_CODE_ENABLE_TODO_TOOLS=1, seven hooks on the bundled CLI");

      const codex = codexLaunch(ready.codex.argv);
      const allowlist = ["RESONANT_TAB_ID", "RESONANT_TAB_TOKEN", "RESONANT_SOCKET"];
      assert.deepEqual(codex.mcpServers, {
        resonant: { command: cli, args: ["mcp"], envVars: allowlist },
        "resonant-cua": { command: cli, args: ["cua", "mcp"], envVars: allowlist },
      }, "Codex default attaches resonant and resonant-cua with the env allowlist");
      assert.deepEqual(codex.notify, [cli, "hook", "codex"], "Codex notify runs the bundled CLI");
      assert.deepEqual(codex.hooks, { SessionStart: [`'${cli}' hook codex`] }, "Codex SessionStart hook runs the bundled CLI");
      pass("3 codex flags", "Codex default gets -c overrides for resonant and resonant-cua (env_vars allowlist), notify " +
        "and the SessionStart hook");

      const typedChain = ancestors(ready.claude.agentPid).map(entry => entry.comm);
      const execChain = ancestors(ready.exec.agentPid).map(entry => entry.comm);
      const shellDepth = (chain: string[]) => chain.findIndex(comm => comm.includes("Ghostty.app"));
      process.stdout.write(`typed launcher ancestry: ${typedChain.slice(0, shellDepth(typedChain) + 1).join(" < ")}\n`);
      process.stdout.write(`exec launcher ancestry: ${execChain.slice(0, shellDepth(execChain) + 1).join(" < ")}\n`);
      // An exec launcher runs under `/bin/sh -c`, which Ghostty starts as a login shell; only the user's shell is interactive.
      const userShell = `-${process.env.SHELL ?? "/bin/zsh"}`;
      const loginShells = (chain: string[]) => chain.slice(0, shellDepth(chain)).filter(comm => comm === userShell).length;
      assert.equal(loginShells(typedChain), 1, "a typed launcher runs inside the tab's interactive login shell");
      assert.equal(loginShells(execChain), 0, "an exec launcher runs as the surface's command with no interactive login shell");
      assert.deepEqual(codexLaunch(ready.exec.argv), codex, "an exec launcher gets the same expanded flags");
      pass("4 exec mode", "mode exec runs a Codex launcher as the surface's command with the same flags; the default types " +
        "it into the login shell");

      const plainPid = ((await ws.perform("state")) as { tabs: Record<string, { surfaces: { pid: number }[] }> })
        .tabs[tabs.plain]!.surfaces[0]!.pid;
      await Bun.sleep(1_000);
      const plain = ttyProcesses(plainPid);
      assert.ok(plain.every(isShell), `a plain tab runs only its shell: ${plain.join(", ")}`);
      pass("5 plain tab", `a tab with no launcher types nothing; its tty holds only ${[...new Set(plain)].join(", ")}`);

      assert.equal(cwdOf(plainPid), realpathSync(projectDir), "a plain tab's shell starts in the project's directory");
      await ws.selectTab(tabs.plain);
      // The shown tab's surface takes focus a moment after the switch; split-right needs it.
      for (let attempt = 0; ; attempt++) {
        const split = await ws.perform("split-right").then(() => true, (error: Error) => {
          if (attempt >= 50) throw error;
          return false;
        });
        if (split) break;
        await Bun.sleep(100);
      }
      const splitPid = await (async () => {
        for (let attempt = 0; attempt < 100; attempt++) {
          const surfaces = ((await ws.perform("state")) as { tabs: Record<string, { surfaces: { pid: number }[] }> })
            .tabs[tabs.plain]!.surfaces;
          if (surfaces.length === 2 && surfaces.every(surface => surface.pid > 0) && readableCwd(surfaces[1]!.pid)) return surfaces[1]!.pid;
          await Bun.sleep(100);
        }
        throw new Error("the split's surface never reported a pid");
      })();
      assert.equal(cwdOf(splitPid), realpathSync(projectDir), "a split of a project tab starts in the project's directory");
      pass("10 shell cwd", "a plain tab's shell and a split of it start in the project's directory");

      for (let attempt = 0; !existsSync(longLineRan); attempt++) {
        assert.ok(attempt < 200, `a ${longLine.length}-byte launcher line runs`);
        await Bun.sleep(50);
      }
      pass("11 long line", `a ${longLine.length}-byte launcher, past the tty's 1024-byte line, still runs`);

      const files = readdirSync(agentDir);
      const tokens = Object.values(ready).map(entry => entry.env.RESONANT_TAB_TOKEN!);
      assert.ok(tokens.every(Boolean), "each agent holds a tab token");
      for (const file of files) {
        const text = readFileSync(join(agentDir, file), "utf8");
        // Codex's env_vars allowlist names RESONANT_TAB_TOKEN; only a value assigned to it would be a token on disk.
        assert.ok(tokens.every(token => !text.includes(token)) && !/TOKEN["']?\s*[=:]/i.test(text), `${file} holds no token`);
      }
      pass("6 no token on disk", `${files.join(", ")} hold none of the ${tokens.length} tab tokens`);

      await ws.selectTab(tabs.claude);
      const snapshot: Snapshot = await ws.snapshot();
      assert.equal(findTab(snapshot, tabs.claude).launcher, "fake-claude");
      await Bun.sleep(1_000);
      captureWindow(instance.pid);
      pass("7 capture", `window with the favicon project and launcher tabs saved to ${shot}`);

      for (const agent of Object.values(agents)) await agent.send({ exit: true });
      execClaudeReady = await execClaude.ready(1_000).then(ready => ready, (error: Error) => error);
      if (!(execClaudeReady instanceof Error)) await execClaude.send({ exit: true });
    });
  });
  await restoredLauncherTypesNothing();
  if (execClaudeReady instanceof Error) {
    throw new Error(`9 exec claude: an exec launcher with {claude.flags} never ran (${execClaudeReady.message})`);
  }
  pass("9 exec claude", "mode exec runs a launcher with {claude.flags} as the surface's command");
}

/** Launches on a home whose saved workspace holds a launcher tab, and checks the restored tab does not run it. */
async function restoredLauncherTypesNothing() {
  const home = mkdtempSync("/tmp/rsn-restore-");
  const token = randomBytes(32).toString("hex");
  const tab = randomUUID().toUpperCase();
  const marker = join(home, "launcher-ran");
  let child: ReturnType<typeof Bun.spawn> | undefined;
  try {
    const projectDir = join(home, "project");
    for (const dir of ["config", "state", "project"]) mkdirSync(join(home, dir), { recursive: true, mode: 0o700 });
    writeFileSync(join(home, "config/config"), "window-save-state = never\nconfirm-close-surface = false\n" +
      `quit-after-last-window-closed = true\nresonant-launcher = name:Marker,run:"touch '${marker}'"\n`);
    writeFileSync(join(home, "config/resonant.json"), JSON.stringify({
      projects: [{ name: project, cwd: projectDir, color: "green" }],
    }));
    writeFileSync(join(home, "state/workspace.json"), JSON.stringify({
      version: 1, selectedProject: { rawValue: project }, sidebarCollapsed: false,
      projects: { [project]: { selectedTab: { rawValue: tab }, panel: null, tabs: [{
        id: { rawValue: tab }, titleOverride: null, origin: null, isPreview: false,
        content: { kind: "terminal", session: { launcher: { rawValue: "marker" }, pullRequests: [], dismissedPullRequests: [] } },
      }] } },
    }));
    const previous = frontmostPid();
    child = Bun.spawn([join(app, "Contents/MacOS/ghostty")], {
      cwd: home, stdout: "ignore", stderr: "ignore",
      env: { ...toolEnv, RESONANT_HOME: home, RESONANT_HARNESS_TOKEN: token, XDG_CONFIG_HOME: join(home, "config"),
        XDG_DATA_HOME: join(home, "data"), XDG_STATE_HOME: join(home, "state"), XDG_CACHE_HOME: join(home, "cache"),
        CFFIXED_USER_HOME: join(home, "user"), LLVM_PROFILE_FILE: join(home, "%p.profraw"), GHOSTTY_CONFIG_PATH: undefined,
        GHOSTTY_MAC_LAUNCH_SOURCE: backgroundLaunchSource },
    });
    returnFocus(child.pid, previous);
    await control(join(home, "state/control.sock"), token, async call => {
      const ws = workspace(call, "p2-accept-launch");
      const snapshot = await ws.until("restored launcher tab materialized", snapshot =>
        (snapshot as Snapshot & { materializedTabs: string[] }).materializedTabs.includes(tab), 15_000);
      assert.equal(findTab(snapshot, tab).launcher, "marker", "the restored tab keeps its launcher");
      const pid = ((await ws.perform("state")) as { tabs: Record<string, { surfaces: { pid: number }[] }> }).tabs[tab]!.surfaces[0]!.pid;
      await Bun.sleep(3_000);
      assert.ok(!existsSync(marker), "the restored launcher tab did not run its launcher");
      assert.ok(ttyProcesses(pid).every(isShell), "the restored tab's tty holds only its shell");
      assert.equal(cwdOf(pid), realpathSync(projectDir), "the restored tab's shell starts in the project's directory");
      await ws.newTab(project, "marker");
      for (let attempt = 0; !existsSync(marker); attempt++) {
        assert.ok(attempt < 200, "a new tab with the same launcher runs it");
        await Bun.sleep(50);
      }
      pass("8 restore", "a launcher tab restored from workspace.json opens in its project and types nothing in 3 s, while a new tab with the " +
        "same launcher runs it");
      await ws.perform("quit");
    });
    const code = await Promise.race([child.exited, Bun.sleep(10_000).then(() => "timeout")]);
    assert.equal(code, 0, "the restored instance quits cleanly");
  } finally {
    if (child && child.exitCode === null) {
      child.kill("SIGKILL");
      await child.exited;
    }
    rmSync(home, { recursive: true, force: true });
  }
}

function frontmostPid() {
  const front = Bun.spawnSync(["/usr/bin/lsappinfo", "front"]);
  const info = Bun.spawnSync(["/usr/bin/lsappinfo", "info", "-only", "pid", front.stdout.toString().trim()]);
  return info.stdout.toString().match(/\bpid\s*=\s*(\d+)/)?.[1] ?? "";
}

/** Waits for the app's window, handing focus back to the previous app if the launch took it. */
function returnFocus(pid: number, previous: string) {
  const probe = `import AppKit
let pid = Int32(CommandLine.arguments[1])!
let previous = Int32(CommandLine.arguments[2]).flatMap { NSRunningApplication(processIdentifier: $0) }
for _ in 0..<200 {
    let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    let shown = all.contains { $0[kCGWindowOwnerPID as String] as? Int32 == pid && $0[kCGWindowLayer as String] as? Int == 0 }
    if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid { _ = previous?.activate(options: []) }
    if shown { break }
    Thread.sleep(forTimeInterval: 0.05)
}`;
  Bun.spawnSync(["/usr/bin/swift", "-e", probe, String(pid), previous], { env: toolEnv, timeout: 60_000 });
}

async function control(socketPath: string, token: string, inspect: (call: (method: string, params?: unknown, op?: unknown) => Promise<unknown>) => Promise<void>) {
  for (let attempt = 0; !existsSync(socketPath); attempt++) {
    assert.ok(attempt < 300, `control socket at ${socketPath}`);
    await Bun.sleep(50);
  }
  const socket = createConnection(socketPath);
  const frames = createInterface({ input: socket })[Symbol.asyncIterator]();
  let id = 0;
  const call = async (method: string, params?: unknown, op?: unknown) => {
    socket.write(JSON.stringify({ jsonrpc: "2.0", id: ++id, method, params, op }) + "\n");
    const next = await frames.next();
    assert.ok(!next.done, `connection open during ${method}`);
    const reply = JSON.parse(next.value);
    assert.ok("result" in reply, `${method} failed: ${JSON.stringify(reply.error)}`);
    return reply.result;
  };
  try {
    await call("hello", { protocol: 1, client: "resonant-harness", token });
    await inspect(call);
  } finally {
    socket.destroy();
  }
}

await underUiLock(main);
