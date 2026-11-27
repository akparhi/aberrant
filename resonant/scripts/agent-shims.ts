import { lstatSync, readdirSync, readlinkSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";

/** What identifies an entry of `~/.local/bin` without reading it: a link's target, or a file's size and mtime. */
function describe(path: string) {
  const stat = lstatSync(path);
  return stat.isSymbolicLink() ? `-> ${readlinkSync(path)}` : `${stat.size} bytes, mtime ${stat.mtimeMs}`;
}

function snapshot(directory: string) {
  const entries = new Map<string, string>();
  try {
    for (const name of readdirSync(directory)) {
      try {
        entries.set(name, describe(join(directory, name)));
      } catch {
        // Gone between readdir and lstat; the exit-time comparison sees it as removed.
      }
    }
  } catch {
    // No ~/.local/bin: nothing for an agent to re-point.
  }
  return entries;
}

let guarded = false;

/**
 * Records every shim in the user's `~/.local/bin` (claude, codex, and any other agent) and, when this process exits,
 * fails it with exit code 1 if one was re-pointed, replaced, added or removed. Read-only: it never writes the user's
 * files. Idempotent, so every entry point may call it. A change that is not ours (the user updating an agent
 * mid-run) also fails the run, which beats leaving a re-pointed shim unnoticed.
 */
export function guardAgentShims(directory = join(homedir(), ".local/bin")) {
  if (guarded) return;
  guarded = true;
  const before = snapshot(directory);
  process.on("exit", () => {
    const after = snapshot(directory);
    for (const name of new Set([...before.keys(), ...after.keys()])) {
      if (before.get(name) === after.get(name)) continue;
      process.exitCode = 1;
      process.stderr.write(`ERROR: ~/.local/bin/${name} changed during the run, from ${before.get(name) ?? "absent"} to ${after.get(name) ?? "absent"}. Restore it.\n`);
    }
  });
}
