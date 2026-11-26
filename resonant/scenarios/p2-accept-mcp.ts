// ui: background
import assert from "node:assert/strict";
import { mkdirSync } from "node:fs";
import { join } from "node:path";
import { withInstance } from "../scripts/harness";
import {
  Agent, agentRun, buildFakeAgents, configure, findTab, mcpSession, pass, tabStatus, underUiLock, workspace,
  type mcpExchange, type Snapshot,
} from "./p2-accept-fixture";

type Exchange = Awaited<ReturnType<typeof mcpExchange>>;

const project = "accept";
const tabTools = [
  "link_pull_request", "list_tab_pull_requests", "notes_append", "notes_read", "notes_update", "notify", "open_diff",
  "open_file", "rename_tab", "set_status", "todos_update", "todos_write", "unlink_pull_request",
];

const reply = (exchange: Exchange, id: number) => {
  const frame = exchange.frames.find(candidate => candidate.id === id);
  assert.ok(frame, `the bridge answers request ${id}: ${JSON.stringify(exchange)}`);
  return frame;
};
const toolNames = (exchange: Exchange) => (reply(exchange, 2).result.tools as { name: string }[]).map(tool => tool.name).sort();

async function main() {
  await withInstance({}, async instance => {
    const projectDir = join(instance.home, "project");
    mkdirSync(projectDir);
    const bin = buildFakeAgents(join(instance.home, "bin"));
    const claude = new Agent(join(instance.home, "mail/claude"));
    const codex = new Agent(join(instance.home, "mail/codex"));

    await instance.withControl(async ({ call }) => {
      const ws = workspace(call, "p2-accept-mcp");
      await configure(instance.home, {
        projects: [{ name: project, cwd: projectDir, color: "green" }],
        launchers: [
          { name: "Fake Claude", run: agentRun(bin.dir, "claude", claude.mailbox), computerUse: false },
          { name: "Fake Codex", run: agentRun(bin.dir, "codex", codex.mailbox) },
        ],
      }, ws, project);
      const tabs = { claude: await ws.newTab(project, "fake-claude"), codex: await ws.newTab(project, "fake-codex"),
        plain: await ws.newTab(project) };
      await claude.ready();
      await codex.ready();
      const titles = (snapshot: Snapshot) => Object.values(tabs).map(tab => findTab(snapshot, tab).titleOverride);
      const statuses = (snapshot: Snapshot) => Object.values(tabs).map(tab => tabStatus(findTab(snapshot, tab)));

      const session = await claude.send<Exchange>({ mcp: "resonant", messages: mcpSession(
        { name: "rename_tab", arguments: { title: "Agent renamed" } },
        { name: "set_status", arguments: { status: "working", detail: "running tests" } },
      ) });
      const initialize = reply(session, 1).result;
      assert.equal(initialize.serverInfo.name, "resonant");
      assert.equal(initialize.protocolVersion, "2025-06-18", "the bridge answers the client's protocol version");
      assert.ok(initialize.instructions, "initialize carries instructions");
      assert.deepEqual(toolNames(session), tabTools, "the bridge lists the tab tools and no harness method");
      pass("1 initialize", `resonant mcp from Claude's mcp.json answers initialize (${initialize.protocolVersion}) ` +
        `and lists ${tabTools.length} tools: ${tabTools.join(", ")}`);

      assert.ok(reply(session, 3).result?.content, `rename_tab succeeds: ${JSON.stringify(reply(session, 3))}`);
      assert.ok(reply(session, 4).result?.content, `set_status succeeds: ${JSON.stringify(reply(session, 4))}`);
      let snapshot = await ws.until("Claude's tab renamed and working", snapshot =>
        findTab(snapshot, tabs.claude).titleOverride === "Agent renamed" && statuses(snapshot)[0] === "working");
      assert.deepEqual(titles(snapshot), ["Agent renamed", null, null], "only Claude's own tab is renamed");
      assert.deepEqual(statuses(snapshot), ["working", "idle", "idle"], "only Claude's own tab changes status");
      pass("2 own tab", "tools/call rename_tab and set_status through Claude's bridge rename and set working on its own tab only");

      const codexSession = await codex.send<Exchange>({ mcp: "resonant", messages: mcpSession(
        { name: "rename_tab", arguments: { title: "Codex renamed" } },
      ) });
      assert.deepEqual(toolNames(codexSession), tabTools, "Codex's bridge, with only its env_vars allowlist, lists the tools");
      snapshot = await ws.until("Codex's tab renamed", snapshot => findTab(snapshot, tabs.codex).titleOverride === "Codex renamed");
      assert.deepEqual(titles(snapshot), ["Agent renamed", "Codex renamed", null], "Codex renames only its own tab");
      pass("3 codex bridge", "Codex's -c mcp_servers.resonant bridge gets the tab env through env_vars and renames only its tab");

      const before = await ws.snapshot();
      const tokenless = await claude.send<Exchange>({ mcp: "resonant", env: { RESONANT_TAB_TOKEN: "" }, messages: mcpSession(
        { name: "rename_tab", arguments: { title: "No token" } },
      ) });
      assert.ok(reply(tokenless, 1).result, "a tokenless bridge still answers initialize");
      assert.deepEqual(toolNames(tokenless), [], "a tokenless bridge lists no tools");
      assert.ok(reply(tokenless, 3).error, "a tokenless rename_tab is refused");
      await Bun.sleep(300);
      assert.deepEqual(titles(await ws.snapshot()), titles(before), "the tokenless call renamed nothing");
      pass("4 no token", "with an empty RESONANT_TAB_TOKEN the bridge answers initialize, lists no tools and refuses rename_tab");

      await claude.send({ exit: true });
      await codex.send({ exit: true });
    });
  });
}

await underUiLock(main);
