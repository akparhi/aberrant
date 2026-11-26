import { expect, test } from "bun:test";
import { cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { repoRoot } from "./env";

const fixture = `#!/bin/sh
if [ "$1" = "+validate-config" ]; then
  printf '%s\\n' "$GHOSTTY_CONFIG_PATH" "$XDG_CONFIG_HOME" "${"$"}{2#--config-file=}" > "$PROBE/validation"
  exit 0
fi
case "$SCENARIO" in
  ignore-term) trap '' TERM ;;
  relink) printf '%s\\n' "$XDG_DATA_HOME" > "$PROBE/data-home"; ln -sfn "$PROBE/elsewhere" "$HOME/.local/bin/claude" ;;
esac
printf '%s\\n' "$GHOSTTY_CONFIG_PATH" "$XDG_CONFIG_HOME" "$#" "$RESONANT_HOME" > "$PROBE/launch"
printf '%s\\n' "$$" > "$PROBE/pid"
case "$SCENARIO" in
  self-kill) kill -KILL "$$" ;;
  relink) exec /bin/sleep 60 ;;
  clean-exit) exit 0 ;;
  ignore-term) exec /bin/sleep 60 ;;
esac
`;

function alive(pid: number) {
  try {
    process.kill(pid, 0);
    return true;
  } catch (error) {
    if (error instanceof Error && "code" in error && error.code === "ESRCH") return false;
    throw error;
  }
}

async function exitWithin(exited: Promise<number>, ms: number) {
  let timer: ReturnType<typeof setTimeout> | undefined;
  try {
    return await Promise.race([exited, new Promise<null>(resolve => { timer = setTimeout(() => resolve(null), ms); })]);
  } finally {
    clearTimeout(timer);
  }
}

const launchers = [
  ["dev.ts", "run"],
  ["dev.ts", "smoke"],
  ["run.ts", "--fixture", "base"],
];

const scratch = join(repoRoot, ".tmp");
mkdirSync(scratch, { recursive: true });
const ignore = join(scratch, ".gitignore");
if (!existsSync(ignore)) writeFileSync(ignore, "*\n");

for (const args of launchers) {
  for (const scenario of ["self-kill", "ignore-term", "clean-exit"]) {
    test.concurrent(`${args.join(" ")} with ${scenario}`, async () => {
      const probe = mkdtempSync(join(scratch, "launch-probe-"));
      const app = join(probe, "macos/build/Debug/Ghostty.app/Contents");
      const scripts = join(probe, "resonant/scripts");
      const pidFile = join(probe, "pid");
      let home: string | undefined;
      try {
        mkdirSync(join(app, "MacOS"), { recursive: true });
        mkdirSync(scripts, { recursive: true });
        cpSync(join(repoRoot, "resonant/scripts"), scripts, { recursive: true });
        cpSync(join(repoRoot, "resonant/fixtures"), join(probe, "resonant/fixtures"), { recursive: true });
        writeFileSync(join(app, "Info.plist"), '<plist version="1.0"><dict><key>CFBundleExecutable</key><string>fixture</string></dict></plist>');
        writeFileSync(join(app, "MacOS/fixture"), fixture, { mode: 0o700 });
        const inherited = join(probe, "inherited-config");
        writeFileSync(inherited, "# sentinel\n");
        const child = Bun.spawn([process.execPath, join(scripts, args[0]), ...args.slice(1)], {
          cwd: probe,
          env: { ...process.env, PROBE: probe, SCENARIO: scenario, RESONANT_HOME: "", GHOSTTY_CONFIG_PATH: inherited },
          detached: true, stdin: "ignore", stdout: "ignore", stderr: "ignore",
        });
        try {
          const deadline = performance.now() + 3000;
          while (!existsSync(pidFile) && child.exitCode === null && performance.now() < deadline) await Bun.sleep(20);
          const fixturePid = Number(readFileSync(pidFile, "utf8"));
          expect(fixturePid).toBeGreaterThan(1);
          const [ghosttyConfigPath, configHome, argumentCount, reportedHome] = readFileSync(join(probe, "launch"), "utf8").trimEnd().split("\n");
          home = reportedHome || configHome;
          if (scenario === "ignore-term") child.kill("SIGTERM");
          const code = await exitWithin(child.exited, 4000);
          expect(code).toBe(scenario === "ignore-term" ? 0 : 1);
          expect(alive(fixturePid)).toBe(false);
          expect(existsSync(home)).toBe(false);
          expect(ghosttyConfigPath).toBe("");
          expect(argumentCount).toBe("0");
          expect(readFileSync(join(probe, "validation"), "utf8")).toBe(`\n${configHome}\n${join(home, "config/config")}\n`);
        } finally {
          if (alive(-child.pid)) process.kill(-child.pid, "SIGKILL");
          await child.exited;
          if (home) rmSync(home, { recursive: true, force: true });
        }
      } finally {
        rmSync(probe, { recursive: true, force: true });
      }
    }, 8000);
  }
}

test("an app run that re-points ~/.local/bin/claude fails the launcher, and the app keeps the user's XDG_DATA_HOME", async () => {
  const probe = mkdtempSync(join(scratch, "launch-probe-"));
  const app = join(probe, "macos/build/Debug/Ghostty.app/Contents");
  const scripts = join(probe, "resonant/scripts");
  const user = join(probe, "user");
  try {
    mkdirSync(join(app, "MacOS"), { recursive: true });
    mkdirSync(join(user, ".local/bin"), { recursive: true });
    symlinkSync(join(user, ".local/share/claude/versions/1.0.0"), join(user, ".local/bin/claude"));
    cpSync(join(repoRoot, "resonant/scripts"), scripts, { recursive: true });
    cpSync(join(repoRoot, "resonant/fixtures"), join(probe, "resonant/fixtures"), { recursive: true });
    writeFileSync(join(app, "Info.plist"), '<plist version="1.0"><dict><key>CFBundleExecutable</key><string>fixture</string></dict></plist>');
    writeFileSync(join(app, "MacOS/fixture"), fixture, { mode: 0o700 });
    const child = Bun.spawn([process.execPath, join(scripts, "run.ts"), "--fixture", "base"], {
      cwd: probe,
      env: { ...process.env, HOME: user, XDG_DATA_HOME: join(user, "data"), PROBE: probe, SCENARIO: "relink", RESONANT_HOME: "" },
      detached: true, stdin: "ignore", stdout: "ignore", stderr: "pipe",
    });
    try {
      const deadline = performance.now() + 3000;
      while (!existsSync(join(probe, "pid")) && child.exitCode === null && performance.now() < deadline) await Bun.sleep(20);
      child.kill("SIGTERM");
      expect(await exitWithin(child.exited, 4000)).toBe(1);
      expect(await new Response(child.stderr).text()).toContain(`~/.local/bin/claude changed during the run`);
      expect(readFileSync(join(probe, "data-home"), "utf8")).toBe(`${join(user, "data")}\n`);
    } finally {
      if (alive(-child.pid)) process.kill(-child.pid, "SIGKILL");
      await child.exited;
    }
  } finally {
    rmSync(probe, { recursive: true, force: true });
  }
}, 8000);
