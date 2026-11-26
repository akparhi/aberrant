/**
 * Shared fixture for the P2 acceptance scenarios, and the fake agent they launch.
 *
 * A fake agent is a tiny compiled binary named `claude` or `codex` that spawns this file in `agent` mode and waits
 * for it, so `resonant hook` finds a real agent ancestor by pid and start time, as it does under a real agent. The
 * driver reads the flags the launcher expanded (Claude's `--settings` and `--mcp-config`, Codex's `-c` overrides), and
 * runs the hook, notify and MCP commands those files name, with the tab's own environment. The scenario steers it
 * through numbered request files in a mailbox directory.
 *
 * Run directly, as the gate does, this file checks that a fake claude runs the driver and the driver runs its hooks.
 */
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { appendFileSync, existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { createConnection } from "node:net";
import { join } from "node:path";
import { createInterface } from "node:readline";

export const pass = (check: string, detail: string) => process.stdout.write(`PASS ${check}: ${detail}\n`);

const uiLock = `/tmp/resonant-ui-${process.getuid?.()}.lock`;

/** Runs `main` holding the per-user UI lock, re-entering this script under `lockf` unless the lock is already held. */
export async function underUiLock(script: string, main: () => Promise<void>) {
  if (process.env.RESONANT_UI_LOCKED !== "1") {
    const locked = Bun.spawn(["/usr/bin/lockf", "-k", uiLock, process.execPath, script], {
      env: { ...process.env, RESONANT_UI_LOCKED: "1" }, stdout: "inherit", stderr: "inherit",
    });
    process.exitCode = await locked.exited;
    return;
  }
  try {
    await main();
  } catch (error) {
    console.error(error instanceof Error ? error.stack ?? error.message : "Scenario failed");
    process.exitCode = 1;
  }
}

export type AgentKind = "claude" | "codex";

/** Spawns this file as the driver with its mailbox and flags, and waits, so it stays the hook's agent ancestor. */
const agentSource = `#include <spawn.h>
#include <stdlib.h>
#include <sys/wait.h>
extern char **environ;
int main(int argc, char **argv) {
  char **args = calloc(argc + 4, sizeof(char *));
  args[0] = BUN; args[1] = FIXTURE; args[2] = "agent"; args[3] = KIND;
  for (int i = 1; i < argc; i++) args[i + 3] = argv[i];
  pid_t pid; int status;
  if (posix_spawn(&pid, BUN, 0, 0, args, environ)) return 127;
  waitpid(pid, &status, 0);
  return WIFEXITED(status) ? WEXITSTATUS(status) : 1;
}
`;

/**
 * Compiles the fake `claude` and `codex` executables into `directory`. A copied system shell is killed by code
 * signing, and the driver paths are compiled in because a typed launcher line of 1,000 bytes or more never runs.
 */
export function buildFakeAgents(directory: string) {
  mkdirSync(directory, { recursive: true });
  writeFileSync(join(directory, "agent.c"), agentSource);
  for (const kind of ["claude", "codex"] as const) {
    const defines = { BUN: process.execPath, FIXTURE: import.meta.path, KIND: kind };
    const cc = Bun.spawnSync(["/usr/bin/cc", "-O2", ...Object.entries(defines).map(([name, value]) => `-D${name}=${JSON.stringify(value)}`),
      "-o", join(directory, kind), join(directory, "agent.c")]);
    assert.equal(cc.exitCode, 0, `cc builds the fake ${kind}: ${cc.stderr}`);
  }
  return { dir: directory, claude: join(directory, "claude"), codex: join(directory, "codex") };
}

const shellWord = (value: string) => `'${value.replaceAll("'", `'\\''`)}'`;

/** The launcher `run` for a fake agent; `{claude.flags}` or `{codex.flags}` is left for the app to expand. */
export function agentRun(bin: string, kind: AgentKind, mailbox: string) {
  return `${shellWord(join(bin, kind))} ${shellWord(mailbox)} {${kind}.flags} 2>${shellWord(join(mailbox, "agent.log"))}`;
}

export type Ready = { pid: number; agentPid: number; cwd: string; argv: string[]; env: Record<string, string | null> };
export type Ran = { code: number; stdout: string; stderr: string };
export type Request =
  | { hook: Record<string, unknown>; env?: Record<string, string | undefined> }
  | { notify: Record<string, unknown> }
  | { mcp: string; messages: unknown[]; env?: Record<string, string | undefined> }
  | { exit: true };

/** The scenario's side of one fake agent's mailbox. */
export class Agent {
  private next = 0;
  constructor(readonly mailbox: string) {
    mkdirSync(mailbox, { recursive: true });
  }

  private get log() { return join(this.mailbox, "agent.log"); }

  async ready(timeoutMs = 20_000): Promise<Ready> {
    return JSON.parse(await waitForFile(join(this.mailbox, "ready.json"), timeoutMs, `${this.mailbox} agent ready`, this.log));
  }

  async send<T = Ran>(request: Request, timeoutMs = 10_000): Promise<T> {
    const id = String(++this.next).padStart(4, "0");
    const temporary = join(this.mailbox, `${id}.tmp`);
    writeFileSync(temporary, JSON.stringify(request));
    renameSync(temporary, join(this.mailbox, `${id}.req.json`));
    return JSON.parse(await waitForFile(join(this.mailbox, `${id}.res.json`), timeoutMs, `${this.mailbox} request ${id}`, this.log));
  }
}

async function waitForFile(path: string, timeoutMs: number, what: string, log: string) {
  const deadline = Date.now() + timeoutMs;
  while (!existsSync(path)) {
    if (Date.now() > deadline) {
      throw new Error(`timed out waiting for ${what}; agent log: ${existsSync(log) ? readFileSync(log, "utf8") : "none"}`);
    }
    await Bun.sleep(20);
  }
  return readFileSync(path, "utf8");
}

export type Activity = { status: "idle" | "working" | "needsInput"; unread: boolean };
export type SnapshotTab = {
  id: string; kind: string; titleOverride: string | null; launcher?: string | null;
  passive?: Activity; agents?: { agent: string; activity: Activity }[];
};
export type Snapshot = {
  selectedProject: string | null;
  projects: { id: string; name: string; selectedTab: string | null; tabs: SnapshotTab[] }[];
};

const rank = { idle: 0, working: 1, needsInput: 2 } as const;
const highest = (statuses: Activity["status"][]) =>
  statuses.reduce<Activity["status"]>((top, status) => rank[status] > rank[top] ? status : top, "idle");

/** The tab strip's status: the highest agent status, or the passive one when no agent is attached (StatusReducer). */
export function tabStatus(tab: SnapshotTab) {
  return tab.agents?.length ? highest(tab.agents.map(agent => agent.activity.status)) : tab.passive?.status ?? "idle";
}

/** The project row's status: the highest of its terminal tabs (`projectStatus`). */
export function projectStatus(snapshot: Snapshot, project: string) {
  const entry = snapshot.projects.find(candidate => candidate.id === project);
  assert.ok(entry, `snapshot lists project ${project}`);
  return highest(entry.tabs.filter(tab => tab.kind === "terminal").map(tabStatus));
}

export function findTab(snapshot: Snapshot, id: string) {
  const tab = snapshot.projects.flatMap(project => project.tabs).find(candidate => candidate.id === id);
  assert.ok(tab, `snapshot lists tab ${id}`);
  return tab;
}

type Call = (method: string, params?: unknown, op?: { client: string; key: string }) => Promise<unknown>;

/** Harness helpers over one control connection. */
export function workspace(call: Call, client: string) {
  const op = () => ({ client, key: randomUUID() });
  const snapshot = async () => await call("debug.snapshot") as Snapshot;
  return {
    snapshot,
    async newTab(project: string, launcher?: string) {
      const result = await call("workspace.tab.new", launcher ? { project_id: project, launcher } : { project_id: project }, op());
      return (result as { tab_id: string }).tab_id.toUpperCase();
    },
    async selectTab(tab: string) { await call("workspace.tab.select", { tab_id: tab }, op()); },
    async perform(action: string, target = "") { return await call("debug.perform", { action, target }, op()); },
    /** Polls the snapshot until `check` holds, returning the last snapshot. */
    async until(what: string, check: (snapshot: Snapshot) => boolean, timeoutMs = 5_000) {
      const deadline = Date.now() + timeoutMs;
      for (;;) {
        const current = await snapshot();
        if (check(current)) return current;
        assert.ok(Date.now() < deadline, `timed out waiting for ${what}: ${JSON.stringify(current.projects)}`);
        await Bun.sleep(25);
      }
    },
  };
}

type LauncherSpec = { name: string; run: string; mode?: "exec"; computerUse?: false };

const quoted = (value: string) => `"${value.replaceAll("\\", "\\\\").replaceAll('"', '\\"')}"`;

/** Appends the launchers to the resonant config and writes projects to `resonant.json`; the app watches both. */
export async function configure(home: string, config: { projects: unknown[]; launchers: LauncherSpec[] },
  ws: ReturnType<typeof workspace>, project: string) {
  const lines = config.launchers.map(({ name, run, mode, computerUse }) => "resonant-launcher = " +
    [`name:${quoted(name)}`, `run:${quoted(run)}`, mode && `mode:${mode}`, computerUse === false && "computer-use:false"]
      .filter(Boolean).join(",") + "\n");
  appendFileSync(join(home, "config/config"), lines.join(""));
  writeFileSync(join(home, "config/resonant.json"), JSON.stringify({ projects: config.projects }));
  await ws.until(`project ${project} configured`, snapshot => snapshot.projects.some(entry => entry.id === project), 10_000);
}

/** A control connection that says hello with a tab's token, as the CLI does from inside the tab. */
export async function asTab(socketPath: string, token: string, client = "p2-accept") {
  const socket = createConnection(socketPath);
  const lines = createInterface({ input: socket })[Symbol.asyncIterator]();
  let id = 0;
  async function call(method: string, params?: unknown, keyed = true) {
    const op = keyed ? { client, key: randomUUID() } : undefined;
    socket.write(JSON.stringify({ jsonrpc: "2.0", id: ++id, method, params, op }) + "\n");
    const { done, value } = await lines.next();
    assert.ok(!done, `${method} answered`);
    const reply = JSON.parse(value);
    if (reply.error) throw new Error(`${method} failed with ${reply.error.code}`);
    return reply.result;
  }
  const hello = await call("hello", { protocol: 1, client, token }, false);
  assert.deepEqual(hello.capabilities, ["tab"], "the tab token gets the tab capability");
  return { call, close: () => socket.destroy() };
}

/** The tab environment a CLI or bridge spawned by an agent inherits, from the fake agent's ready report. */
export function tabEnv(ready: Ready) {
  const env: Record<string, string> = { PATH: "/usr/bin:/bin", HOME: process.env.HOME ?? "/tmp" };
  for (const name of ["RESONANT_SOCKET", "RESONANT_TAB_ID", "RESONANT_TAB_TOKEN"]) {
    const value = ready.env[name];
    if (value) env[name] = value;
  }
  return env;
}

/** Sends newline-delimited JSON-RPC frames to a `resonant mcp` process and returns its replies by id. */
export async function mcpExchange(command: string[], env: Record<string, string | undefined>, messages: unknown[]) {
  const child = Bun.spawn(command, { env, stdin: "pipe", stdout: "pipe", stderr: "pipe" });
  for (const message of messages) child.stdin.write(JSON.stringify(message) + "\n");
  await child.stdin.end();
  const [stdout, stderr, code] = await Promise.all([new Response(child.stdout).text(), new Response(child.stderr).text(), child.exited]);
  const frames = stdout.split("\n").filter(Boolean).map(line => JSON.parse(line));
  return { code, stderr, frames: frames as { id: unknown; result?: any; error?: { code: number } }[] };
}

export function mcpSession(...calls: unknown[]) {
  return [
    { jsonrpc: "2.0", id: 1, method: "initialize",
      params: { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "p2-accept", version: "1" } } },
    { jsonrpc: "2.0", method: "notifications/initialized" },
    { jsonrpc: "2.0", id: 2, method: "tools/list" },
    ...calls.map((params, index) => ({ jsonrpc: "2.0", id: 3 + index, method: "tools/call", params })),
  ];
}

// The driver below runs inside the tab, as the child of the fake agent binary.

type Launch = {
  hooks: Record<string, string[]>;
  notify?: string[];
  mcpServers: Record<string, { command: string; args: string[]; envVars?: string[] }>;
};

export function claudeLaunch(argv: string[]): Launch {
  const flag = (name: string) => {
    const index = argv.indexOf(name);
    assert.ok(index >= 0 && argv[index + 1], `Claude flags include ${name}`);
    return argv[index + 1]!;
  };
  assert.ok(argv.includes("--strict-mcp-config"), "Claude flags include --strict-mcp-config");
  const settings = JSON.parse(readFileSync(flag("--settings"), "utf8"));
  const hooks = Object.fromEntries(Object.entries(settings.hooks as Record<string, { hooks: { command: string }[] }[]>)
    .map(([event, groups]) => [event, groups.flatMap(group => group.hooks.map(hook => hook.command))]));
  const mcp = JSON.parse(readFileSync(flag("--mcp-config"), "utf8"));
  return { hooks, mcpServers: mcp.mcpServers };
}

export function codexLaunch(argv: string[]): Launch {
  const launch: Launch = { hooks: {}, mcpServers: {} };
  for (let index = 0; index < argv.length; index++) {
    if (argv[index] !== "-c") continue;
    const override = Bun.TOML.parse(argv[++index]!) as any;
    if (override.notify) launch.notify = override.notify;
    for (const [event, groups] of Object.entries((override.hooks ?? {}) as Record<string, { hooks: { command: string }[] }[]>)) {
      launch.hooks[event] = groups.flatMap(group => group.hooks.map(hook => hook.command));
    }
    for (const [name, fields] of Object.entries((override.mcp_servers ?? {}) as Record<string, any>)) {
      const server = launch.mcpServers[name] ??= { command: "", args: [] };
      if (fields.command) server.command = fields.command;
      if (fields.args) server.args = fields.args;
      if (fields.env_vars) server.envVars = fields.env_vars;
    }
  }
  return launch;
}

async function run(command: string[], stdin?: string, env: Record<string, string | undefined> = {}): Promise<Ran> {
  const merged = Object.fromEntries(Object.entries({ ...process.env, ...env }).filter(([, value]) => value !== undefined));
  const child = Bun.spawn(command, { env: merged, stdin: stdin === undefined ? "ignore" : new Blob([stdin]), stdout: "pipe", stderr: "pipe" });
  const [stdout, stderr, code] = await Promise.all([new Response(child.stdout).text(), new Response(child.stderr).text(), child.exited]);
  return { code, stdout, stderr };
}

async function drive(kind: AgentKind, mailbox: string, argv: string[]) {
  const launch = kind === "claude" ? claudeLaunch(argv) : codexLaunch(argv);
  const env = Object.fromEntries(["RESONANT_SOCKET", "RESONANT_TAB_ID", "CLAUDE_CODE_ENABLE_TODO_TOOLS", "RESONANT_TAB_TOKEN"]
    .map(name => [name, process.env[name] ?? null]));
  const ready: Ready = { pid: process.pid, agentPid: process.ppid, cwd: process.cwd(), argv, env };
  writeFileSync(join(mailbox, "ready.tmp"), JSON.stringify(ready));
  renameSync(join(mailbox, "ready.tmp"), join(mailbox, "ready.json"));

  for (let served = 1; ; served++) {
    const id = String(served).padStart(4, "0");
    const path = join(mailbox, `${id}.req.json`);
    while (!existsSync(path)) await Bun.sleep(10);
    const request = JSON.parse(readFileSync(path, "utf8")) as Request;
    let response: unknown;
    if ("exit" in request) {
      writeFileSync(join(mailbox, `${id}.res.json`), "{}");
      return;
    } else if ("hook" in request) {
      // Claude and Codex run a hook command through the shell, with the payload on stdin.
      const commands = launch.hooks[String(request.hook.hook_event_name)] ?? [];
      assert.ok(commands.length, `${kind} has a hook for ${request.hook.hook_event_name}`);
      const results = [];
      for (const command of commands) results.push(await run(["/bin/sh", "-c", command], JSON.stringify(request.hook), request.env));
      response = results.at(-1);
    } else if ("notify" in request) {
      assert.ok(launch.notify, "Codex flags set notify");
      response = await run([...launch.notify, JSON.stringify(request.notify)]);
    } else {
      const server = launch.mcpServers[request.mcp];
      assert.ok(server, `${kind} launch config names MCP server ${request.mcp}`);
      // Codex hands an MCP server only the variables its env_vars allowlist names.
      const base = server.envVars
        ? { PATH: process.env.PATH, HOME: process.env.HOME, ...Object.fromEntries(server.envVars.map(name => [name, process.env[name]])) }
        : process.env;
      response = await mcpExchange([server.command, ...server.args], { ...base, ...request.env }, request.messages);
    }
    writeFileSync(join(mailbox, `${id}.tmp`), JSON.stringify(response));
    renameSync(join(mailbox, `${id}.tmp`), join(mailbox, `${id}.res.json`));
  }
}

if (import.meta.main) {
  const [mode, kind, mailbox, ...argv] = Bun.argv.slice(2);
  if (mode === "agent" && (kind === "claude" || kind === "codex") && mailbox) {
    await drive(kind, mailbox, argv);
  } else {
    const scratch = join("/tmp", `rsn-fake-agent-${randomUUID()}`);
    try {
      const bin = buildFakeAgents(join(scratch, "bin"));
      const files = { settings: join(scratch, "settings.json"), mcp: join(scratch, "mcp.json") };
      writeFileSync(files.settings, JSON.stringify({ hooks: { Stop: [{ hooks: [{ command: "/bin/ps -o comm= -p $PPID" }] }] } }));
      writeFileSync(files.mcp, JSON.stringify({ mcpServers: {} }));
      const agent = new Agent(join(scratch, "mail"));
      const child = Bun.spawn([bin.claude, agent.mailbox, "--settings", files.settings, "--strict-mcp-config", "--mcp-config", files.mcp]);
      const ready = await agent.ready();
      assert.equal(ready.agentPid, child.pid, "the driver is the fake claude's child");
      const ran = await agent.send({ hook: { hook_event_name: "Stop", session_id: "self-check" } });
      await agent.send({ exit: true });
      assert.equal(await child.exited, 0, "the fake claude exits with its driver");
      assert.match(ran.stdout, /\/bun$/m, "the hook's shell is a child of the driver");
      pass("fake agent", `fake claude PID ${child.pid} runs the driver, which runs the settings file's hook through the shell`);
    } finally {
      Bun.spawnSync(["/bin/rm", "-rf", scratch]);
    }
  }
}
