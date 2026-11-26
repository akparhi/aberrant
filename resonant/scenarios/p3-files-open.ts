// Opens a file from the Files tree and from an agent's `open_file` call, edits it and saves it with ⌘S. Then the
// editor follows a rewrite on disk, shows the conflict bar for a rewrite under an unsaved draft, and the Changes list
// counts the edits, gives the untracked file its line count and opens a diff tab. The project is a linked worktree, so
// its index and HEAD live outside the project folder: a disk change updates the tree's badge in place, and `git add`
// run from outside the project updates Changes. Last, a file and a folder created and then deleted on disk show and leave
// the open tree without collapsing it or closing a tab.
// It takes the UI lock itself because it drives the window through accessibility and captures it.
import assert from "node:assert/strict";
import { randomBytes, randomUUID } from "node:crypto";
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { createConnection } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { createInterface } from "node:readline";
import { repoRoot, toolEnv } from "../scripts/env";
import { builtApp } from "../scripts/launch";

const uiLock = `/tmp/resonant-ui-${process.getuid?.()}.lock`;
const lockHeld = "RESONANT_UI_LOCK_HELD";
const app = builtApp(repoRoot, "Debug");
const cli = join(app, "Contents/MacOS/resonant");
const token = randomBytes(32).toString("hex");
const project = "files";
const shots = join(repoRoot, ".tmp/verify/p3-15a");
const typed = "// edited\n";
const source = "import SwiftUI\n\nstruct ProjectRow: View {\n    var body: some View { Text(\"row\") }\n}\n";
const untracked = "# Notes\n\none\ntwo\nthree\n";

const probeSource = String.raw`
import AppKit
import ApplicationServices

struct Failure: Error, CustomStringConvertible { let description: String }

func attribute<T>(_ element: AXUIElement, _ key: String) -> T? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
    return value as? T
}

/// Waits up to 5 s: on a loaded machine the window can lag the control socket.
func window(_ pid: pid_t) throws -> AXUIElement {
    for _ in 0..<50 {
        let windows: [AXUIElement] = attribute(AXUIElementCreateApplication(pid), kAXWindowsAttribute) ?? []
        if let window = windows.first(where: { (attribute($0, kAXSubroleAttribute) as String?) == kAXStandardWindowSubrole }) {
            return window
        }
        Thread.sleep(forTimeInterval: 0.1)
    }
    throw Failure(description: "no workspace window")
}

func all(_ root: AXUIElement, _ test: (AXUIElement) -> Bool) -> [AXUIElement] {
    var found = test(root) ? [root] : []
    for child in (attribute(root, kAXChildrenAttribute) as [AXUIElement]?) ?? [] { found += all(child, test) }
    return found
}

let labels = [kAXDescriptionAttribute, kAXTitleAttribute, kAXIdentifierAttribute]

func labelled(_ element: AXUIElement, _ text: String) -> Bool {
    labels.contains { (attribute(element, $0) as String?) == text }
}

func element(_ pid: pid_t, _ text: String) throws -> AXUIElement {
    guard let match = all(try window(pid), { labelled($0, text) }).first else { throw Failure(description: "no element \"\(text)\"") }
    return match
}

func activate(_ pid: pid_t) {
    AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
}

/// The app's largest normal window; screencapture sometimes refuses a window mid-redraw, so it tries again.
func capture(_ pid: pid_t, _ path: String) throws {
    func area(_ window: [String: Any]) -> Double {
        let bounds = window[kCGWindowBounds as String] as? [String: Double] ?? [:]
        return (bounds["Width"] ?? 0) * (bounds["Height"] ?? 0)
    }
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    guard let id = windows.filter({
        $0[kCGWindowOwnerPID as String] as? Int32 == pid && $0[kCGWindowLayer as String] as? Int == 0
    }).max(by: { area($0) < area($1) })?[kCGWindowNumber as String] as? CGWindowID else { throw Failure(description: "no CG window") }
    for _ in 0..<5 {
        let tool = Process()
        tool.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        tool.arguments = ["-x", "-o", "-l", String(id), path]
        try tool.run()
        tool.waitUntilExit()
        if tool.terminationStatus == 0 { return }
        Thread.sleep(forTimeInterval: 0.2)
    }
    throw Failure(description: "capture failed")
}

let args = CommandLine.arguments
do {
    let pid = pid_t(args[2])!
    var result: Any = [String: Any]()
    switch args[1] {
    case "focus": activate(pid)
    case "exists": result = ["exists": (try? element(pid, args[3])) != nil]
    case "value": result = ["value": (attribute(try element(pid, args[3]), kAXValueAttribute) as String?) as Any? ?? NSNull()]
    case "press":
        guard AXUIElementPerformAction(try element(pid, args[3]), kAXPressAction as CFString) == .success else {
            throw Failure(description: "press refused: \(args[3])")
        }
    case "labels":
        result = all(try window(pid)) { _ in true }.compactMap { element -> String? in
            let text = labels.compactMap { attribute(element, $0) as String? }.filter { !$0.isEmpty }.joined(separator: " | ")
            return text.isEmpty ? nil : text
        }
    case "capture": try capture(pid, args[3])
    default: throw Failure(description: "unknown command \(args[1])")
    }
    print(String(decoding: try JSONSerialization.data(withJSONObject: result), as: UTF8.self))
} catch {
    FileHandle.standardError.write(Data("\(error)\n".utf8))
    exit(1)
}
`;

