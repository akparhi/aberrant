import assert from "node:assert/strict";
import { randomBytes, randomUUID } from "node:crypto";
import { copyFile, mkdir } from "node:fs/promises";
import { createConnection } from "node:net";
import { join } from "node:path";
import { createInterface } from "node:readline";
import { repoRoot, toolEnv } from "../scripts/env";
import { withInstance } from "../scripts/harness";
import { builtApp } from "../scripts/launch";

const scratch = join(repoRoot, ".tmp/verify/vs-01");
await mkdir(scratch, { recursive: true });
const cli = join(builtApp(repoRoot, "Debug"), "Contents/MacOS/resonant");
const harnessToken = randomBytes(32).toString("hex");
const forbidden = -32001;
const op = () => ({ client: "p1-vs", key: randomUUID() });

type Snapshot = {
  selectedProject: string | null;
  materializedTabs: string[];
  projects: { id: string; selectedTab: string | null; tabs: { id: string; kind: string; titleOverride: string | null; origin: string | null }[] }[];
};

/** One connection with its own token, as a tab's CLI or bridge would open it. Returns the hello and the call's reply. */
async function callAs(socketPath: string, token: string | undefined, method: string, params?: unknown) {
  const socket = createConnection(socketPath);
  const lines = createInterface({ input: socket })[Symbol.asyncIterator]();
  const abort = setTimeout(() => socket.destroy(), 5_000);
  try {
    const send = async (id: number, method: string, params?: unknown, withOp = false) => {
      socket.write(JSON.stringify({ jsonrpc: "2.0", id, method, params, ...(withOp ? { op: op() } : {}) }) + "\n");
      const { done, value } = await lines.next();
      assert.ok(!done, `connection closed during ${method}`);
      return JSON.parse(value);
    };
    const hello = await send(1, "hello", { protocol: 1, client: "p1-vs", token });
    const reply = await send(2, method, params, true);
    return { capabilities: hello.result.capabilities as string[], reply };
  } finally {
    clearTimeout(abort);
    socket.destroy();
  }
}

/** The tab variables of every shell the app started, read the way any process of the user could. */
function tabEnvironments(appPid: number) {
  const ps = Bun.spawnSync(["/bin/ps", "-A", "-E", "-ww", "-o", "pid=,ppid=,command="]).stdout.toString();
  const rows = ps.split("\n").map(line => line.trim().match(/^(\d+)\s+(\d+)\s+(.*)$/)).filter(row => row !== null);
  const descendants = new Set([appPid]);
  for (let grew = true; grew;) {
    grew = false;
    for (const [, pid, ppid] of rows) {
      if (descendants.has(Number(ppid)) && !descendants.has(Number(pid))) { descendants.add(Number(pid)); grew = true; }
    }
  }
  const tabs = new Map<string, { RESONANT_SOCKET: string; RESONANT_TAB_ID: string; RESONANT_TAB_TOKEN: string }>();
  for (const [, pid, , command] of rows) {
    if (!descendants.has(Number(pid))) continue;
    const id = command.match(/\bRESONANT_TAB_ID=(\S+)/)?.[1];
    const token = command.match(/\bRESONANT_TAB_TOKEN=(\S+)/)?.[1];
    const socket = command.match(/\bRESONANT_SOCKET=(\S+)/)?.[1];
    if (id && token && socket) tabs.set(id.toUpperCase(), { RESONANT_SOCKET: socket, RESONANT_TAB_ID: id, RESONANT_TAB_TOKEN: token });
  }
  return tabs;
}

async function run(command: string[], env: Record<string, string>, stdin?: string) {
  const child = Bun.spawn(command, { env: { ...toolEnv, ...env }, stdin: stdin === undefined ? "ignore" : new Blob([stdin]),
    stdout: "pipe", stderr: "pipe", timeout: 10_000 });
  const [stdout, stderr, code] = await Promise.all([new Response(child.stdout).text(), new Response(child.stderr).text(), child.exited]);
  return { stdout, stderr, code };
}

const windowProbe = String.raw`
import CoreGraphics
let pid = Int32(CommandLine.arguments[1])!
let all = CGWindowListCopyWindowInfo([.excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
for window in all where window[kCGWindowOwnerPID as String] as? Int32 == pid && window[kCGWindowLayer as String] as? Int == 0 {
    let bounds = window[kCGWindowBounds as String] as? [String: Double] ?? [:]
    if (bounds["Width"] ?? 0) > 100 && (bounds["Height"] ?? 0) > 100 { print(window[kCGWindowNumber as String]!); break }
}`;

