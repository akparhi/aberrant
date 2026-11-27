// ui: background
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { repoRoot } from "../scripts/env";
import { withInstance } from "../scripts/harness";
import {
  Agent, agentRun, buildFakeAgents, configure, findTab, mcpSession, pass, projectStatus, tabEnv, tabStatus, underUiLock,
  workspace, type mcpExchange, type Ran, type Snapshot,
} from "./p2-accept-fixture";

type Exchange = Awaited<ReturnType<typeof mcpExchange>>;

const project = "accept";
const cli = join(repoRoot, "macos/build/Debug/Ghostty.app/Contents/MacOS/aberrant");

/** Claude hook payloads in the shape PB-02 recorded from Claude Code 2.1.332. */
function claudeSession(sessionID: string, cwd: string) {
  const base = { session_id: sessionID, transcript_path: `/fixture/${sessionID}.jsonl`, cwd };
  return {
    start: { ...base, hook_event_name: "SessionStart", source: "startup", model: "claude-haiku-5-5" },
    prompt: { ...base, hook_event_name: "UserPromptSubmit", prompt: "Run the tests", permission_mode: "default" },
    tool: { ...base, hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: { command: "bun test" } },
    permission: { ...base, hook_event_name: "PermissionRequest", tool_name: "Bash", tool_input: { command: "rm -rf build" } },
    stop: { ...base, hook_event_name: "Stop", stop_hook_active: false },
    end: { ...base, hook_event_name: "SessionEnd", reason: "prompt_input_exit" },
  };
}

/** PB-03's recorded Codex SessionStart hook and notify payloads. */
function codexRecording() {
  const read = (name: string) => readFileSync(join(repoRoot, "aberrant/fixtures/hooks/codex", name), "utf8")
    .trim().split("\n").map(line => JSON.parse(line));
  const start = read("session-start.jsonl")[0].payload;
  const notify = read("notify.jsonl").map(row => JSON.parse(row.args[1]))
    .find(payload => payload["thread-id"] === start.session_id);
  assert.ok(notify, "the Codex recording has a notify for its session");
  return { start, notify };
}

const ok = (ran: Ran, what: string) => assert.equal(ran.code, 0, `${what} exits 0: ${ran.stderr}`);

