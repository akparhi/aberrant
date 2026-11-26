import { randomBytes, randomUUID } from "node:crypto";
import { mkdir } from "node:fs/promises";
import { createConnection, createServer, type Socket } from "node:net";
import { join } from "node:path";
import { createInterface } from "node:readline";
import { repoRoot, toolEnv } from "./env";
import { builtApp, launchDebugApp, type BuildConfiguration } from "./launch";

const protocol = 1;
const maximumRequestBytes = 1_048_576;
const requestTimeoutMs = 10_000;
const client = "resonant-harness";

type OperationKey = { client: string; key: string; retry?: true };
type Hello = { protocol: number; instance: string; capabilities: string[] };
type Control = {
  hello: Hello;
  call(method: string, params?: unknown, op?: OperationKey): Promise<unknown>;
};

export class ControlError extends Error {
  constructor(readonly code: number) {
    super(`Control request failed (${code})`);
  }
}

async function withControl(
  path: string, token: string, signal: AbortSignal, inspect: (control: Control) => Promise<void>,
) {
  signal.throwIfAborted();
  const socket = createConnection(path);
  const lines = createInterface({ input: socket, crlfDelay: Infinity });
  const frames = lines[Symbol.asyncIterator]();
  const close = () => socket.destroy();
  signal.addEventListener("abort", close, { once: true });
  let id = 0;
  let pending = false;
  socket.on("error", () => lines.close());
  socket.on("close", () => lines.close());

  async function call(method: string, params?: unknown, op?: OperationKey): Promise<unknown> {
    if (pending) throw new Error("Await the previous control request before sending another");
    if (socket.destroyed) throw new Error("Control socket disconnected");
    const requestId = ++id;
    const frame = JSON.stringify({ jsonrpc: "2.0", id: requestId, method, params, op }) + "\n";
    if (Buffer.byteLength(frame) - 1 > maximumRequestBytes) throw new Error("Control request exceeds 1 MiB");
    pending = true;
    let timedOut = false;
    const timer = setTimeout(() => { timedOut = true; close(); }, requestTimeoutMs);
    try {
      socket.write(frame);
      let reply: unknown;
      try {
        const next = await frames.next();
        if (next.done) throw new Error();
        reply = JSON.parse(next.value);
      } catch {
        signal.throwIfAborted();
        throw new Error(timedOut ? "Control request timed out" : "Invalid or missing control response");
      }
      if (!reply || typeof reply !== "object" || !("jsonrpc" in reply) || reply.jsonrpc !== "2.0" ||
          !("id" in reply) || reply.id !== requestId || ("error" in reply) === ("result" in reply)) {
        throw new Error("Invalid control response envelope");
      }
      if ("error" in reply) {
        const error = reply.error;
        if (error && typeof error === "object" && "code" in error && typeof error.code === "number") {
          throw new ControlError(error.code);
        }
        throw new Error("Invalid control error");
      }
      if ("result" in reply) return reply.result;
    } finally {
      clearTimeout(timer);
      pending = false;
    }
  }

  try {
    const hello = await call("hello", { protocol, client, token });
    if (!hello || typeof hello !== "object" || !("protocol" in hello) || hello.protocol !== protocol ||
        !("instance" in hello) || typeof hello.instance !== "string" || !hello.instance ||
        !("capabilities" in hello) || !Array.isArray(hello.capabilities) ||
        !hello.capabilities.every(capability => typeof capability === "string") ||
        !hello.capabilities.includes("harness")) {
      throw new Error("Control hello did not grant the harness capability");
    }
    await inspect({ hello: { protocol, instance: hello.instance, capabilities: hello.capabilities }, call });
  } finally {
    signal.removeEventListener("abort", close);
    lines.close();
    close();
  }
}

const windowProbe = String.raw`
import AppKit
import CoreGraphics

let pid = Int32(CommandLine.arguments[1])!
let previousPid = Int32(CommandLine.arguments[2])
let waiting = CommandLine.arguments[3] == "wait"
let workspace = NSWorkspace.shared
for _ in 0..<(waiting ? 100 : 1) {
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
    guard let windows = windows as? [[String: Any]] else { exit(1) }
    let owned = windows.filter { $0[kCGWindowOwnerPID as String] as? Int32 == pid }
    let count = owned.filter { window in
        guard let bounds = window[kCGWindowBounds as String] as? [String: Double] else { return false }
        return window[kCGWindowLayer as String] as? Int == 0 &&
            (bounds["Width"] ?? 0) > 100 && (bounds["Height"] ?? 0) > 100
    }.count
    if waiting && count == 0 {
        Thread.sleep(forTimeInterval: 0.025)
        continue
    }
    if let previousPid, workspace.frontmostApplication?.processIdentifier == pid {
        guard let previous = NSRunningApplication(processIdentifier: previousPid) else { exit(2) }
        _ = previous.activate(options: [])
        let deadline = ProcessInfo.processInfo.systemUptime + 1
        while workspace.frontmostApplication?.processIdentifier == pid {
            guard ProcessInfo.processInfo.systemUptime < deadline else { exit(2) }
            RunLoop.current.run(until: Date().addingTimeInterval(0.025))
        }
    }
    guard !owned.contains(where: { $0[kCGWindowName as String] as? String == "Configuration Errors" }) else { exit(3) }
    print(count)
    exit(0)
}
exit(1)
`;

