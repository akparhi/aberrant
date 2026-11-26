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
 * A stand-in for the signed helper bundle. `serve` listens on its socket like cua-driver and logs its pid; `mcp`
 * idles like an attached proxy. The theme tool only logs. No stub touches the screen, input or accessibility.
 */
function installStubHelper(userHome: string, log: string) {
  const contents = join(userHome, "Library/Application Support/resonant/cua/Resonant Computer Use.app/Contents");
  mkdirSync(join(contents, "MacOS"), { recursive: true });
  mkdirSync(join(contents, "Resources"), { recursive: true });
  writeFileSync(join(contents, "Resources/resonant.cua-theme"), "stub theme\n");
  const driver = join(contents, "MacOS/cua-driver");
  writeFileSync(driver, `#!${process.execPath}
import { appendFileSync, mkdirSync, rmSync } from "node:fs";
import { createServer } from "node:net";
import { dirname } from "node:path";
const [mode, , socket] = process.argv.slice(2);
if (mode === "mcp") setInterval(() => {}, 60_000);
if (mode === "serve") {
  mkdirSync(dirname(socket), { recursive: true, mode: 0o700 });
  rmSync(socket, { force: true });
  const server = createServer(connection => connection.end()).listen(socket);
  appendFileSync(${JSON.stringify(log)}, \`serve \${process.pid} \${process.argv.slice(2).join(" ")}\\n\`);
  process.on("SIGTERM", () => { server.close(); rmSync(socket, { force: true }); process.exit(0); });
}
`);
  const theme = join(contents, "MacOS/cua-cursor-theme");
  writeFileSync(theme, `#!/bin/sh\necho "theme $*" >> ${JSON.stringify(log)}\n`);
  for (const file of [driver, theme]) chmodSync(file, 0o755);
  return driver;
}

const daemons = (log: string) => (existsSync(log) ? readFileSync(log, "utf8") : "").split("\n")
  .filter(line => line.startsWith("serve ")).map(line => Number(line.split(" ")[1]));

/** The pids the tab shells recorded for their `resonant cua mcp` runs, which exec into the helper's proxy. */
const proxies = (file: string) => (existsSync(file) ? readFileSync(file, "utf8") : "").split("\n").filter(Boolean).map(Number);
const argv = (pid: number) => Bun.spawnSync(["/bin/ps", "-ww", "-o", "command=", "-p", String(pid)]).stdout.toString().trim();

async function until(done: () => boolean, what: string, timeoutMs = 20_000) {
  const deadline = Date.now() + timeoutMs;
  while (!done()) {
    assert.ok(Date.now() < deadline, `timed out waiting for ${what}`);
    await Bun.sleep(100);
  }
}

// The app keeps the daemon socket in the per-user temp dir, outside the instance home; never take over a live one.
const sharedSocket = join(tmpdir(), `resonant-cua-${process.getuid!()}/cua.sock`);
assert.equal(await listening(sharedSocket), false, `another daemon serves ${sharedSocket}; stop it first`);

await withInstance({}, async instance => {
  const log = join(instance.home, "cua.log");
  const proxyPids = join(instance.home, "proxies");
  const driver = installStubHelper(join(instance.home, "user"), log);
  const cli = join(builtApp(repoRoot, "Debug"), "Contents/MacOS/resonant");

  // Every new terminal types this: two concurrent `resonant cua mcp` runs on the tab's own token, as two agents would.
  const run = `"${cli}" cua mcp </dev/null >>"${instance.home}/cli.out" 2>&1 & echo $! >> "${proxyPids}"`;
  const input = join(instance.home, "surface-input");
  await writeFile(input, ` unset HISTFILE; ${run}; ${run}\n`);
  await appendFile(join(instance.home, "config/ghostty/config.ghostty"), `input = path:${input}\n`);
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
      /^theme install .*resonant\.cua-theme\nserve \d+ serve --socket .* --cursor-theme dev\.resonant\.cursor\.resonant\n$/);
    for (const pid of proxies(proxyPids)) {
      assert.ok(argv(pid).endsWith(`${driver} mcp --socket ${socket}`), `proxy ${pid} runs the isolated stub: ${argv(pid)}`);
    }
    assert.equal(await listening(socket), true, "the daemon accepts connections");
    pass("1 one daemon", `two concurrent cua mcp calls from one tab started pid ${daemon} once, after the theme install`);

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
    await until(() => daemons(log).length === 2 && proxies(proxyPids).length === 4, "a fresh daemon for the second tab");
    assert.ok(alive(daemons(log)[1]!));
    pass("4 restart", `a new tab's cua mcp after the idle stop started pid ${daemons(log)[1]}`);
  } finally {
    const errors = existsSync(join(instance.home, "cli.out")) ? readFileSync(join(instance.home, "cli.out"), "utf8") : "";
    if (errors.trim()) process.stdout.write(`cua mcp output: ${errors}\n`);
    for (const pid of [...proxies(proxyPids), ...daemons(log)]) if (alive(pid)) process.kill(pid, "SIGKILL");
  }
});
