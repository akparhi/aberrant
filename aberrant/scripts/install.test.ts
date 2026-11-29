import { afterEach, expect, test } from "bun:test";
import { copyFileSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { usageDescriptions, usageStrings } from "./usage-strings";

const roots: string[] = [];
afterEach(() => {
  for (const root of roots.splice(0)) rmSync(root, { recursive: true, force: true });
});

function sh(command: string[]) {
  const result = Bun.spawnSync(command, { stdout: "pipe", stderr: "pipe" });
  if (!result.success) throw new Error(`${command.join(" ")}: ${result.stderr.toString()}`);
  return result.stdout.toString() + result.stderr.toString();
}

function fakeBundle(path: string, plist: Record<string, string>, executables: string[]) {
  mkdirSync(join(path, "Contents/MacOS"), { recursive: true });
  for (const name of executables) copyFileSync("/usr/bin/true", join(path, "Contents/MacOS", name));
  const entries = Object.entries({ ...plist, CFBundleExecutable: executables[0], CFBundlePackageType: "APPL" })
    .map(([key, value]) => `<key>${key}</key><string>${value}</string>`).join("");
  writeFileSync(join(path, "Contents/Info.plist"),
    `<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>${entries}</dict></plist>`);
  sh(["/usr/bin/codesign", "--force", "--sign", "-", path]);
}

function fixture() {
  const root = mkdtempSync(join(tmpdir(), "aberrant-install-"));
  roots.push(root);
  const app = join(root, "build/Aberrant.app");
  fakeBundle(app, {
    CFBundleIdentifier: "dev.aberrant.app",
    NSCameraUsageDescription: "A program running within Ghostty would like to use the camera.",
    NSFutureUsageDescription: "A program running within Ghostty would like to do something new.",
  }, ["aberrant"]);
  const cua = join(root, "build/Aberrant Computer Use.app");
  fakeBundle(cua, { CFBundleIdentifier: "dev.aberrant.app.cua" }, ["cua-driver", "cua-cursor-theme"]);
  return { root, app, cua, dest: join(root, "Applications") };
}

function install(paths: ReturnType<typeof fixture>) {
  const result = Bun.spawnSync([process.execPath, join(import.meta.dir, "install.ts"),
    "--dest", paths.dest, "--source", paths.app, "--cua", paths.cua], { stdout: "pipe", stderr: "pipe" });
  expect(result.stderr.toString()).toBe("");
  expect(result.exitCode).toBe(0);
}

function installedPlist(dest: string) {
  const json: unknown = JSON.parse(sh(["/usr/bin/plutil", "-convert", "json", "-o", "-", join(dest, "Aberrant.app/Contents/Info.plist")]));
  if (typeof json !== "object" || json === null) throw new Error("Info.plist is not a dictionary");
  return Object.fromEntries(Object.entries(json));
}

test("usage strings replace Ghostty wording and rename keys the table does not know", () => {
  const strings = usageStrings({
    NSCameraUsageDescription: "A program running within Ghostty would like to use the camera.",
    NSFutureUsageDescription: "Ghostty would like to do something new.",
    CFBundleName: "Ghostty",
  });
  expect(strings.NSCameraUsageDescription).toBe("A program running within Aberrant would like to use your camera.");
  expect(strings.NSFutureUsageDescription).toBe("Aberrant would like to do something new.");
  expect(strings).not.toHaveProperty("CFBundleName");
});

test("install writes every usage string, none naming Ghostty, and both bundles verify", () => {
  const paths = fixture();
  install(paths);
  const plist = installedPlist(paths.dest);
  for (const [key, text] of Object.entries(usageDescriptions)) expect(plist[key]).toBe(text);
  const usage = Object.entries(plist).filter(([key]) => key.endsWith("UsageDescription"));
  expect(usage.filter(([, value]) => String(value).includes("Ghostty"))).toEqual([]);
  sh(["/usr/bin/codesign", "--verify", "--deep", "--strict", join(paths.dest, "Aberrant.app")]);
  sh(["/usr/bin/codesign", "--verify", "--strict", join(paths.dest, "Aberrant Computer Use.app")]);
});