type Tab = { id: string; kind: string; path?: string; origin: string | null; isPreview: boolean; hasUnsavedEdits: boolean };
type Entry = { id: string; selectedTab: string | null; tabs: Tab[]; panel: { open: boolean; upper: string } };
type Snapshot = { projects: Entry[] };
type Mounted = { tab: string; kind: string; loaded: boolean; text: string; conflict: string | null };
type Call = (method: string, params?: unknown) => Promise<unknown>;
type Probe = <T>(...args: string[]) => T;

const pass = (check: string, detail: string) => process.stdout.write(`PASS ${check}: ${detail}\n`);

function frontmostPid() {
  const front = Bun.spawnSync(["/usr/bin/lsappinfo", "front"]);
  const info = Bun.spawnSync(["/usr/bin/lsappinfo", "info", "-only", "pid", front.stdout.toString().trim()]);
  return info.stdout.toString().match(/\bpid\s*=\s*(\d+)/)?.[1];
}

function git(cwd: string, ...args: string[]) {
  const result = Bun.spawnSync(["/usr/bin/git", "-C", cwd, "-c", "user.name=p3", "-c", "user.email=p3@example.invalid",
    "-c", "commit.gpgsign=false", ...args], { env: toolEnv });
  assert.ok(result.success, `git ${args.join(" ")}: ${result.stderr}`);
  return result.stdout.toString();
}

/** A linked worktree of a repository with a committed source file, README, LICENSE and changelog, an unstaged README edit and
 *  an untracked note. The shell reports its tab's environment so the scenario can call `open_file` with the tab's
 *  own token. */
