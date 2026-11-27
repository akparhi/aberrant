// ui: focus
// Links the fixture server's open pull request to terminal tab A through `resonant pr link` with A's own token. The
// sidebar shows the PR chip, and the PRs segment shows for A and hides for B. The Changes list heads with the PR's
// row, which opens the viewer, and so does the PRs list row. Fix on a failed check opens a Claude tab whose agent, a
// fake that records its arguments, gets the check's fix prompt as one argument. Pop out opens a pull request tab whose
// origin is A, and the PRs list then shows that PR's row selected. The sidebar chip opens the viewer again. Every
// GitHub request goes to the in-process fixture server, none is a mutation, and the app holds no connection to any
// other host.
// It takes the UI lock itself because it drives the window through accessibility and captures it.
import assert from "node:assert/strict";
import { randomBytes, randomUUID } from "node:crypto";
import { cpSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { createConnection } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { createInterface } from "node:readline";
import { repoRoot, toolEnv } from "../scripts/env";
import { startFixtureServer } from "../scripts/github-fixture";
import { builtApp } from "../scripts/launch";
import { holdUiLock } from "../scripts/ui-lock";

const app = builtApp(repoRoot, "Debug");
const cli = join(app, "Contents/MacOS/resonant");
const token = randomBytes(32).toString("hex");
const project = "prs";
const shots = join(repoRoot, ".tmp/verify/p5-18a");
const pullRequest = { repo: "ghostty-org/ghostty", number: 15360, url: "https://github.com/ghostty-org/ghostty/pull/15360" };
const title = JSON.parse(readFileSync(join(repoRoot, "resonant/fixtures/github/open/pull.json"), "utf8")).body.title as string;
// The apostrophe proves the prompt survives the launcher's shell quoting.
const failedCheck = "macOS test's suite";

// `~text` matches any element whose label contains the text; plain text must match a label exactly.
const probeSource = String.raw`
import AppKit
import ApplicationServices

struct Failure: Error, CustomStringConvertible { let description: String }

func attribute<T>(_ element: AXUIElement, _ key: String) -> T? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
    return value as? T
}

func window(_ pid: pid_t) throws -> AXUIElement {
    let windows: [AXUIElement] = attribute(AXUIElementCreateApplication(pid), kAXWindowsAttribute) ?? []
    guard let window = windows.first(where: { (attribute($0, kAXSubroleAttribute) as String?) == kAXStandardWindowSubrole }) else {
        throw Failure(description: "no workspace window")
    }
    return window
}

func all(_ root: AXUIElement, _ test: (AXUIElement) -> Bool) -> [AXUIElement] {
    var found = test(root) ? [root] : []
    for child in (attribute(root, kAXChildrenAttribute) as [AXUIElement]?) ?? [] { found += all(child, test) }
    return found
}

let labels = [kAXDescriptionAttribute, kAXTitleAttribute, kAXIdentifierAttribute, kAXValueAttribute]

func labelled(_ element: AXUIElement, _ query: String) -> Bool {
    let contains = query.hasPrefix("~")
    let text = contains ? String(query.dropFirst()) : query
    return labels.contains { key in
        guard let label = attribute(element, key) as String? else { return false }
        return contains ? label.contains(text) : label == text
    }
}

func matches(_ pid: pid_t, _ query: String) throws -> [AXUIElement] {
    all(try window(pid)) { labelled($0, query) }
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
    case "count": result = ["count": try matches(pid, args[3]).count]
    case "selected": result = ["count": try matches(pid, args[3]).filter { (attribute($0, kAXSelectedAttribute) as Bool?) == true }.count]
    case "press":
        guard let match = try matches(pid, args[3]).first else { throw Failure(description: "no element \"\(args[3])\"") }
        guard AXUIElementPerformAction(match, kAXPressAction as CFString) == .success else {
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

type Ref = { host: string; repo: string; number: number };
type Tab = { id: string; kind: string; origin: string | null; titleOverride: string | null; pullRequests?: Ref[]; pullRequest?: Ref };
type Entry = { id: string; selectedTab: string | null; tabs: (Tab & { launcher?: string | null })[]; panel: { open: boolean; upper: string; selectedPullRequest: Ref | null } };
type Snapshot = { projects: Entry[] };
type Call = (method: string, params?: unknown) => Promise<unknown>;
type Probe = <T>(...args: string[]) => T;

const pass = (check: string, detail: string) => process.stdout.write(`PASS ${check}: ${detail}\n`);

function frontmostPid() {
  const front = Bun.spawnSync(["/usr/bin/lsappinfo", "front"]);
  const info = Bun.spawnSync(["/usr/bin/lsappinfo", "info", "-only", "pid", front.stdout.toString().trim()]);
  return info.stdout.toString().match(/\bpid\s*=\s*(\d+)/)?.[1];
}

function git(cwd: string, ...args: string[]) {
  const result = Bun.spawnSync(["/usr/bin/git", "-C", cwd, "-c", "user.name=p5", "-c", "user.email=p5@example.invalid",
    "-c", "commit.gpgsign=false", ...args], { env: toolEnv });
  assert.ok(result.success, `git ${args.join(" ")}: ${result.stderr}`);
}

/** A repository with no remote, so branch sync never asks GitHub. Each shell reports its tab's environment so the
 *  scenario can link with the tab's own token. */
function writeFixture(home: string) {
  const projectDir = join(home, "project");
  const reports = join(home, "reports");
  for (const dir of ["config", "state", "project", "reports", "gh"]) mkdirSync(join(home, dir), { recursive: true, mode: 0o700 });
  writeFileSync(join(projectDir, "README.md"), "# Fixture\n");
  git(projectDir, "init", "-q", "-b", "main");
  git(projectDir, "add", ".");
  git(projectDir, "commit", "-qm", "fixture");

  const script = join(home, "tab.sh");
  writeFileSync(script, `(umask 077; { /usr/bin/env; echo PROBE_END=1; } > ${reports}/shell-$$.env)\n`);
  const input = join(home, "surface-input");
  writeFileSync(input, ` unset HISTFILE; . '${script}'\n`);
  const claudeArgs = join(reports, "claude-args");
  const fakeClaude = join(home, "fake-claude");
  writeFileSync(fakeClaude, `#!/bin/sh\nprintf '%s\\0' "$@" > '${claudeArgs}.tmp' && mv '${claudeArgs}.tmp' '${claudeArgs}'\n`, { mode: 0o700 });
  writeFileSync(join(home, "config/config"),
    `window-save-state = never\nconfirm-close-surface = false\nquit-after-last-window-closed = true\ninput = path:${input}\n` +
    `resonant-launcher = name:Claude,run:"'${fakeClaude}' {claude.flags}",computer-use:false\n`);
  writeFileSync(join(home, "config/resonant.json"), JSON.stringify({
    projects: [{ name: project, cwd: projectDir, color: "green" }],
  }));
  return { reports, claudeArgs };
}

