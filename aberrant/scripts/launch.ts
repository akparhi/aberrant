import { copyFileSync, existsSync, mkdirSync, mkdtempSync } from "node:fs";
import { rm } from "node:fs/promises";
import { join } from "node:path";
import { appEnv } from "./app-env";
import { guardAgentShims } from "./agent-shims";
import { toolEnv } from "./env";

function frontmostPid() {
  const front = Bun.spawnSync(["/usr/bin/lsappinfo", "front"]);
  if (!front.success) return undefined;
  const info = Bun.spawnSync(["/usr/bin/lsappinfo", "info", "-only", "pid", front.stdout.toString().trim()]);
  return info.success ? info.stdout.toString().match(/\bpid\s*=\s*(\d+)/)?.[1] : undefined;
}


export type BuildConfiguration = "Debug" | "Release";

export function builtApp(root: string, configuration: BuildConfiguration) {
  return join(root, "macos/build", configuration, "Ghostty.app");
}

export async function launchDebugApp({ root, app, homePrefix, harnessToken, prepare, inspect }: {
  root: string;
  app: string;
  homePrefix: string;
  harnessToken?: string;
  /** Seeds the isolated home before the app starts, as a returning user's files would be. */
  prepare?: (home: string) => Promise<void>;
  /** `expectExit` lets the app quit on its own while `inspect` runs and resolves with its exit code. */
  inspect?: (pid: number, previousFrontmostPid: string | undefined, signal: AbortSignal, home: string,
    expectExit: () => Promise<number>) => Promise<void>;
}) {
  const plist = join(app, "Contents/Info.plist");
  if (!existsSync(plist)) throw new Error(`Build the app first. Missing ${plist}`);
  const bundle = Bun.spawnSync(["/usr/bin/plutil", "-extract", "CFBundleExecutable", "raw", plist]);
  const name = bundle.stdout.toString().trim();
  if (!bundle.success || !name) throw new Error(`Cannot read CFBundleExecutable from ${plist}`);
  const executable = join(app, "Contents/MacOS", name);

  guardAgentShims();
  const shutdown = new AbortController();
  const onSignal = () => shutdown.abort();
  process.on("SIGINT", onSignal);
  process.on("SIGTERM", onSignal);
  let home: string | undefined;
  try {
    home = mkdtempSync(homePrefix);
    const configHome = join(home, "config");
    const config = join(configHome, "config");
    mkdirSync(configHome, { recursive: true });
    const fixture = join(root, "aberrant/fixtures/base/ghostty/config.ghostty");
    copyFileSync(fixture, config);
    if (toolEnv.ABERRANT_DISABLE === "1") {
      mkdirSync(join(configHome, "ghostty"));
      copyFileSync(fixture, join(configHome, "ghostty/config.ghostty"));
    }
    await prepare?.(home);
    const env = appEnv(home);
    const configArg = `--config-file=${config}`;
    const validation = Bun.spawn([executable, "+validate-config", configArg], {
      // Piped: given a file as stdout, `+validate-config` truncates it to the bytes it wrote, erasing the caller's log.
      cwd: root, env, signal: shutdown.signal, killSignal: "SIGKILL", stdout: "pipe", stderr: "pipe",
    });
    const [validationCode, validationOut, validationErr] = await Promise.all([
      validation.exited, new Response(validation.stdout).text(), new Response(validation.stderr).text(),
    ]);
    process.stdout.write(validationOut);
    process.stderr.write(validationErr);
    if (shutdown.signal.aborted) return;
    if (validationCode !== 0) throw new Error(`Fixture config is invalid (${validation.signalCode ?? validationCode})`);

    const previousFrontmostPid = inspect ? frontmostPid() : undefined;
    const launchEnv = harnessToken ? appEnv(home, { token: harnessToken }) : env;
    const output = harnessToken ? "ignore" : "inherit";
    // The app finds the fixture as its aberrant config; a --config-file here would load it twice.
    const child = Bun.spawn([executable], {
      cwd: root, env: launchEnv, stdout: output, stderr: output,
    });
    let escalation: ReturnType<typeof setTimeout> | undefined;
    const inspection = new AbortController();
    const stop = () => {
      if (!escalation && child.exitCode === null && child.signalCode === null) {
        escalation = setTimeout(() => child.kill("SIGKILL"), 3000);
        child.kill("SIGTERM");
      }
      inspection.abort();
    };
    shutdown.signal.addEventListener("abort", stop, { once: true });
    let checking: Promise<void> | undefined;
    let exitExpected = false;
    try {
      process.stdout.write(`pid=${child.pid} home=${home}\n`);
      const exited = child.exited.then(code => {
        inspection.abort();
        if (!escalation && !exitExpected) throw new Error(`Ghostty exited unexpectedly (${child.signalCode ?? code})`);
      });
      const expectExit = () => {
        exitExpected = true;
        return child.exited;
      };
      if (inspect) {
        checking = inspect(child.pid, previousFrontmostPid, inspection.signal, home, expectExit);
        await Promise.race([checking, exited]);
        // An expected exit can win the race while inspect still has checks to run.
        if (exitExpected) await checking;
        stop();
      }
      await exited;
    } finally {
      stop();
      await child.exited;
      clearTimeout(escalation);
      await checking?.catch(() => {});
      shutdown.signal.removeEventListener("abort", stop);
    }
  } finally {
    try {
      if (home) await rm(home, { recursive: true, force: true });
    } finally {
      process.off("SIGINT", onSignal);
      process.off("SIGTERM", onSignal);
    }
  }
}