function writeFixture(home: string) {
  const repo = join(home, "repo");
  const projectDir = join(home, "project");
  const reports = join(home, "reports");
  for (const dir of ["config/ghostty", "state", "repo/Sources", "reports"]) mkdirSync(join(home, dir), { recursive: true, mode: 0o700 });
  writeFileSync(join(repo, "Sources/ProjectRow.swift"), source);
  writeFileSync(join(repo, "README.md"), "# Fixture\n");
  writeFileSync(join(repo, "LICENSE"), "MIT\n");
  writeFileSync(join(repo, "CHANGELOG.md"), "# Changelog\n");
  git(repo, "init", "-q", "-b", "main");
  git(repo, "add", ".");
  git(repo, "commit", "-qm", "fixture");
  git(repo, "worktree", "add", "-q", "-b", "feature", projectDir);
  writeFileSync(join(projectDir, "README.md"), "# Fixture\n\nChanged.\n");
  writeFileSync(join(projectDir, "notes.md"), untracked);

  const script = join(home, "tab.sh");
  writeFileSync(script, `(umask 077; { /usr/bin/env; echo PROBE_END=1; } > ${reports}/shell-$$.env)\n`);
  const input = join(home, "surface-input");
  writeFileSync(input, ` unset HISTFILE; . '${script}'\n`);
  writeFileSync(join(home, "config/ghostty/config.ghostty"),
    `window-save-state = never\nconfirm-close-surface = false\nquit-after-last-window-closed = true\ninput = path:${input}\n`);
  writeFileSync(join(home, "config/resonant.json"), JSON.stringify({
    projects: [{ name: project, cwd: projectDir, color: "purple" }],
  }));
  const gitDir = git(projectDir, "rev-parse", "--path-format=absolute", "--git-dir").trim();
  assert.ok(!gitDir.startsWith(projectDir + "/"), `the worktree's git dir ${gitDir} sits outside the project`);
  return { projectDir, reports, gitDir };
}

function tabEnv(reports: string, tab: string) {
  for (const name of readdirSync(reports).filter(file => file.startsWith("shell-"))) {
    const text = readFileSync(join(reports, name), "utf8");
    if (!text.endsWith("PROBE_END=1\n")) continue;
    const env = new Map(text.split("\n").map(line => line.match(/^(RESONANT_[A-Z_]+)=(.*)$/)).filter(match => match !== null)
      .map(([, key, value]) => [key, value]));
    if (env.get("RESONANT_TAB_ID")?.toUpperCase() === tab) return env;
  }
  return undefined;
}