/** The recorded pull requests, with the open one's first check failed. Returns the fix prompt that check asks for. */
function writeFailedCheckFixtures(root: string) {
  cpSync(join(repoRoot, "resonant/fixtures/github"), root, { recursive: true });
  const path = join(root, "open/graphql-core.json");
  const core = JSON.parse(readFileSync(path, "utf8"));
  const check = core.body.data.repository.pullRequest.commits.nodes[0].commit.statusCheckRollup.contexts.nodes[0];
  Object.assign(check, { name: failedCheck, conclusion: "FAILURE" });
  writeFileSync(path, JSON.stringify(core));
  return `The check "${failedCheck}" failed on pull request ${pullRequest.repo}#${pullRequest.number}. ` +
    `The log is at ${check.detailsUrl}. Find the cause and fix it.`;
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
    const op = method === "hello" ? undefined : { client: "p5-pr-open", key: randomUUID() };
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

/** The remote ends of the app's TCP connections. */
function remoteAddresses(pid: number) {
  const result = Bun.spawnSync(["/usr/sbin/lsof", "-a", "-p", String(pid), "-i", "TCP", "-n", "-P", "-F", "n"]);
  return result.stdout.toString().split("\n").filter(line => line.startsWith("n") && line.includes("->"))
    .map(line => line.slice(1).split("->")[1]);
}

async function launch(home: string, probePath: string, github: string,
  inspect: (call: Call, probe: Probe, pid: number) => Promise<void>) {
  const env: Record<string, string | undefined> = {
    ...toolEnv,
    RESONANT_HOME: home,
    RESONANT_HARNESS_TOKEN: token,
    RESONANT_GITHUB_API: github,
    // `gh auth token` prints this stub and never reads the user's login.
    GH_TOKEN: "p5-fixture-token",
    GITHUB_TOKEN: undefined,
    GH_CONFIG_DIR: join(home, "gh"),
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
    await control(join(home, "state/control.sock"), call => inspect(call, probe, child.pid));
  } finally {
    child.kill("SIGKILL");
    await child.exited;
  }
}

/** Polls `read` until `accept` holds; the socket, the fixture server and SwiftUI each land a beat after the cause. */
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

function prLink(env: Map<string, string>, url: string) {
  const run = Bun.spawnSync([cli, "pr", "link", url], {
    env: { PATH: "/usr/bin:/bin", RESONANT_SOCKET: env.get("RESONANT_SOCKET"), RESONANT_TAB_TOKEN: env.get("RESONANT_TAB_TOKEN") },
    timeout: 15_000,
  });
  assert.ok(run.success, `resonant pr link: ${run.stdout} ${run.stderr}`);
}

async function scenario(scratch: string) {
  assert.ok(existsSync(cli), `Build the app first. Missing ${cli}`);
  const probePath = join(scratch, "probe");
  await Bun.write(join(scratch, "probe.swift"), probeSource);
  const build = Bun.spawnSync(["/usr/bin/xcrun", "swiftc", "-O", join(scratch, "probe.swift"), "-o", probePath], { env: toolEnv });
  assert.ok(build.success, `Probe build failed\n${build.stderr}`);
  mkdirSync(shots, { recursive: true });

  const home = join(scratch, "home");
  const { reports, claudeArgs } = writeFixture(home);
  const fixPrompt = writeFailedCheckFixtures(join(scratch, "github"));
  const github = await startFixtureServer({ root: join(scratch, "github") });
  assert.match(github.url, /^http:\/\/127\.0\.0\.1:/, "the fixture server listens locally");
  try {
    await launch(home, probePath, github.url, async (call, probe, pid) => {
      const entry = async () => ((await call("debug.snapshot")) as Snapshot).projects.find(item => item.id === project)!;
      const count = (query: string) => () => probe<{ count: number }>("count", query).count;
      const select = (tab: string) => call("debug.perform", { action: "show", target: tab });

      const a = randomUUID().toUpperCase();
      const b = randomUUID().toUpperCase();
      for (const tab of [a, b]) await call("debug.perform", { action: "create-terminal", target: tab });
      await select(a);
      const envA = await eventually("tab A's shell reported its token", () => tabEnv(reports, a), found => found !== undefined);
      await select(b);
      await eventually("tab B's shell reported its token", () => tabEnv(reports, b), found => found !== undefined);
      await select(a);
      probe("press", "Toggle panel");
      await eventually("the panel opens", entry, next => next.panel.open);

      prLink(envA!, pullRequest.url);
      const linked = await eventually("the link lands on A", entry,
        next => next.tabs.find(tab => tab.id === a)?.pullRequests?.some(ref => ref.number === pullRequest.number) === true);
      assert.deepEqual(linked.tabs.find(tab => tab.id === b)?.pullRequests, [], "B has no link");
      await eventually("A shows the PRs segment", count("PRs, 1"), seen => seen > 0);
      pass("link", `\`resonant pr link\` with A's token linked ${pullRequest.repo}#${pullRequest.number} to A only, and A shows "PRs, 1"`);

      await select(b);
      await eventually("B hides the PRs segment", count("~PRs"), seen => seen === 0);
      pass("segment", "with B selected the PRs segment is gone");

      const chip = `Pull request #${pullRequest.number}, open, checks failing`;
      await eventually("the sidebar shows the PR chip", count(chip), seen => seen === 1);
      pass("chip", `the sidebar row shows "${chip}"`);

      await select(a);
      const changes = await eventually("A shows the Changes segment", () => probe<string[]>("labels")
        .flatMap(text => text.split(" | ")).find(label => /^Changes(, \d+)?$/.test(label)), label => label !== undefined);
      probe("press", changes!);
      await eventually("the panel shows Changes", entry, next => next.panel.upper === "changes");
      // The row's label formats the number for the locale ("15,360"), so match it by title.
      const changesRow = `~${title}`;
      await eventually("Changes heads with the PR row", count(changesRow), seen => seen === 1);
      await eventually("the PR block links to GitHub", count("~on GitHub"), seen => seen === 1);
      probe("capture", join(shots, "changes-pr.png"));
      probe("press", changesRow);
      await eventually("the Changes row opens the viewer", entry,
        next => next.panel.upper === "pullRequests" && next.panel.selectedPullRequest?.number === pullRequest.number);
      await eventually("the viewer shows the title", count(title), seen => seen > 0);
      pass("changes", `Changes heads with the row for "${title}" and it opened the viewer; ${join(shots, "changes-pr.png")}`);
      probe("press", "All pull requests");
      await eventually("the viewer goes back to the list", entry, next => next.panel.selectedPullRequest === null);

      await eventually("A shows the PRs segment again", count("PRs, 1"), seen => seen > 0);
      probe("press", "PRs, 1");
      await eventually("the panel shows PRs", entry, next => next.panel.upper === "pullRequests");
      await eventually("the row shows the fixture's title", count(`~${title}`), seen => seen > 0);
      probe("press", `~${title}`);
      const viewing = await eventually("selecting the row sets the panel's pull request", entry,
        next => next.panel.selectedPullRequest?.number === pullRequest.number);
      assert.equal(viewing.panel.selectedPullRequest?.repo, pullRequest.repo);
      await eventually("the viewer shows the title", count(title), seen => seen > 0);
      await eventually("the viewer offers pop out", count("Pop out to a tab"), seen => seen > 0);
      await eventually("the viewer lists the conversation", count("~Conversation"), seen => seen > 0);
      probe("capture", join(shots, "panel-viewer.png"));
      pass("viewer", `the PR row opened the viewer in the panel with "${title}"; ${join(shots, "panel-viewer.png")}`);

      await eventually("the failed check offers Fix", count(`Fix ${failedCheck}`), seen => seen === 1);
      const before = (await entry()).tabs.length;
      probe("press", `Fix ${failedCheck}`);
      const fixing = await eventually("Fix selects a new Claude tab", entry, next => {
        const tab = next.tabs.find(item => item.id === next.selectedTab);
        return next.tabs.length === before + 1 && tab?.kind === "terminal" && tab.launcher === "claude";
      });
      const args = await eventually("the fake Claude recorded its arguments", () => readFileSync(claudeArgs, "utf8"), () => true);
      const argv = args.split("\0").slice(0, -1);
      assert.ok(argv.includes("--settings"), `the launcher expanded {claude.flags}: ${JSON.stringify(argv)}`);
      assert.equal(argv.at(-1), fixPrompt, "the agent's last argument is the fix prompt");
      probe("capture", join(shots, "fix-tab.png"));
      pass("fix", `Fix opened Claude tab ${fixing.selectedTab!.slice(0, 8)} in ${project}; its agent got ${JSON.stringify(argv.at(-1))}; ` +
        join(shots, "fix-tab.png"));

      await select(a);
      await eventually("A shows the viewer again", count("Pop out to a tab"), seen => seen > 0);
      probe("press", "Pop out to a tab");
      const popped = await eventually("pop out selects a pull request tab", entry, next => {
        const tab = next.tabs.find(item => item.id === next.selectedTab);
        return tab?.kind === "pullRequest" && tab.pullRequest?.number === pullRequest.number;
      });
      const prTab = popped.tabs.find(tab => tab.id === popped.selectedTab)!;
      assert.equal(prTab.origin, a, "the pull request tab's origin is A");
      assert.equal(prTab.titleOverride, title, "the strip reads #N · title");
      assert.equal(popped.panel.selectedPullRequest, null, "the viewer left the panel");
      await eventually("the strip names the pull request", count(`Close #${pullRequest.number} · ${title}`), seen => seen === 1);
      await eventually("the tab has no pop out of its own", count("Pop out to a tab"), seen => seen === 0);
      await eventually("the panel keeps A's PRs segment", count("PRs, 1"), seen => seen > 0);
      await eventually("the tab lists the changed files", count("~viewed"), seen => seen > 0);
      await eventually("the tab heads with the first file", count("~1 of 10 files"), seen => seen > 0);
      await eventually("the tab shows the first file's diff", count("~@@ +"), seen => seen > 0);
      probe("capture", join(shots, "pr-tab.png"));
      pass("pop-out", `pop out opened tab ${prTab.id.slice(0, 8)}, origin A, titled "${title}"; ${join(shots, "pr-tab.png")}`);

      const selectedRows = () => probe<{ count: number }>("selected", "~Linked by agent").count;
      await eventually("the PRs list marks the tab's row selected", selectedRows, seen => seen > 0);
      await select(a);
      await eventually("with A active the row is not selected", selectedRows, seen => seen === 0);
      pass("selected-row", `the PRs list row is selected while the pull request tab is active, and not while A is; ${join(shots, "pr-tab.png")}`);

      probe("press", chip);
      const chipped = await eventually("the chip opens the viewer", entry, next => next.selectedTab === a && next.panel.open &&
        next.panel.upper === "pullRequests" && next.panel.selectedPullRequest?.number === pullRequest.number);
      assert.equal(chipped.selectedTab, a, "the chip keeps A, which links the pull request");
      await eventually("the chip's viewer shows the title", count("Pop out to a tab"), seen => seen > 0);
      probe("capture", join(shots, "chip-viewer.png"));
      pass("chip-open", `the sidebar chip opened the viewer on A; ${join(shots, "chip-viewer.png")}`);

      const remotes = remoteAddresses(pid);
      const foreign = remotes.filter(address => !address.startsWith("127.0.0.1:") && !address.startsWith("[::1]:"));
      assert.deepEqual(foreign, [], "the app holds connections only to the fixture server");
      pass("network", `open TCP connections: ${remotes.length === 0 ? "none" : remotes.join(", ")}`);
    });
  } finally {
    github.stop();
  }
  process.stdout.write(`fixture misses: ${JSON.stringify(github.misses)}\n`);
  assert.deepEqual(github.mutations, [], "the scenario sent no mutation");
  pass("fixture", "the fixture server saw no mutation; the titles above came from its recorded pull request");
}

await holdUiLock();

const scratch = mkdtempSync(join(tmpdir(), "resonant-prs-"));
const returnTo = frontmostPid();
try {
  await scenario(scratch);
  process.stdout.write("p5-pr-open passed\n");
} catch (error) {
  process.stderr.write(`${error instanceof Error ? error.message : error}\n`);
  process.exitCode = 1;
} finally {
  const probePath = join(scratch, "probe");
  if (returnTo && existsSync(probePath)) Bun.spawnSync([probePath, "focus", returnTo]);
  rmSync(scratch, { recursive: true, force: true });
}
