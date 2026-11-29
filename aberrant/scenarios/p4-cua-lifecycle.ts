// ui: focus
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { chmodSync, existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { appendFile, writeFile } from "node:fs/promises";
import { connect } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { repoRoot } from "../scripts/env";
import { withInstance } from "../scripts/harness";
import { builtApp } from "../scripts/launch";

const pass = (check: string, detail: string) => process.stdout.write(`PASS ${check}: ${detail}\n`);
const seconds = (since: number) => ((Date.now() - since) / 1000).toFixed(1);
const alive = (pid: number) => { try { process.kill(pid, 0); return true; } catch { return false; } };

/** True when something accepts connections on `path`. */
const listening = (path: string) => new Promise<boolean>(resolve => {
  const socket = connect(path);
  socket.once("connect", () => { socket.destroy(); resolve(true); });
  socket.once("error", () => resolve(false));
});

/**
 * A stand-in for the signed helper bundle, which the app opens through LaunchServices. `serve` listens on its socket
 * like cua-driver and logs its pid and its SIGTERM; `mcp` idles like an attached proxy. The theme tool only logs. No
 * stub touches the screen, input or accessibility. The driver is compiled, not a script, because the app matches
 * helper processes by their executable's path.
 */
function installStubHelper(applications: string, log: string, scratch: string) {
  const contents = join(applications, "Aberrant Computer Use.app/Contents");
  mkdirSync(join(contents, "MacOS"), { recursive: true });
  mkdirSync(join(contents, "Resources"), { recursive: true });
  writeFileSync(join(contents, "Resources/aberrant.cua-theme"), "stub theme\n");
  writeFileSync(join(contents, "Info.plist"), `<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>cua-driver</string>
<key>CFBundleIdentifier</key><string>dev.aberrant.test.cua-stub</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
</dict></plist>
`);
  const driver = join(contents, "MacOS/cua-driver");
  const source = join(scratch, "cua-driver.ts");
  writeFileSync(source, `import { appendFileSync, mkdirSync, rmSync } from "node:fs";
import { createServer } from "node:net";
import { dirname } from "node:path";
const [mode, , socket] = process.argv.slice(2);
if (mode === "mcp") setInterval(() => {}, 60_000);
if (mode === "serve") {
  mkdirSync(dirname(socket), { recursive: true, mode: 0o700 });
  rmSync(socket, { force: true });
  const server = createServer(connection => connection.end()).listen(socket);
  appendFileSync(${JSON.stringify(log)}, \`serve \${process.pid} \${process.argv.slice(2).join(" ")}\\n\`);
  process.on("SIGTERM", () => {
    appendFileSync(${JSON.stringify(log)}, \`term \${process.pid}\\n\`);
    server.close();
    rmSync(socket, { force: true });
    process.exit(0);
  });
}
`);
  const build = Bun.spawnSync([process.execPath, "build", "--compile", source, "--outfile", driver], { stderr: "pipe" });
  assert.ok(build.success, `compile the stub driver: ${build.stderr}`);
  const theme = join(contents, "MacOS/cua-cursor-theme");
  writeFileSync(theme, `#!/bin/sh\necho "theme $*" >> ${JSON.stringify(log)}\n`);
  chmodSync(theme, 0o755);
  return driver;
}

const daemons = (log: string) => (existsSync(log) ? readFileSync(log, "utf8") : "").split("\n")
  .filter(line => line.startsWith("serve ")).map(line => Number(line.split(" ")[1]));

/** The pids the tab shells recorded for their `aberrant cua mcp` runs, which exec into the helper's proxy. */
const proxies = (file: string) => (existsSync(file) ? readFileSync(file, "utf8") : "").split("\n").filter(Boolean).map(Number);
const ps = (field: string, pid: number) =>
  Bun.spawnSync(["/bin/ps", "-ww", "-o", `${field}=`, "-p", String(pid)]).stdout.toString().trim();
const argv = (pid: number) => ps("command", pid);

/** The LaunchServices job that owns `pid`, which proves the app opened the helper as its own app. */
const launchServicesJob = (pid: number) => Bun.spawnSync(["/bin/launchctl", "list"]).stdout.toString().split("\n")
  .map(line => line.split("\t")).find(([job]) => job === String(pid))?.[2];
const stubJob = /^application\.dev\.aberrant\.test\.cua-stub\.\d+/;

async function until(done: () => boolean, what: string, timeoutMs = 20_000) {
  const deadline = Date.now() + timeoutMs;
  while (!done()) {
    assert.ok(Date.now() < deadline, `timed out waiting for ${what}`);
    await Bun.sleep(100);
  }
}

// The installed app's socket. A helper outside /Applications gets its own, so the scenario never meets a live daemon.
const sharedSocket = join(tmpdir(), `aberrant-cua-${process.getuid!()}/cua.sock`);

await withInstance({}, async instance => {
  const log = join(instance.home, "cua.log");
  const proxyPids = join(instance.home, "proxies");
  const driver = installStubHelper(join(instance.home, "Applications"), log, instance.home);
  const cli = join(builtApp(repoRoot, "Debug"), "Contents/MacOS/aberrant");

  // Every new terminal types this: two concurrent `aberrant cua mcp` runs on the tab's own token, as two agents would.
  const run = `"${cli}" cua mcp </dev/null >>"${instance.home}/cli.out" 2>&1 & echo $! >> "${proxyPids}"`;
  const input = join(instance.home, "surface-input");
  await writeFile(input, ` unset HISTFILE; ${run}; ${run}\n`);
  // No close prompt, so the quit at the end runs the app's normal termination.
  await appendFile(join(instance.home, "config/config"), `input = path:${input}\nconfirm-close-surface = false\n`);
  process.kill(instance.pid, "SIGUSR2");
  await Bun.sleep(1_000);

  try {
    assert.equal(daemons(log).length, 0, "no daemon before any agent asks");
    await instance.withControl(async ({ call }) => {
      await call("debug.perform", { action: "create-terminal", target: randomUUID().toUpperCase() },
        { client: "p4-cua-lifecycle", key: randomUUID() });
    });
    await until(() => proxies(proxyPids).length === 2 && proxies(proxyPids).every(pid => / mcp --socket /.test(argv(pid))),
      "both cua mcp runs to exec into the proxy");
    const started = Date.now();
    const [daemon, ...extra] = daemons(log);
    assert.ok(daemon && extra.length === 0, `one daemon for two calls, started: ${daemons(log)}`);
    const socket = readFileSync(log, "utf8").match(/serve --socket (.*) --cursor-theme/)![1]!;
    assert.match(readFileSync(log, "utf8"),
      /^theme install .*aberrant\.cua-theme\nserve \d+ serve --socket .* --cursor-theme dev\.aberrant\.cursor\.aberrant --no-permissions-gate --grant existing-profile\n$/);
    assert.notEqual(socket, sharedSocket, "the isolated helper has its own socket");
    assert.match(socket, new RegExp(`/aberrant-cua-${process.getuid!()}-[0-9a-f]{8}/cua\\.sock$`));
    const job = launchServicesJob(daemon);
    assert.match(job ?? "", stubJob, `LaunchServices owns the daemon as its own app, found ${job}`);
    for (const pid of proxies(proxyPids)) {
      assert.ok(argv(pid).endsWith(`${driver} mcp --socket ${socket}`), `proxy ${pid} runs the isolated stub: ${argv(pid)}`);
    }
    assert.equal(await listening(socket), true, "the daemon accepts connections");
    pass("1 one daemon", `two concurrent cua mcp calls from one tab opened pid ${daemon} once as ${job}, on ${socket}`);

    await Bun.sleep(30_000);
    for (const pid of proxies(proxyPids)) process.kill(pid, "SIGKILL");
    await until(() => proxies(proxyPids).every(pid => !alive(pid)), "the proxies to exit");
    const released = Date.now();
    await Bun.sleep(45_000);
    assert.ok(alive(daemon), `attached proxies keep the daemon past the bare 70 s idle stop (${seconds(started)} s)`);
    pass("2 proxies hold", `daemon alive ${seconds(started)} s after start, 45 s after its proxies left`);

    while (alive(daemon)) {
      assert.ok(Date.now() - released < 100_000, "daemon exits within 100 s of its last proxy");
      await Bun.sleep(250);
    }
    const idle = (Date.now() - released) / 1000;
    assert.ok(idle >= 55, `daemon waited the idle time, stopped after ${idle} s`);
    assert.equal(await listening(socket), false, "the stopped daemon no longer serves the socket");
    pass("3 idle stop", `daemon exited ${idle.toFixed(1)} s after the last proxy left`);

    await instance.withControl(async ({ call }) => {
      await call("debug.perform", { action: "create-terminal", target: randomUUID().toUpperCase() },
        { client: "p4-cua-lifecycle", key: randomUUID() });
    });
    await until(() => daemons(log).length === 2 && proxies(proxyPids).length === 4 &&
      proxies(proxyPids).slice(2).every(pid => / mcp --socket /.test(argv(pid))), "a fresh daemon for the second tab");
    const restarted = daemons(log)[1]!;
    assert.ok(alive(restarted));
    assert.match(launchServicesJob(restarted) ?? "", stubJob, "the restarted daemon is its own app too");
    for (const pid of proxies(proxyPids).slice(2)) {
      assert.ok(argv(pid).endsWith(`${driver} mcp --socket ${socket}`), `second-tab proxy ${pid} on the same socket: ${argv(pid)}`);
    }
    pass("4 restart", `a new tab's two cua mcp runs after the idle stop started pid ${restarted} and attached to it`);

    const code = await Promise.race([instance.quit(), Bun.sleep(15_000).then(() => "timeout")]);
    assert.equal(code, 0, "the app quits cleanly");
    assert.ok(!alive(restarted), "quitting the app stops the daemon");
    assert.match(readFileSync(log, "utf8"), new RegExp(`^term ${restarted}$`, "m"), "the daemon got SIGTERM, not a kill");
    assert.equal(await listening(socket), false, "nothing serves the socket after quit");
    pass("5 quit", `a normal quit sent pid ${restarted} SIGTERM and it exited before the app did`);
  } finally {
    const errors = existsSync(join(instance.home, "cli.out")) ? readFileSync(join(instance.home, "cli.out"), "utf8") : "";
    if (errors.trim()) process.stdout.write(`cua mcp output: ${errors}\n`);
    for (const pid of [...proxies(proxyPids), ...daemons(log)]) if (alive(pid)) process.kill(pid, "SIGKILL");
  }
});