async function control(socketPath: string, inspect: (call: Call) => Promise<void>) {
  for (let attempt = 0; !existsSync(socketPath); attempt++) {
    if (attempt > 200) throw new Error(`No control socket at ${socketPath}`);
    await Bun.sleep(50);
  }
  const socket = createConnection(socketPath);
  const frames = createInterface({ input: socket, crlfDelay: Infinity })[Symbol.asyncIterator]();
  socket.on("error", () => socket.destroy());
  let id = 0;
  const call: Call = async (method, params) => {
    const op = method === "hello" ? undefined : { client: "p3-files-open", key: randomUUID() };
    socket.write(JSON.stringify({ jsonrpc: "2.0", id: ++id, method, params, op }) + "\n");
    const next = await frames.next();
    assert.ok(!next.done, `Connection closed during ${method}`);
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

async function launch(home: string, probePath: string, inspect: (call: Call, probe: Probe) => Promise<void>) {
  const env: Record<string, string | undefined> = {
    ...toolEnv,
    RESONANT_HOME: home,
    RESONANT_HARNESS_TOKEN: token,
    XDG_CONFIG_HOME: join(home, "config"),
    XDG_DATA_HOME: join(home, "data"),
    XDG_STATE_HOME: join(home, "state"),
    XDG_CACHE_HOME: join(home, "cache"),
    CFFIXED_USER_HOME: join(home, "user"),
    LLVM_PROFILE_FILE: join(home, "%p.profraw"),
    GHOSTTY_CONFIG_PATH: undefined,
    RESONANT_SOCKET: undefined,
    RESONANT_TAB_ID: undefined,
    RESONANT_TAB_TOKEN: undefined,
  };
  const child = Bun.spawn([join(app, "Contents/MacOS/ghostty")], { cwd: home, env, stdout: "ignore", stderr: "ignore" });
  const probe: Probe = (...args) => {
    const result = Bun.spawnSync([probePath, args[0], String(child.pid), ...args.slice(1)]);
    if (!result.success) throw new Error(`probe ${args.join(" ")}: ${result.stderr.toString().trim()}`);
    return JSON.parse(result.stdout.toString());
  };
  try {
    await control(join(home, "state/control.sock"), call => inspect(call, probe));
  } finally {
    child.kill("SIGKILL");
    await child.exited;
  }
}

/** Polls `read` until `accept` holds; the watcher, git, the socket and SwiftUI each land a beat after the cause. */
async function eventually<T>(label: string, read: () => T | Promise<T>, accept: (value: T) => boolean, tries = 150) {
  const attempt = async () => { try { return { value: await read() }; } catch (error) { return { error }; } };
  let latest = await attempt();
  for (let n = 0; !("value" in latest && accept(latest.value)) && n < tries; n++) {
    await Bun.sleep(100);
    latest = await attempt();
  }
  assert.ok("value" in latest && accept(latest.value), `${label}: got ${"value" in latest ? JSON.stringify(latest.value) : latest.error}`);
  return latest.value;
}

/** The `resonant mcp` bridge an agent runs, calling one tool with the tab's own socket and token. */
function mcpCall(env: Map<string, string>, tool: string, args: unknown) {
  const frames = [
    { jsonrpc: "2.0", id: 1, method: "initialize", params: { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "p3", version: "1" } } },
    { jsonrpc: "2.0", method: "notifications/initialized" },
    { jsonrpc: "2.0", id: 2, method: "tools/call", params: { name: tool, arguments: args } },
  ];
  const run = Bun.spawnSync([cli, "mcp"], {
    env: { PATH: "/usr/bin:/bin", RESONANT_SOCKET: env.get("RESONANT_SOCKET"), RESONANT_TAB_TOKEN: env.get("RESONANT_TAB_TOKEN") },
    stdin: Buffer.from(frames.map(frame => JSON.stringify(frame)).join("\n") + "\n"),
    timeout: 15_000,
  });
  const reply = run.stdout.toString().trim().split("\n").filter(Boolean).map(line => JSON.parse(line)).find(frame => frame.id === 2);
  assert.ok(reply && !reply.error && !reply.result?.isError, `${tool} through the bridge: ${run.stdout} ${run.stderr}`);
}

async function scenario(scratch: string) {
  assert.ok(existsSync(cli), `Build the app first. Missing ${cli}`);
  const probePath = join(scratch, "probe");
  await Bun.write(join(scratch, "probe.swift"), probeSource);
  const build = Bun.spawnSync(["/usr/bin/xcrun", "swiftc", "-O", join(scratch, "probe.swift"), "-o", probePath], { env: toolEnv });
  assert.ok(build.success, `Probe build failed\n${build.stderr}`);
  mkdirSync(shots, { recursive: true });

  const home = join(scratch, "home");
  const { projectDir, reports, gitDir } = writeFixture(home);
  const sourcePath = join(projectDir, "Sources/ProjectRow.swift");

  await launch(home, probePath, async (call, probe) => {
    const entry = async () => ((await call("debug.snapshot")) as Snapshot).projects.find(item => item.id === project)!;
    const mounted = async () => ((await call("debug.perform", { action: "documents", target: "" })) as { mounted: Mounted | null }).mounted;
    const shown = (label: string) => () => probe<{ exists: boolean }>("exists", label).exists;
    const value = (label: string) => () => probe<{ value: string | null }>("value", label).value;
    const shownFile = (tab: string, text: string) => eventually(`tab ${tab.slice(0, 8)} shows the file`, mounted,
      next => next?.tab === tab && next.loaded && next.text === text);

    const terminal = randomUUID().toUpperCase();
    await call("debug.perform", { action: "create-terminal", target: terminal });
    await call("debug.perform", { action: "show", target: terminal });
    probe("press", "Toggle panel");
    await eventually("the panel opens on Files", entry, next => next.panel.open && next.panel.upper === "files");
    await eventually("the Changes segment counts two files", shown("Changes, 2"), seen => seen);
    pass("count", "the Changes segment counts the unstaged README.md and the untracked notes.md");

    await eventually("the tree lists Sources", shown("Sources"), seen => seen);
    probe("press", "Sources");
    await eventually("Sources expands", shown("ProjectRow.swift"), seen => seen);
    probe("press", "ProjectRow.swift");
    const fromTree = await eventually("the tree opens a preview tab", entry, next => next.tabs.some(tab => tab.path === "Sources/ProjectRow.swift"));
    const treeTab = fromTree.tabs.find(tab => tab.path === "Sources/ProjectRow.swift")!;
    assert.deepEqual([treeTab.kind, treeTab.isPreview, fromTree.selectedTab], ["file", true, treeTab.id], "a single click opens a selected preview");
    await shownFile(treeTab.id, source);
    probe("capture", join(shots, "files.png"));
    pass("tree", `a click on ProjectRow.swift in the tree opened a preview tab showing the file; ${join(shots, "files.png")}`);

    assert.equal(await call("debug.perform", { action: "document-type", target: treeTab.id }), true, "typed into the editor");
    const edited = await eventually("the edit marks the tab unsaved and pins it", entry,
      next => next.tabs.some(tab => tab.id === treeTab.id && tab.hasUnsavedEdits && !tab.isPreview));
    assert.ok(edited);
    assert.equal(await call("debug.perform", { action: "document-save", target: "" }), true, "the window took ⌘S");
    await eventually("⌘S writes the draft", () => readFileSync(sourcePath, "utf8"), text => text === typed + source);
    await eventually("the saved tab is clean", entry, next => next.tabs.some(tab => tab.id === treeTab.id && !tab.hasUnsavedEdits));
    pass("save", "typing pinned the tab and marked it unsaved; ⌘S wrote the draft to disk and the tab is clean");

    const rewritten = "// rewritten by an agent\n" + source;
    writeFileSync(sourcePath, rewritten);
    await shownFile(treeTab.id, rewritten);
    pass("reload", "a rewrite on disk under a clean editor shows in the editor");

    await call("debug.perform", { action: "document-type", target: treeTab.id });
    await eventually("the second edit is unsaved", entry, next => next.tabs.some(tab => tab.id === treeTab.id && tab.hasUnsavedEdits));
    const conflicting = "// rewritten again\n" + source;
    writeFileSync(sourcePath, conflicting);
    await eventually("a rewrite under a draft shows the conflict bar", mounted,
      next => next?.conflict === "modified" && next.text.length === typed.length + rewritten.length);
    await eventually("the bar offers the disk version", shown("Use Disk Version"), seen => seen);
    probe("capture", join(shots, "conflict.png"));
    probe("press", "Use Disk Version");
    await eventually("the disk version replaces the draft", mounted, next => next?.conflict === null && next.text === conflicting);
    await eventually("taking the disk version leaves the tab clean", entry,
      next => next.tabs.some(tab => tab.id === treeTab.id && !tab.hasUnsavedEdits));
    pass("conflict", `a rewrite under an unsaved draft kept the draft and showed the conflict bar; Use Disk Version took the disk text; ${join(shots, "conflict.png")}`);

    await call("debug.perform", { action: "document-type", target: treeTab.id });
    await eventually("the draft over the disk version is unsaved", entry,
      next => next.tabs.some(tab => tab.id === treeTab.id && tab.hasUnsavedEdits));
    rmSync(sourcePath);
    await eventually("deleting the file under a draft shows the deleted bar", mounted, next => next?.conflict === "deleted");
    await eventually("the bar offers to keep the draft", shown("Keep Draft"), seen => seen);
    probe("press", "Keep Draft");
    await eventually("keeping the draft hides the bar", mounted, next => next?.conflict === null);
    const draft = (await mounted())!.text;
    assert.equal(await call("debug.perform", { action: "document-save", target: "" }), true, "the window took ⌘S");
    await eventually("⌘S writes the kept draft back", () => existsSync(sourcePath) ? readFileSync(sourcePath, "utf8") : "",
      text => text === draft);
    await eventually("the recreated file's tab is clean", entry, next => next.tabs.some(tab => tab.id === treeTab.id && !tab.hasUnsavedEdits));
    pass("deleted", "deleting the file under a draft showed the deleted bar; Keep Draft and ⌘S wrote the draft back");

    await eventually("the Changes segment counts the edited source", shown("Changes, 3"), seen => seen);
    probe("press", "Changes, 3");
    await eventually("the panel shows Changes", entry, next => next.panel.upper === "changes");
    const counts = await eventually("the untracked note has its line count", value("notes.md, Untracked"), text => text !== null);
    assert.equal(counts, `${untracked.split("\n").length - 1} additions, 0 deletions`);
    // The deletion already counted 3, so the row reads Deleted until the status after the save lands.
    await eventually("the recreated source lists as modified", shown("Sources/ProjectRow.swift, Modified"), seen => seen);
    probe("press", "Sources/ProjectRow.swift, Modified");
    const withDiff = await eventually("a Changes row opens a diff tab", entry,
      next => next.tabs.some(tab => tab.kind === "diff" && tab.path === "Sources/ProjectRow.swift"));
    const diffTab = withDiff.tabs.find(tab => tab.kind === "diff")!;
    await eventually("the diff loads", mounted, next => next?.tab === diffTab.id && next.kind === "diff" && next.loaded);
    probe("capture", join(shots, "changes-diff.png"));
    pass("changes", `Changes counts 3, notes.md shows "${counts}", a row opened the unstaged diff; ${join(shots, "changes-diff.png")}`);

    const env = await eventually("the terminal's shell reported its token", () => tabEnv(reports, terminal), found => found !== undefined);
    mcpCall(env!, "open_file", { path: "README.md" });
    const fromAgent = await eventually("open_file opens a tab", entry, next => next.tabs.some(tab => tab.kind === "file" && tab.path === "README.md"));
    const agentTab = fromAgent.tabs.find(tab => tab.path === "README.md" && tab.kind === "file")!;
    assert.equal(agentTab.origin, terminal, "the calling tab is the origin");
    await shownFile(agentTab.id, readFileSync(join(projectDir, "README.md"), "utf8"));
    await call("debug.perform", { action: "document-type", target: agentTab.id });
    await eventually("the agent's file is unsaved", entry, next => next.tabs.some(tab => tab.id === agentTab.id && tab.hasUnsavedEdits));
    await call("debug.perform", { action: "document-save", target: "" });
    await eventually("⌘S saves the agent's file", () => readFileSync(join(projectDir, "README.md"), "utf8"),
      text => text === typed + "# Fixture\n\nChanged.\n");
    probe("capture", join(shots, "open-file.png"));
    pass("open_file", `\`open_file\` through \`resonant mcp\` opened README.md from tab ${terminal.slice(0, 8)}, edited and saved; ${join(shots, "open-file.png")}`);

    probe("press", "Files");
    await eventually("the panel shows Files", entry, next => next.panel.upper === "files");
    await eventually("the tree lists LICENSE unchanged", value("LICENSE"), text => !text);
    writeFileSync(join(projectDir, "LICENSE"), "MIT\nEdited.\n");
    await eventually("the tree badges LICENSE once it changes on disk", value("LICENSE"), text => text === "Unstaged: Modified");
    await eventually("the Changes segment counts LICENSE", shown("Changes, 4"), seen => seen);
    // Reverting LICENSE as the changelog changes keeps the count at 4, so only the git status can redraw the tree.
    writeFileSync(join(projectDir, "LICENSE"), "MIT\n");
    writeFileSync(join(projectDir, "CHANGELOG.md"), "# Changelog\n\n- Edited.\n");
    await eventually("the tree badges CHANGELOG.md once it changes on disk", value("CHANGELOG.md"), text => text === "Unstaged: Modified");
    await eventually("the tree clears LICENSE's badge once it is reverted", value("LICENSE"), text => !text);
    assert.ok(shown("Changes, 4")(), "the Changes count is unchanged");
    probe("capture", join(shots, "tree-badge.png"));
    pass("tree-badge", `an edit and a revert on disk, with the Changes count unchanged, updated CHANGELOG.md's and LICENSE's badges in the open tree; ${join(shots, "tree-badge.png")}`);

    probe("press", "Changes, 4");
    await eventually("the panel shows Changes", entry, next => next.panel.upper === "changes");
    await eventually("nothing is staged yet", shown("Staged, 0 files"), seen => seen);
    git(home, `--git-dir=${gitDir}`, `--work-tree=${projectDir}`, "add", "CHANGELOG.md");
    await eventually("staging from outside the project lists CHANGELOG.md as staged", shown("Staged, 1 files"), seen => seen);
    probe("capture", join(shots, "staged.png"));
    pass("git-watch", `\`git add\` run from outside the linked worktree moved CHANGELOG.md to Staged; ${join(shots, "staged.png")}`);

    probe("press", "Files");
    await eventually("the panel shows Files", entry, next => next.panel.upper === "files");
    await eventually("the tree lists Sources", shown("Sources"), seen => seen);
    probe("press", "Sources");
    await eventually("Sources expands", shown("ProjectRow.swift"), seen => seen);
    const before = await entry();
    writeFileSync(join(projectDir, "Sources/Added.swift"), "struct Added {}\n");
    mkdirSync(join(projectDir, "Generated"));
    for (let file = 0; file < 200; file++) writeFileSync(join(projectDir, `Generated/file-${file}.txt`), "");
    await eventually("the expanded folder lists a file created on disk", shown("Added.swift"), seen => seen);
    await eventually("the root lists a folder created on disk", shown("Generated"), seen => seen);
    assert.ok(shown("ProjectRow.swift")(), "Sources stays expanded");
    probe("capture", join(shots, "tree-created.png"));
    rmSync(join(projectDir, "Sources/Added.swift"));
    rmSync(join(projectDir, "Generated"), { recursive: true });
    await eventually("the expanded folder drops a file deleted on disk", shown("Added.swift"), seen => !seen);
    await eventually("the root drops a folder deleted on disk", shown("Generated"), seen => !seen);
    assert.ok(shown("ProjectRow.swift")(), "Sources stays expanded");
    const after = await entry();
    assert.deepEqual([after.selectedTab, after.tabs.map(tab => tab.id)], [before.selectedTab, before.tabs.map(tab => tab.id)],
      "the open tabs and the selection survive");
    probe("capture", join(shots, "tree-deleted.png"));
    pass("tree-relist", `a file and a 200-file folder created on disk, then deleted, showed and left the open tree with Sources expanded and every tab kept; ${join(shots, "tree-created.png")}, ${join(shots, "tree-deleted.png")}`);
  });
}

if (process.env[lockHeld] !== "1") {
  const child = Bun.spawn(["/usr/bin/lockf", "-k", uiLock, process.execPath, import.meta.path], {
    env: { ...process.env, [lockHeld]: "1" }, stdout: "inherit", stderr: "inherit",
  });
  process.exitCode = await child.exited;
} else {
  const scratch = mkdtempSync(join(tmpdir(), "resonant-files-"));
  const returnTo = frontmostPid();
  try {
    await scenario(scratch);
    process.stdout.write("p3-files-open passed\n");
  } catch (error) {
    process.stderr.write(`${error instanceof Error ? error.message : error}\n`);
    process.exitCode = 1;
  } finally {
    const probePath = join(scratch, "probe");
    if (returnTo && existsSync(probePath)) Bun.spawnSync([probePath, "focus", returnTo]);
    rmSync(scratch, { recursive: true, force: true });
  }
}
