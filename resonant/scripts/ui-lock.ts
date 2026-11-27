import { mkdirSync, readFileSync } from "node:fs";
import { guardAgentShims } from "./agent-shims";
import { toolEnv } from "./env";

/**
 * How a real-window run shares the desktop.
 * - `focus` needs the key window or synthetic input, so it holds the one exclusive UI lock.
 * - `background` drives its own instance through the control socket only. It takes one of N shared slots, and
 *   its app launches without activating, so it runs alongside a focus run without taking focus from it.
 */
export type UiMode = "focus" | "background";

const uid = process.getuid?.();
const focusLock = `/tmp/resonant-ui-${uid}.lock`;
const slotDirectory = `/tmp/resonant-ui-${uid}.slots`;
const heldVariable = "RESONANT_UI_LOCK_HELD";
const sourceVariable = "GHOSTTY_MAC_LAUNCH_SOURCE";

/**
 * The Swift app skips its launch-time activation for any source but `cli` and `zig_run`, while the Zig core treats
 * only `app` as a desktop launch. An unknown value keeps CLI config defaults, and BackgroundActivation.swift then
 * keeps the app from ever taking focus. Every app a background run spawns inherits it from the run's environment.
 */
export const backgroundLaunchSource = "background";
const slotPollMs = 250;

/** The `// ui: focus|background` header line of a script. A script without one is `focus`, the safe default. */
export function uiMode(source: string): UiMode {
  return /^\/\/ ui: background$/m.test(source) ? "background" : "focus";
}

function slotCount() {
  const value = process.env.RESONANT_UI_SLOTS;
  if (value === undefined) return 4;
  const count = Number(value);
  if (!Number.isSafeInteger(count) || count < 1) throw new Error(`RESONANT_UI_SLOTS must be a positive integer, got ${value}`);
  return count;
}

/**
 * Holds a lockf lock on `file` in a child that lives until this process exits: the child's stdin is our pipe, so
 * any exit, even SIGKILL, closes it and releases the lock. Resolves false when `wait` is off and the lock is taken.
 */
async function hold(file: string, wait: boolean) {
  const holder = Bun.spawn(["/usr/bin/lockf", "-k", ...(wait ? [] : ["-t", "0"]), file,
    "/bin/sh", "-c", "echo held; exec cat >/dev/null"], { stdin: "pipe", stdout: "pipe", stderr: "ignore" });
  const reader = holder.stdout.getReader();
  const first = await reader.read();
  reader.releaseLock();
  if (first.done) {
    await holder.exited;
    return false;
  }
  holder.unref();
  return true;
}

async function acquire(mode: UiMode) {
  if (mode === "focus") {
    await hold(focusLock, true);
    return;
  }
  mkdirSync(slotDirectory, { recursive: true });
  const slots = slotCount();
  for (;;) {
    for (let slot = 0; slot < slots; slot++) {
      if (await hold(`${slotDirectory}/${slot}`, false)) return;
    }
    await Bun.sleep(slotPollMs);
  }
}

let held: Promise<UiMode> | undefined;

/** Marks this process and every child it spawns as holding the UI lock in `mode`. */
function markHeld(mode: UiMode) {
  for (const env of [process.env, toolEnv]) {
    env[heldVariable] = mode;
    if (mode === "background") env[sourceVariable] = backgroundLaunchSource;
  }
}

/** The mode this process or an ancestor holds the UI lock in, if any. */
export function heldUiMode(): UiMode | undefined {
  const mode = process.env[heldVariable];
  return mode === "focus" || mode === "background" ? mode : undefined;
}

/**
 * Takes the UI lock for the rest of this process, once, in the mode the entry script's header declares.
 * It also starts guarding the user's agent shims (agent-shims.ts). A process whose ancestor already holds it
 * inherits that mode through the environment and takes nothing.
 */
export function holdUiLock(mode: UiMode = uiMode(readFileSync(Bun.main, "utf8"))): Promise<UiMode> {
  const inherited = heldUiMode();
  if (inherited) {
    guardAgentShims();
    markHeld(inherited);
    return Promise.resolve(inherited);
  }
  held ??= acquire(mode).then(() => {
    guardAgentShims();
    markHeld(mode);
    return mode;
  });
  return held;
}

/** `bun ui-lock.ts <focus|background> <command...>` runs the command under the UI lock in that mode. */
if (import.meta.main) {
  const [mode, ...command] = Bun.argv.slice(2);
  if ((mode !== "focus" && mode !== "background") || command.length === 0) {
    console.error("Usage: bun resonant/scripts/ui-lock.ts <focus|background> <command...>");
    process.exit(2);
  }
  await holdUiLock(mode);
  const child = Bun.spawn(command, { env: process.env, stdin: "inherit", stdout: "inherit", stderr: "inherit" });
  const forward = (signal: NodeJS.Signals) => () => child.kill(signal);
  process.on("SIGINT", forward("SIGINT"));
  process.on("SIGTERM", forward("SIGTERM"));
  const code = await child.exited;
  process.exit(child.signalCode ? 1 : code);
}
