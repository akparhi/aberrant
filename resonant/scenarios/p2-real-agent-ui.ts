/**
 * P2-17b. Real Claude Code and Codex sessions in the app, recorded.
 *
 * Spends real agent quota: three short Claude turns on haiku and one Codex turn. The project folder is fixed, so
 * Claude asks for folder trust only on the first run. Codex's hook trust prompt is answered "Continue without
 * trusting" (question 36): the scenario never trusts a hook for the user and never passes a trust bypass.
 *
 * The scenario reads each terminal's text through its accessibility value, types through the harness, records the
 * window in 10 s segments, and leaves the evidence in `.tmp/verify/p2-17b/`.
 */
import assert from "node:assert/strict";
import { mkdirSync, readFileSync, readlinkSync, rmSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import { repoRoot, toolEnv } from "../scripts/env";
import { withInstance } from "../scripts/harness";
import { configure, findTab, pass, tabStatus, workspace, type Snapshot } from "./p2-accept-fixture";

const project = "real-agents";
const projectDir = "/private/tmp/resonant-p2-real-agent";
const evidence = join(repoRoot, ".tmp/verify/p2-17b");
const tabTools = [
  "link_pull_request", "list_tab_pull_requests", "notes_append", "notes_read", "notes_update", "notify", "open_diff",
  "open_file", "rename_tab", "set_status", "todos_update", "todos_write", "unlink_pull_request",
];
const down = "\\x1b[B";
const up = "\\x1b[A";
const arrowRight = "\\x1b[C";

/** The arrow keys that move a TUI list's cursor from `cursor` to `target`, then Enter (the harness adds it). */
const moveTo = (target: number, cursor: number) =>
  target > cursor ? down.repeat(target - cursor) : target < cursor ? up.repeat(cursor - target) : `${down}${up}`;

// Typed text passes through Ghostty's `text:` binding and the harness's `surface:text` target, so prompts hold no
// colon and no backslash. They also avoid `!`, which zsh expands inside double quotes.
const test = "This is an automated acceptance test of the resonant terminal. Do not run shell commands or edit files.";
const listAndSet = (word: string) => `${test} First reply with the names of all tools of the resonant MCP server, ` +
  `one per line, without the mcp__resonant__ prefix. Then call the resonant set_status tool with status needs_input ` +
  `and detail ${word}. Then reply with the single word done.`;
const setOnly = (word: string) => `Call the resonant set_status tool with status needs_input and detail ${word}, ` +
  `then reply with the single word done. Do not run shell commands or edit files.`;
// The app passes its isolated XDG_DATA_HOME to its shells, and Claude reinstalls itself there and re-links the user's
// ~/.local/bin/claude to it. `--allowedTools` takes several values, so `--` ends it before the prompt.
const claude = (prompt: string) =>
  `env -u XDG_DATA_HOME DISABLE_AUTOUPDATER=1 claude --model haiku --allowedTools mcp__resonant -- "${prompt}"`;

// The scenario runs inside an agent session whose markers would make the tab's Claude a child session; an app
// opened from the Dock has none of them.
const sessionMarkers = /^(CLAUDECODE|CLAUDE_PID|CLAUDE_AGENT_SDK_VERSION|CLAUDE_CODE_(ENTRYPOINT|SESSION_ID|CHILD_SESSION|SESSION_ATTENDED|CHILD_NOTES_DIR|MESSAGING_SOCKET|MESSAGING_TOKEN|EXECPATH))$/;
for (const name of Object.keys(toolEnv)) {
  if (sessionMarkers.test(name)) delete (toolEnv as Record<string, string | undefined>)[name];
}

const probeSource = String.raw`
import AppKit
import ApplicationServices
import Foundation

let pid = pid_t(CommandLine.arguments[2])!
func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success ? value : nil
}
func emit(_ value: Any) {
    print(String(data: try! JSONSerialization.data(withJSONObject: value), encoding: .utf8)!)
}
switch CommandLine.arguments[1] {
case "activate":
    guard NSRunningApplication(processIdentifier: pid)?.activate(options: []) == true else { exit(1) }
case "window":
    let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]
    let mine = all.filter { ($0[kCGWindowOwnerPID as String] as? Int32) == pid && ($0[kCGWindowLayer as String] as? Int) == 0 }
    let area = { (w: [String: Any]) -> Double in
        let b = w[kCGWindowBounds as String] as! [String: Double]
        return b["Width"]! * b["Height"]!
    }
    guard let window = mine.max(by: { area($0) < area($1) }) else { exit(1) }
    let b = window[kCGWindowBounds as String] as! [String: Double]
    emit(["id": window[kCGWindowNumber as String]!, "x": b["X"]!, "y": b["Y"]!, "w": b["Width"]!, "h": b["Height"]!])
case "text":
    guard AXIsProcessTrusted() else { exit(2) }
    var areas: [[String: Any]] = []
    func walk(_ element: AXUIElement, _ depth: Int) {
        if attribute(element, kAXRoleAttribute) as? String == kAXTextAreaRole as String {
            var point = CGPoint.zero
            if let position = attribute(element, kAXPositionAttribute) { AXValueGetValue(position as! AXValue, .cgPoint, &point) }
            areas.append(["x": Double(point.x), "value": attribute(element, kAXValueAttribute) as? String ?? ""])
        }
        guard depth < 40, let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] else { return }
        for child in children { walk(child, depth + 1) }
    }
    walk(AXUIElementCreateApplication(pid), 0)
    emit(areas.sorted { ($0["x"] as! Double) < ($1["x"] as! Double) })
default:
    exit(64)
}
`;

function buildProbe(directory: string) {
  mkdirSync(directory, { recursive: true });
  const probe = join(directory, "probe");
  writeFileSync(`${probe}.swift`, probeSource);
  const built = Bun.spawnSync(["/usr/bin/xcrun", "swiftc", "-O", "-o", probe, `${probe}.swift`], { env: toolEnv });
  assert.equal(built.exitCode, 0, `swiftc builds the probe: ${built.stderr}`);
  return (mode: "activate" | "window" | "text", pid: number) => {
    const ran = Bun.spawnSync([probe, mode, String(pid)]);
    assert.equal(ran.exitCode, 0, `probe ${mode} exits 0 (2 means no accessibility grant): ${ran.stderr}`);
    return mode === "activate" ? undefined : JSON.parse(ran.stdout.toString());
  };
}

/** Records a screen rectangle in back-to-back 10 s segments; `stop` waits for the last one and joins them. */
function record(rect: { x: number; y: number; w: number; h: number }, directory: string) {
  mkdirSync(directory, { recursive: true });
  const segments: string[] = [];
  let stopping = false;
  const loop = (async () => {
    while (!stopping) {
      const file = join(directory, `segment-${String(segments.length).padStart(3, "0")}.mov`);
      const area = `-R${Math.round(rect.x)},${Math.round(rect.y)},${Math.round(rect.w)},${Math.round(rect.h)}`;
      const segment = Bun.spawn(["/usr/sbin/screencapture", "-x", "-v", "-V", "10", area, file], { stdout: "ignore", stderr: "ignore" });
      await segment.exited;
      segments.push(file);
    }
  })();
  return async (output: string) => {
    stopping = true;
    await loop;
    writeFileSync(join(directory, "segments.txt"), segments.map(file => `file '${file}'`).join("\n") + "\n");
    const joined = Bun.spawnSync(["/opt/homebrew/bin/ffmpeg", "-y", "-loglevel", "error", "-f", "concat", "-safe", "0",
      "-i", join(directory, "segments.txt"), "-c", "copy", output]);
    assert.equal(joined.exitCode, 0, `ffmpeg joins ${segments.length} segments: ${joined.stderr}`);
    rmSync(directory, { recursive: true, force: true });
    const probe = Bun.spawnSync(["/opt/homebrew/bin/ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", output]);
    return Math.round(Number(probe.stdout.toString()));
  };
}

type Surface = { id: string; pid: number };
type HostState = { tabs: Record<string, { surfaces: Surface[] }> };

const claudeSettingsHash = () =>
  new Bun.CryptoHasher("sha256").update(readFileSync(join(homedir(), ".claude/settings.json"))).digest("hex");

const claudeLink = () => readlinkSync(join(homedir(), ".local/bin/claude"));

const elapsed = (start: number) => `${((Date.now() - start) / 1000).toFixed(1)} s`;

async function main() {
  mkdirSync(projectDir, { recursive: true });
  mkdirSync(evidence, { recursive: true });
  await withInstance({}, async instance => {
    const probe = buildProbe(join(instance.home, "bin"));
    const agentDir = join(instance.home, "state/agent");
    const notes: string[] = [];
    let stopRecording: ((output: string) => Promise<number>) | undefined;
    const settingsBefore = claudeSettingsHash();
    const linkBefore = claudeLink();

    try { await instance.withControl(async ({ call }) => {
      const ws = workspace(call, "p2-real-agent");
      const host = async () => await ws.perform("state") as HostState;
      const type = async (surface: string, text: string) => { await ws.perform("route-type", `${surface}:${text}`); };
      const screens = () => (probe("text", instance.pid) as { value: string }[]).map(area => area.value);
      const shot = (name: string) => {
        const window = probe("window", instance.pid);
        const file = join(evidence, `${name}.png`);
        assert.equal(Bun.spawnSync(["/usr/sbin/screencapture", "-x", "-o", `-l${window.id}`, file]).exitCode, 0);
        return file;
      };
      const saveScreens = (name: string) => writeFileSync(join(evidence, `${name}.txt`), screens().join("\n\n----- split -----\n\n"));

      await configure(instance.home, {
        projects: [{ name: project, cwd: projectDir, color: "green" }],
        launchers: [
          { name: "Claude", run: `${claude(listAndSet("alpha")).replace("claude ", "claude {claude.flags} ")}`, computerUse: false },
          { name: "Codex", run: `codex {codex.flags} "${listAndSet("delta")}"`, computerUse: false },
        ],
      }, ws, project);

      probe("activate", instance.pid);
      await Bun.sleep(500);
      const window = probe("window", instance.pid);
      stopRecording = record(window, join(instance.home, "recording"));

      const agentsOf = (snapshot: Snapshot, tab: string) => findTab(snapshot, tab).agents ?? [];
      const statuses = (snapshot: Snapshot, tab: string) => agentsOf(snapshot, tab).map(agent => agent.activity.status);
      /** Polls until `check` holds, keeping the trail of distinct values `track` reports. */
      async function watch<T>(what: string, track: (snapshot: Snapshot) => T, check: (value: T) => boolean,
        timeoutMs: number, onPoll?: () => Promise<void>) {
        const trail: string[] = [];
        const deadline = Date.now() + timeoutMs;
        for (;;) {
          const snapshot = await ws.snapshot();
          const value = track(snapshot);
          const shown = JSON.stringify(value);
          if (trail.at(-1) !== shown) trail.push(shown);
          if (check(value)) return trail;
          if (Date.now() > deadline) {
            try { saveScreens(`timeout-${what.replaceAll(" ", "-")}`); } catch {}
            assert.fail(`timed out waiting for ${what}; trail ${trail.join(" -> ")}`);
          }
          await onPoll?.();
          await Bun.sleep(25);
        }
      }

      // Claude asks once per folder whether to trust it. Answering it is the user's first-run step, not resonant setup.
      let trustAnswered = false;
      const answerFolderTrust = async (surface: string) => {
        if (trustAnswered) return;
        const screen = screens().find(text => text.includes("trust this folder"));
        if (!screen) return;
        const lines = screen.split("\n");
        const yes = lines.findIndex(line => line.includes("Yes, I trust this folder"));
        const cursor = lines.findIndex(line => line.includes("❯"));
        if (yes < 0 || cursor < 0) return;
        await type(surface, moveTo(yes, cursor));
        trustAnswered = true;
        notes.push(`Claude asked to trust ${projectDir}; the scenario chose "Yes, I trust this folder".`);
      };

      const start = Date.now();
      const tab = await ws.newTab(project, "claude");
      await ws.selectTab(tab);
      const left = (await host()).tabs[tab]!.surfaces[0]!.id;
      const claudeA = await watch("Claude A attached and its set_status", snapshot => statuses(snapshot, tab),
        value => value.length === 1 && value[0] === "needsInput", 120_000, () => answerFolderTrust(left));
      // The model may call set_status before it prints the list, so the list is read once the turn ends.
      const doneA = await watch("Claude A idle", snapshot => statuses(snapshot, tab), value => value[0] === "idle", 120_000);
      saveScreens("claude-a-turn");
      const listed = screens()[0]!;
      const missing = tabTools.filter(tool => !listed.includes(tool));
      assert.deepEqual(missing, [], `Claude's reply names every resonant tool; screen:\n${listed}`);
      shot("1-claude-listed");
      pass("1 claude", `launcher tab; Claude ${agentsOf(await ws.snapshot(), tab)[0]!.agent} attached by its SessionStart hook ` +
        `and listed all ${tabTools.length} resonant tools; status ${[...claudeA, ...doneA.slice(1)].join(" -> ")} ` +
        `(needsInput is its own set_status) in ${elapsed(start)}`);

      await ws.perform("split-right");
      const right = (await host()).tabs[tab]!.surfaces.map(surface => surface.id).find(id => id !== left)!;
      assert.ok(right, "the split joined the Claude tab");
      await Bun.sleep(1_500);
      // A shell in a split runs no launcher and starts in ~, so the split types the project folder and the flags the
      // launcher expands.
      const flags = `--settings '${agentDir}/claude-settings.json' --strict-mcp-config --mcp-config '${agentDir}/mcp.json'`;
      await type(right, `cd ${projectDir} && ${claude(setOnly("beta")).replace("claude ", `claude ${flags} `)}`);
      const pairB = await watch("Claude B attached and its set_status", snapshot => statuses(snapshot, tab),
        value => value.length === 2 && value[1] === "needsInput", 120_000);
      assert.ok(pairB.every(value => JSON.parse(value)[0] === "idle"), `Claude A stays idle while B reports: ${pairB.join(" -> ")}`);
      assert.equal(tabStatus(findTab(await ws.snapshot(), tab)), "needsInput", "the tab shows its waiting agent");
      shot("2-split-b-needs-input");
      const doneB = await watch("Claude B idle", snapshot => statuses(snapshot, tab), value => value[1] === "idle", 120_000);
      pass("2 split", `second Claude in a split of the same tab: [A, B] went ${[...pairB, ...doneB.slice(1)].join(" -> ")}`);

      // A TUI reads one burst of typed text as a paste and keeps its Enter as a newline. A later right arrow, a no-op at
      // the end of the input, carries the Enter that submits.
      await type(left, setOnly("gamma"));
      await Bun.sleep(300);
      await type(left, arrowRight);
      const pairA = await watch("Claude A set_status again", snapshot => statuses(snapshot, tab),
        value => value[0] === "needsInput", 120_000);
      assert.ok(pairA.every(value => JSON.parse(value)[1] === "idle"), `Claude B stays idle while A reports: ${pairA.join(" -> ")}`);
      shot("3-split-a-needs-input");
      const doneA2 = await watch("Claude A idle again", snapshot => statuses(snapshot, tab), value => value[0] === "idle", 120_000);
      saveScreens("claude-split");
      pass("3 separate", `A's second set_status in the same split tab: [A, B] went ${[...pairA, ...doneA2.slice(1)].join(" -> ")}; ` +
        `each set_status changed only its own agent`);

      const codexStart = Date.now();
      const codexTab = await ws.newTab(project, "codex");
      await ws.selectTab(codexTab);
      const codexSurface = (await host()).tabs[codexTab]!.surfaces[0]!.id;
      let hookPrompt: string | undefined;
      const answerHookTrust = async () => {
        if (hookPrompt) return;
        const screen = screens().find(text => text.includes("Continue without trusting"));
        if (!screen) return;
        hookPrompt = screen.split("\n").filter(line => /hook|trust/i.test(line)).map(line => line.trim()).join(" | ");
        writeFileSync(join(evidence, "codex-hook-prompt.txt"), screen);
        shot("4-codex-hook-prompt");
        const lines = screen.split("\n");
        const without = lines.findIndex(line => line.includes("Continue without trusting"));
        const cursor = lines.findIndex(line => /^\s*›\s*\d\./.test(line));
        assert.ok(without >= 0 && cursor >= 0, `found the hook prompt's cursor: ${screen}`);
        await type(codexSurface, moveTo(without, cursor));
      };
      const tabTrack = (snapshot: Snapshot) => {
        const entry = findTab(snapshot, codexTab);
        return { agents: (entry.agents ?? []).map(agent => agent.agent), status: tabStatus(entry) };
      };
      const codexTrail = await watch("Codex set_status", tabTrack, value => value.status === "needsInput", 180_000, answerHookTrust);
      const codexDone = await watch("Codex turn end", tabTrack, value => value.status === "idle", 120_000);
      saveScreens("codex-turn");
      const codexScreen = screens()[0]!;
      const codexMissing = tabTools.filter(tool => !codexScreen.includes(tool));
      assert.deepEqual(codexMissing, [], `Codex's reply names every resonant tool; screen:\n${codexScreen}`);
      shot("5-codex-done");
      const attached = JSON.parse(codexTrail.at(-1)!).agents.length > 0;
      pass("4 codex", `launcher tab with no trust bypass; ${hookPrompt ? `Codex asked "${hookPrompt}", answered ` +
        `"Continue without trusting"` : "Codex asked nothing about hooks"}; it listed all ${tabTools.length} resonant ` +
        `tools; tab ${attached ? "with the Codex agent attached" : "with no agent attached (no SessionStart hook ran)"} ` +
        `went ${[...codexTrail, ...codexDone.slice(1)].join(" -> ")} in ${elapsed(codexStart)}`);
      notes.push(hookPrompt ? `Codex hook trust prompt: ${hookPrompt}` : "Codex showed no hook trust prompt.");
    }); } finally {
      if (stopRecording) {
        const seconds = await stopRecording(join(evidence, "p2-17b.mov"));
        process.stdout.write(`recording: ${seconds} s of the window in ${join(evidence, "p2-17b.mov")}\n`);
      }
    }
    assert.equal(claudeSettingsHash(), settingsBefore, "~/.claude/settings.json is unchanged");
    assert.equal(claudeLink(), linkBefore, "~/.local/bin/claude still points at the user's install");
    pass("5 isolation", `~/.claude/settings.json unchanged (sha256 ${settingsBefore.slice(0, 12)}); ~/.local/bin/claude ` +
      `still -> ${linkBefore}; ${notes.join(" ")}`);
  });
}

// The gate holds the UI lock around a `-ui` scenario; run it alone under `lockf -k /tmp/resonant-ui-$UID.lock`.
try {
  await main();
} catch (error) {
  console.error(error instanceof Error ? error.stack ?? error.message : "Scenario failed");
  process.exitCode = 1;
}
