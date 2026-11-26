import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readlinkSync } from "node:fs";
import { rm } from "node:fs/promises";
import { homedir } from "node:os";
import { join } from "node:path";
import { toolEnv } from "./env";
import { heldUiMode } from "./ui-lock";

function frontmostPid() {
  const front = Bun.spawnSync(["/usr/bin/lsappinfo", "front"]);
  if (!front.success) return undefined;
  const info = Bun.spawnSync(["/usr/bin/lsappinfo", "info", "-only", "pid", front.stdout.toString().trim()]);
  return info.success ? info.stdout.toString().match(/\bpid\s*=\s*(\d+)/)?.[1] : undefined;
}

/**
 * The Swift app skips its launch-time activation for any source but `cli` and `zig_run`, while the Zig core treats
 * only `app` as a desktop launch. An unknown value keeps CLI config defaults and launches without taking focus.
 */
export const backgroundLaunchSource = "background";

/** The user's Claude Code link, which Claude's native installer re-points when it runs under another XDG_DATA_HOME. */
function userClaudeLink() {
  try {
    return readlinkSync(join(homedir(), ".local/bin/claude"));
  } catch {
    return undefined;
  }
}

export type BuildConfiguration = "Debug" | "Release";

export function builtApp(root: string, configuration: BuildConfiguration) {
  return join(root, "macos/build", configuration, "Ghostty.app");
}

export async function launchDebugApp({ root, app, homePrefix, harnessToken, inspect }: {
  root: string;
  app: string;
  homePrefix: string;
  harnessToken?: string;
  inspect?: (pid: number, previousFrontmostPid: string | undefined, signal: AbortSignal, home: string) => Promise<void>;
}) {
  const plist = join(app, "Contents/Info.plist");
  if (!existsSync(plist)) throw new Error(`Build the app first. Missing ${plist}`);
  const bundle = Bun.spawnSync(["/usr/bin/plutil", "-extract", "CFBundleExecutable", "raw", plist]);
  const name = bundle.stdout.toString().trim();
  if (!bundle.success || !name) throw new Error(`Cannot read CFBundleExecutable from ${plist}`);
  const executable = join(app, "Contents/MacOS", name);

  const claudeLink = userClaudeLink();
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
    const fixture = join(root, "resonant/fixtures/base/ghostty/config.ghostty");
    copyFileSync(fixture, config);
    if (toolEnv.RESONANT_DISABLE === "1") {
      mkdirSync(join(configHome, "ghostty"));
      copyFileSync(fixture, join(configHome, "ghostty/config.ghostty"));
    }
    const env: NodeJS.ProcessEnv = {
      ...toolEnv,
      RESONANT_HOME: home,
      // XDG_DATA_HOME stays the user's: the app never reads it, and an agent started in a tab installs itself under it.
      XDG_CONFIG_HOME: configHome,
      XDG_STATE_HOME: join(home, "state"),
      XDG_CACHE_HOME: join(home, "cache"),
      // Foundation resolves ~/Library from this, so Ghostty's Application Support config is the empty <home>/user one.
      CFFIXED_USER_HOME: join(home, "user"),
      LLVM_PROFILE_FILE: join(home, "%p.profraw"),
    };
    delete env.RESONANT_HARNESS_TOKEN;
    // An explicit path would replace the resonant config the app should find on its own.
    delete env.GHOSTTY_CONFIG_PATH;
    const configArg = `--config-file=${config}`;
    const validation = Bun.spawn([executable, "+validate-config", configArg], {
      cwd: root, env, signal: shutdown.signal, killSignal: "SIGKILL", stdout: "inherit", stderr: "inherit",
    });
    const validationCode = await validation.exited;
    if (shutdown.signal.aborted) return;
    if (validationCode !== 0) throw new Error(`Fixture config is invalid (${validation.signalCode ?? validationCode})`);

    const previousFrontmostPid = inspect ? frontmostPid() : undefined;
    const appEnv: NodeJS.ProcessEnv = harnessToken ? { ...env, RESONANT_HARNESS_TOKEN: harnessToken } : { ...env };
    if (heldUiMode() === "background") appEnv.GHOSTTY_MAC_LAUNCH_SOURCE = backgroundLaunchSource;
    const output = harnessToken ? "ignore" : "inherit";
    // The app finds the fixture as its resonant config; a --config-file here would load it twice.
    const child = Bun.spawn([executable], {
      cwd: root, env: appEnv, stdout: output, stderr: output,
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
    try {
      process.stdout.write(`pid=${child.pid} home=${home}\n`);
      const exited = child.exited.then(code => {
        inspection.abort();
        if (!escalation) throw new Error(`Ghostty exited unexpectedly (${child.signalCode ?? code})`);
      });
      if (inspect) {
        checking = inspect(child.pid, previousFrontmostPid, inspection.signal, home);
        await Promise.race([checking, exited]);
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
      const relinked = userClaudeLink();
      if (relinked !== claudeLink) {
        process.exitCode = 1;
        process.stderr.write(`ERROR: ~/.local/bin/claude changed during the run, from ${claudeLink} to ${relinked}. Restore it.\n`);
      }
    }
  }
}