async function countWindows(pid: number, signal: AbortSignal, startup?: { previousPid: string }) {
  const probe = Bun.spawn(["/usr/bin/swift", "-e", windowProbe, String(pid), startup?.previousPid ?? "",
    startup ? "wait" : "count"], { env: toolEnv, signal, killSignal: "SIGKILL", timeout: 20_000 });
  const [output, code] = await Promise.all([new Response(probe.stdout).text(), probe.exited]);
  signal.throwIfAborted();
  if (code === 2) throw new Error(`Could not restore focus after launching PID ${pid}`);
  if (code === 3) throw new Error(`Configuration Errors window for PID ${pid}`);
  if (code !== 0 || !/^\d+\n$/.test(output)) throw new Error(`Could not count windows for PID ${pid}`);
  return Number(output);
}

export type HarnessInstance = {
  pid: number;
  home: string;
  socketPath: string;
  signal: AbortSignal;
  windowCount(): Promise<number>;
  withControl(inspect: (control: Control) => Promise<void>): Promise<void>;
};

/** Hold the per-user UI lock for the whole callback. The app and its isolated home are cleaned up when it returns. */
export async function withInstance({ configuration = "Debug", token = randomBytes(32).toString("hex") }: {
  configuration?: BuildConfiguration;
  token?: string;
}, inspect: (instance: HarnessInstance) => Promise<void>) {
  await launchDebugApp({
    root: repoRoot,
    app: builtApp(repoRoot, configuration),
    homePrefix: "/tmp/rsn-",
    harnessToken: token,
    async inspect(pid, previousPid, signal, home) {
      await countWindows(pid, signal, { previousPid: previousPid ?? "" });
      const socketPath = join(home, "state/control.sock");
      await inspect({ pid, home, socketPath, signal, windowCount: () => countWindows(pid, signal),
        withControl: callback => withControl(socketPath, token, signal, callback) });
    },
  });
}

async function checkHello(instance: HarnessInstance, token: string) {
  const serverId = randomUUID();
  const sockets = new Set<Socket>();
  const server = createServer(socket => {
    sockets.add(socket);
    socket.on("close", () => sockets.delete(socket));
    socket.on("error", () => socket.destroy());
    const lines = createInterface({ input: socket, crlfDelay: Infinity });
    lines.once("line", line => {
      let request: unknown;
      try { request = JSON.parse(line); } catch { socket.destroy(); return; }
      if (!request || typeof request !== "object" || !("jsonrpc" in request) || request.jsonrpc !== "2.0" ||
          !("method" in request) || request.method !== "hello" || !("id" in request) || typeof request.id !== "number" ||
          !("params" in request) || !request.params || typeof request.params !== "object" ||
          !("protocol" in request.params) || request.params.protocol !== 1 ||
          !("client" in request.params) || request.params.client !== "resonant-harness" ||
          !("token" in request.params) || request.params.token !== token) {
        socket.destroy();
        return;
      }
      socket.write(JSON.stringify({ jsonrpc: "2.0", id: request.id,
        result: { protocol: 1, instance: serverId, capabilities: ["harness"] } }));
      socket.write("\n");
    });
  });
  await mkdir(join(instance.home, "state"), { recursive: true, mode: 0o700 });
  await new Promise<void>((resolve, reject) => {
    server.once("error", reject);
    server.listen(instance.socketPath, resolve);
  });
  try {
    await instance.withControl(async ({ hello }) => {
      if (hello.instance !== serverId) throw new Error("Wrong server instance in hello");
    });
  } finally {
    for (const socket of sockets) socket.destroy();
    await new Promise<void>(resolve => server.close(() => resolve()));
  }
}

async function selfTest(configuration: BuildConfiguration) {
  const pids: number[] = [];
  const firstToken = randomBytes(32).toString("hex");
  const secondToken = randomBytes(32).toString("hex");
  await withInstance({ configuration, token: firstToken }, async first => {
    await withInstance({ configuration, token: secondToken }, async second => {
      if (first.pid === second.pid || first.home === second.home) throw new Error("App instances are not isolated");
      for (const { instance, token } of [{ instance: first, token: firstToken }, { instance: second, token: secondToken }]) {
        pids.push(instance.pid);
        const count = await instance.windowCount();
        if (count !== 1) throw new Error(`PID ${instance.pid}: expected one window, found ${count}`);
        const psArgs = ["-ww", "-p", String(instance.pid), "-o", "command="];
        const argv = Bun.spawnSync(["/bin/ps", ...psArgs]);
        const environment = Bun.spawnSync(["/bin/ps", "-E", ...psArgs]);
        if (!argv.success || !environment.success || argv.stdout.toString().includes(token) ||
            !environment.stdout.toString().includes(`RESONANT_HARNESS_TOKEN=${token}`)) {
          throw new Error(`PID ${instance.pid}: harness token was not passed exclusively through the environment`);
        }
        await checkHello(instance, token);
        process.stdout.write(`PID ${instance.pid}: 1 window, hello granted harness, token absent from argv\n`);
      }
    });
  });
  if (pids.length !== 2 || pids.some(pid => Bun.spawnSync(["/bin/ps", "-p", String(pid), "-o", "pid="]).success)) {
    throw new Error("Expected both launched instances to have stopped");
  }
  process.stdout.write("Both app instances stopped\n");
}

if (import.meta.main) {
  try {
    const [flag, configuration = "Debug", ...rest] = Bun.argv.slice(2);
    if (flag !== "--self-test" || (configuration !== "Debug" && configuration !== "Release") || rest.length) {
      throw new Error("Usage (under the UI lock): bun resonant/scripts/harness.ts --self-test [Debug|Release]");
    }
    await selfTest(configuration);
  } catch (error) {
    console.error(error instanceof Error ? error.message : "Scenario harness failed");
    process.exitCode = 1;
  }
}
