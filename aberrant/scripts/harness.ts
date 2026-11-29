import { randomBytes, randomUUID } from "node:crypto";
import { createConnection } from "node:net";
import { join } from "node:path";
import { createInterface } from "node:readline";
import { repoRoot, toolEnv } from "./env";
import { builtApp, launchDebugApp, type BuildConfiguration } from "./launch";
import { holdUiLock } from "./ui-lock";

const protocol = 1;
const maximumRequestBytes = 1_048_576;
const requestTimeoutMs = 10_000;
const client = "aberrant-harness";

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
  /** Quits through NSApp.terminate, as the user would, and resolves with the exit code. */
  quit(): Promise<number>;
};

/** Takes the UI lock until the process exits (see ui-lock.ts). The app and its isolated home are cleaned up when the callback returns. */
export async function withInstance({ configuration = "Debug", token = randomBytes(32).toString("hex"), prepare }: {
  configuration?: BuildConfiguration;
  token?: string;
  prepare?: (home: string) => Promise<void>;
}, inspect: (instance: HarnessInstance) => Promise<void>) {
  await holdUiLock();
  await launchDebugApp({
    root: repoRoot,
    app: builtApp(repoRoot, configuration),
    homePrefix: "/tmp/rsn-",
    harnessToken: token,
    prepare,
    async inspect(pid, previousPid, signal, home, expectExit) {
      await countWindows(pid, signal, { previousPid: previousPid ?? "" });
      const socketPath = join(home, "state/control.sock");
      const control = (callback: (control: Control) => Promise<void>) => withControl(socketPath, token, signal, callback);
      const quit = async () => {
        const exited = expectExit();
        // The app can exit before its reply arrives, which aborts the call.
        await control(({ call }) => call("debug.perform", { action: "quit", target: "" }, { client, key: randomUUID() }).then(() => {}))
          .catch(error => { if (!signal.aborted) throw error; });
        return exited;
      };
      await inspect({ pid, home, socketPath, signal, windowCount: () => countWindows(pid, signal), withControl: control, quit });
    },
  });
}

async function selfTest(configuration: BuildConfiguration) {
  const pids: number[] = [];
  const firstToken = randomBytes(32).toString("hex");
  const secondToken = randomBytes(32).toString("hex");
  await withInstance({ configuration, token: firstToken }, async first => {
    await withInstance({ configuration, token: secondToken }, async second => {
      if (first.pid === second.pid || first.home === second.home) throw new Error("App instances are not isolated");
      const instances = [
        { instance: first, token: firstToken, other: secondToken },
        { instance: second, token: secondToken, other: firstToken },
      ];
      const servers = new Set<string>();
      for (const { instance, token, other } of instances) {
        pids.push(instance.pid);
        const count = await instance.windowCount();
        if (count !== 1) throw new Error(`PID ${instance.pid}: expected one window, found ${count}`);
        const argv = Bun.spawnSync(["/bin/ps", "-ww", "-p", String(instance.pid), "-o", "command="]);
        if (!argv.success || argv.stdout.toString().includes(token)) {
          throw new Error(`PID ${instance.pid}: harness token is in argv`);
        }
        // macOS 27 hides another process's environment, even from `ps -E`. The app granting the token while argv
        // lacks it shows the token arrived through the environment.
        await instance.withControl(async ({ hello }) => { servers.add(hello.instance); });
        const refused = await withControl(instance.socketPath, other, instance.signal, async () => {}).then(() => false, () => true);
        if (!refused) throw new Error(`PID ${instance.pid}: the other instance's token was granted harness`);
        process.stdout.write(`PID ${instance.pid}: 1 window, hello granted harness to its own token only, token absent from argv\n`);
      }
      if (servers.size !== 2) throw new Error("Both instances answered hello as the same server");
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
      throw new Error("Usage (under the UI lock): bun aberrant/scripts/harness.ts --self-test [Debug|Release]");
    }
    await selfTest(configuration);
  } catch (error) {
    console.error(error instanceof Error ? error.message : "Scenario harness failed");
    process.exitCode = 1;
  }
}