async function main() {
  await withInstance({}, async instance => {
    const projectDir = join(instance.home, "project");
    const bin = buildFakeAgents(join(instance.home, "bin"));
    const mail = (name: string) => join(instance.home, "mail", name);
    const agents = { claude: new Agent(mail("claude")), codex: new Agent(mail("codex")),
      first: new Agent(mail("first")), second: new Agent(mail("second")) };
    Bun.spawnSync(["/bin/mkdir", "-p", projectDir]);

    await instance.withControl(async ({ call }) => {
      const ws = workspace(call, "p2-accept-hooks");
      await configure(instance.home, {
        projects: [{ name: project, cwd: projectDir, color: "green" }],
        launchers: [
          { name: "Fake Claude", run: agentRun(bin.dir, "claude", agents.claude.mailbox), computerUse: false },
          { name: "Fake Codex", run: agentRun(bin.dir, "codex", agents.codex.mailbox) },
          { name: "Two Claudes", computerUse: false,
            run: `${agentRun(bin.dir, "claude", agents.first.mailbox)} & ${agentRun(bin.dir, "claude", agents.second.mailbox)}; wait` },
        ],
      }, ws, project);

      const tabs = {
        claude: await ws.newTab(project, "fake-claude"),
        codex: await ws.newTab(project, "fake-codex"),
        two: await ws.newTab(project, "two-claudes"),
      };
      const ready = { claude: await agents.claude.ready(), codex: await agents.codex.ready(),
        first: await agents.first.ready(), second: await agents.second.ready() };
      for (const [name, tab] of [["claude", tabs.claude], ["codex", tabs.codex], ["first", tabs.two], ["second", tabs.two]] as const) {
        assert.equal(ready[name].env.ABERRANT_TAB_ID?.toUpperCase(), tab, `${name} runs in its launcher tab`);
        assert.ok(ready[name].env.ABERRANT_TAB_TOKEN, `${name} inherits a tab token`);
      }
      assert.notEqual(ready.first.agentPid, ready.second.agentPid, "the two Claudes are separate processes");
      pass("0 setup", `three launcher tabs; four fake agents run in their tabs with the tab env and no setup step`);

      const status = (snapshot: Snapshot, tab: string) => tabStatus(findTab(snapshot, tab));
      const agentsOf = (snapshot: Snapshot, tab: string) => findTab(snapshot, tab).agents ?? [];
      const others = (snapshot: Snapshot, tab: string) => Object.values(tabs).filter(id => id !== tab)
        .map(id => status(snapshot, id));

      await ws.selectTab(tabs.claude);
      const session = claudeSession("59c2829b-f48b-4c47-80a7-8fa0e8f72c5b", projectDir);
      ok(await agents.claude.send({ hook: session.start }), "SessionStart hook");
      await ws.until("Claude attached", snapshot => agentsOf(snapshot, tabs.claude).length === 1);
      const steps = [
        ["UserPromptSubmit", session.prompt, "working"],
        ["PreToolUse", session.tool, "working"],
        ["PermissionRequest", session.permission, "needsInput"],
        ["PreToolUse", session.tool, "working"],
        ["Stop", session.stop, "idle"],
      ] as const;
      const trail = [];
      for (const [event, payload, expected] of steps) {
        ok(await agents.claude.send({ hook: payload }), `${event} hook`);
        const snapshot = await ws.until(`${event} gives ${expected}`, snapshot =>
          status(snapshot, tabs.claude) === expected && projectStatus(snapshot, project) === expected);
        assert.deepEqual(others(snapshot, tabs.claude), ["idle", "idle"], `${event} leaves the other tabs idle`);
        trail.push(`${event} ${expected}`);
      }
      pass("1 claude replay", `through aberrant hook claude, tab and project row went ${trail.join(", ")}; other tabs stayed idle`);

      const before = findTab(await ws.snapshot(), tabs.claude);
      ok(await agents.claude.send({ hook: session.prompt, env: { ABERRANT_TAB_TOKEN: "" } }), "tokenless hook");
      const orphan = Bun.spawnSync(["/bin/sh", "-c", `'${cli}' hook claude`],
        { env: tabEnv(ready.claude), stdin: new Blob([JSON.stringify(session.prompt)]) });
      assert.equal(orphan.exitCode, 0, `a hook with no agent ancestor exits 0: ${orphan.stderr}`);
      await Bun.sleep(300);
      assert.deepEqual(findTab(await ws.snapshot(), tabs.claude), before, "neither event changed the tab");
      pass("2 no token", "UserPromptSubmit with an empty token, and one from a process with no claude ancestor, change nothing");

      ok(await agents.claude.send({ hook: session.end }), "SessionEnd hook");
      await ws.until("Claude detached", snapshot => agentsOf(snapshot, tabs.claude).length === 0);
      pass("3 session end", "SessionEnd removes the agent from its tab");

      const codex = codexRecording();
      ok(await agents.codex.send({ hook: codex.start }), "Codex SessionStart hook");
      let snapshot = await ws.until("Codex attached", snapshot => agentsOf(snapshot, tabs.codex).length === 1);
      assert.deepEqual(agentsOf(snapshot, tabs.codex).map(agent => agent.agent), ["codex"]);
      ok(await agents.codex.send({ notify: { ...codex.notify, "thread-id": "01a21809-0000-7000-8000-000000000000" } }),
        "notify for another thread");
      await Bun.sleep(300);
      assert.equal(agentsOf(await ws.snapshot(), tabs.codex)[0]!.activity.unread, false, "another thread's notify is ignored");
      ok(await agents.codex.send({ notify: codex.notify }), "Codex notify");
      snapshot = await ws.until("hidden Codex tab unread after its turn", snapshot =>
        agentsOf(snapshot, tabs.codex)[0]?.activity.unread === true);
      assert.equal(status(snapshot, tabs.codex), "idle");
      pass("4 codex replay", "SessionStart hook attaches codex; its agent-turn-complete notify marks the hidden tab unread " +
        "and idle; a notify for another thread does nothing");

      const setStatus = await agents.codex.send<Exchange>({ mcp: "aberrant", messages: mcpSession(
        { name: "set_status", arguments: { status: "working", detail: "running tests" } },
      ) });
      const reply = setStatus.frames.find(frame => frame.id === 3);
      assert.ok(reply?.result?.content, `set_status succeeds: ${JSON.stringify(setStatus)}`);
      await ws.until("set_status gives the hooked Codex tab working", snapshot =>
        status(snapshot, tabs.codex) === "working" && agentsOf(snapshot, tabs.codex)[0]?.activity.status === "working");
      ok(await agents.codex.send({ notify: codex.notify }), "Codex notify after set_status");
      await ws.until("the next notify gives idle", snapshot => status(snapshot, tabs.codex) === "idle");
      pass("4b codex set_status", "with the Codex hook attached, set_status working through its bridge sets the tab " +
        "working, and its next notify sets it idle: the latest report wins");

      await ws.selectTab(tabs.two);
      const first = claudeSession("7fe529de-397e-451b-ab7e-93a316819411", projectDir);
      const second = claudeSession("7247dc0f-eb06-4b08-84d3-62660e3b56e7", projectDir);
      ok(await agents.first.send({ hook: first.start }), "first SessionStart");
      await ws.until("first attached", snapshot => agentsOf(snapshot, tabs.two).length === 1);
      ok(await agents.second.send({ hook: second.start }), "second SessionStart");
      await ws.until("second attached", snapshot => agentsOf(snapshot, tabs.two).length === 2);
      const pair = (snapshot: Snapshot) => agentsOf(snapshot, tabs.two).map(agent => agent.activity.status).join(",");
      ok(await agents.first.send({ hook: first.prompt }), "first prompt");
      await ws.until("first working, second idle", snapshot => pair(snapshot) === "working,idle");
      ok(await agents.second.send({ hook: second.permission }), "second permission");
      snapshot = await ws.until("first working, second needs input", snapshot => pair(snapshot) === "working,needsInput");
      assert.equal(status(snapshot, tabs.two), "needsInput");
      ok(await agents.first.send({ hook: first.stop }), "first stop");
      snapshot = await ws.until("first idle, second still needs input", snapshot => pair(snapshot) === "idle,needsInput");
      assert.equal(projectStatus(snapshot, project), "needsInput", "the project row shows the waiting agent");
      ok(await agents.second.send({ hook: { ...second.permission, session_id: first.start.session_id } }),
        "second agent claiming the first's session");
      await Bun.sleep(300);
      assert.equal(pair(await ws.snapshot()), "idle,needsInput", "a hook names its agent by ancestry, not session id");
      pass("5 two agents", "two Claudes in one tab keep separate status (working,idle -> working,needsInput -> " +
        "idle,needsInput); the tab and project row show needsInput; a hook with the other's session id changes nothing");

      for (const agent of Object.values(agents)) await agent.send({ exit: true });
    });
  });
}

await underUiLock(main);