await withInstance({ token: harnessToken }, async instance => {
  await mkdir(join(instance.home, "config"), { recursive: true });
  await copyFile(join(repoRoot, "resonant/fixtures/user/resonant.json"), join(instance.home, "config/resonant.json"));

  await instance.withControl(async ({ call }) => {
    const snapshot = async () => (await call("debug.snapshot")) as Snapshot;
    let state = await snapshot();
    for (let attempt = 0; state.projects.length < 5 && attempt < 50; attempt++) {
      await Bun.sleep(100);
      state = await snapshot();
    }
    assert.deepEqual(state.projects.map(project => project.id),
      ["context-engineering", "athena-web", "workspace", "live-trade", "samsung"], "fixture projects load from resonant.json");
    const project = state.selectedProject;
    assert.equal(project, "context-engineering");

    const created: string[] = [];
    for (const launcher of [undefined, "claude"]) {
      const result = await call("workspace.tab.new", launcher ? { project_id: project, launcher } : { project_id: project }, op());
      created.push((result as { tab_id: string }).tab_id);
    }
    const [first, second] = created;
    state = await snapshot();
    const tabs = () => state.projects.find(entry => entry.id === project)!.tabs;
    assert.deepEqual(tabs().map(tab => tab.id), created, "two terminals in the selected project");
    assert.ok(created.every(id => state.materializedTabs.includes(id)), "both terminals are materialized");
    process.stdout.write(`Two terminals: ${created.join(", ")}\n`);

    const id = Bun.spawnSync(["/usr/bin/swift", "-e", windowProbe, String(instance.pid)], { env: toolEnv }).stdout.toString().trim();
    assert.match(id, /^\d+$/, "workspace window found");
    await Bun.sleep(500);
    assert.equal(Bun.spawnSync(["/usr/sbin/screencapture", "-x", "-o", "-l", id, join(scratch, "layout-b.png")]).exitCode, 0);
    process.stdout.write(`Capture: ${join(scratch, "layout-b.png")}\n`);

    assert.deepEqual((await callAs(instance.socketPath, harnessToken, "debug.counters")).capabilities, ["harness"],
      "the harness token gets the harness grant");
    const tokenless = await callAs(instance.socketPath, undefined, "tab.rename", { title: "none" });
    assert.deepEqual(tokenless.capabilities, []);
    assert.equal(tokenless.reply.error?.code, forbidden, "a call with no token is denied");

    let environments = tabEnvironments(instance.pid);
    for (let attempt = 0; created.some(id => !environments.has(id)) && attempt < 100; attempt++) {
      await Bun.sleep(100);
      environments = tabEnvironments(instance.pid);
    }
    const envA = environments.get(first);
    const envB = environments.get(second);
    assert.ok(envA && envB, `each terminal's shell carries its tab variables (found ${[...environments.keys()].join(", ") || "none"})`);
    assert.equal(envA.RESONANT_SOCKET, instance.socketPath);
    assert.notEqual(envA.RESONANT_TAB_TOKEN, envB.RESONANT_TAB_TOKEN);
    assert.deepEqual((await callAs(instance.socketPath, envA.RESONANT_TAB_TOKEN, "tab.rename", { title: "probe" })).capabilities,
      ["tab"], "a tab token gets the tab grant");

    const renamed = await run([cli, "tab", "rename", "cli-a"], envA);
    assert.equal(renamed.code, 0, `CLI call succeeds: ${renamed.stderr}`);
    const bridge = await run([cli, "mcp"], envB, [
      { jsonrpc: "2.0", id: 1, method: "initialize", params: { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "p1-vs", version: "1" } } },
      { jsonrpc: "2.0", method: "notifications/initialized" },
      { jsonrpc: "2.0", id: 2, method: "tools/call", params: { name: "rename_tab", arguments: { title: "bridge-b" } } },
    ].map(frame => JSON.stringify(frame)).join("\n") + "\n");
    const toolReply = bridge.stdout.trim().split("\n").map(line => JSON.parse(line)).find(frame => frame.id === 2);
    assert.ok(toolReply && !toolReply.error && !toolReply.result?.isError, `bridge call succeeds: ${bridge.stdout} ${bridge.stderr}`);
    state = await snapshot();
    assert.deepEqual(tabs().map(tab => tab.titleOverride), ["cli-a", "bridge-b"], "each call lands on its own tab");
    process.stdout.write("CLI call renamed its own tab; bridge call renamed its own tab\n");

    const opened = await callAs(instance.socketPath, envA.RESONANT_TAB_TOKEN, "file.open", { path: "README.md" });
    assert.ok(!opened.reply.error, `placeholder document opens: ${JSON.stringify(opened.reply)}`);
    state = await snapshot();
    const documentTab = tabs().find(tab => tab.kind === "file");
    assert.ok(documentTab && documentTab.origin === first, "the document opens in the caller's project with the caller as origin");
    process.stdout.write(`Placeholder document: ${documentTab.id}\n`);

    const crossTab = await callAs(instance.socketPath, envA.RESONANT_TAB_TOKEN, "workspace.tab.close", { tab_id: second });
    assert.equal(crossTab.reply.error?.code, forbidden, "a tab token cannot act on another tab");
    const noTokenCli = await run([cli, "tab", "rename", "none"], { RESONANT_SOCKET: instance.socketPath });
    assert.notEqual(noTokenCli.code, 0, "the CLI with no token is denied");

    await call("workspace.tab.close", { tab_id: first, discard_edits: false }, op());
    const revoked = await callAs(instance.socketPath, envA.RESONANT_TAB_TOKEN, "tab.rename", { title: "late" });
    assert.deepEqual(revoked.capabilities, [], "a closed tab's token gets no grant");
    assert.equal(revoked.reply.error?.code, forbidden, "a closed tab's token is denied");
    const lateCli = await run([cli, "tab", "rename", "late"], envA);
    assert.notEqual(lateCli.code, 0, "the CLI with a closed tab's token is denied");
    state = await snapshot();
    assert.deepEqual(tabs().map(tab => tab.titleOverride).filter(Boolean), ["bridge-b"], "denied calls changed nothing");

    const serialized = JSON.stringify(state);
    for (const token of [harnessToken, envA.RESONANT_TAB_TOKEN, envB.RESONANT_TAB_TOKEN]) {
      assert.ok(!serialized.includes(token), "no token in the snapshot");
    }
    process.stdout.write("Denied: cross-tab, no token, after close. No token in the snapshot\n");
  });
});
