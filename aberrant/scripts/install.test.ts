import { afterEach, expect, setDefaultTimeout, test } from "bun:test";
import { copyFileSync, mkdirSync, mkdtempSync, readFileSync, rmSync, statSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { usageDescriptions, usageStrings } from "./usage-strings";

// Each test runs several real codesign and keychain commands, which take seconds on a loaded machine.
setDefaultTimeout(60_000);

const roots: string[] = [];
afterEach(() => {
  for (const root of roots.splice(0)) {
    Bun.spawnSync(["/usr/bin/security", "delete-keychain", keychainOf(root)], { stdout: "ignore", stderr: "ignore" });
    rmSync(root, { recursive: true, force: true });
  }
});

const keychainOf = (root: string) => join(root, "home/Library/Keychains/aberrant-local-signing.keychain-db");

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
  const home = join(root, "home");
  mkdirSync(home);
  return { root, app, cua, home, dest: join(root, "Applications") };
}

/** Runs install.ts with HOME in the fixture, so its keychain and password never touch the real ones. */
function runInstall(paths: ReturnType<typeof fixture>, bunArgs: string[] = []) {
  const result = Bun.spawnSync([process.execPath, ...bunArgs, join(import.meta.dir, "install.ts"),
    "--dest", paths.dest, "--source", paths.app, "--cua", paths.cua],
  { env: { ...process.env, HOME: paths.home }, stdout: "pipe", stderr: "pipe" });
  return { exitCode: result.exitCode, stderr: result.stderr.toString() };
}

function install(paths: ReturnType<typeof fixture>) {
  const result = runInstall(paths);
  expect(result).toMatchObject({ exitCode: 0 });
  return result.stderr;
}

const verifies = (bundle: string) => Bun.spawnSync(["/usr/bin/codesign", "--verify", "--deep", "--strict", bundle]).success;

function requirement(bundle: string) {
  return sh(["/usr/bin/codesign", "--display", "-r-", bundle]);
}

function leaves(dest: string) {
  return ["Aberrant.app", "Aberrant Computer Use.app"].map(name => {
    const bundle = join(dest, name);
    sh(["/usr/bin/codesign", "--verify", "--deep", "--strict", bundle]);
    return requirement(bundle).match(/certificate leaf = H"([0-9a-f]{40})"/)?.[1];
  });
}

const keychainIdentity = (root: string) =>
  sh(["/usr/bin/security", "find-identity", "-p", "codesigning", keychainOf(root)]).match(/\b([0-9A-F]{40}) "Aberrant Local Signing"/)?.[1].toLowerCase();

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
  expect(install(paths)).toBe("");
  const plist = installedPlist(paths.dest);
  for (const [key, text] of Object.entries(usageDescriptions)) expect(plist[key]).toBe(text);
  expect(plist).toMatchObject({
    NSDesktopFolderUsageDescription: "A program running within Aberrant would like to access files in your Desktop folder.",
    NSCameraUsageDescription: "A program running within Aberrant would like to use your camera.",
    NSAppleEventsUsageDescription: "A program running within Aberrant would like to use AppleScript.",
    NSRemovableVolumesUsageDescription: "A program running within Aberrant would like to access files on a removable volume.",
  });
  const usage = Object.entries(plist).filter(([key]) => key.endsWith("UsageDescription"));
  expect(usage.filter(([, value]) => String(value).includes("Ghostty"))).toEqual([]);
  sh(["/usr/bin/codesign", "--verify", "--deep", "--strict", join(paths.dest, "Aberrant.app")]);
  sh(["/usr/bin/codesign", "--verify", "--strict", join(paths.dest, "Aberrant Computer Use.app")]);
});

test("install signs both bundles with one identity that survives reinstalls, off the keychain search list", () => {
  const paths = fixture();
  expect(install(paths)).toBe("");
  const [host, helper] = leaves(paths.dest);
  expect(host).toMatch(/^[0-9a-f]{40}$/);
  expect(helper).toBe(host);
  expect(requirement(join(paths.dest, "Aberrant.app"))).toContain(`identifier "dev.aberrant.app" and certificate leaf`);
  expect(statSync(join(paths.home, ".config/aberrant/signing-keychain-password")).mode & 0o777).toBe(0o600);
  expect(sh(["/usr/bin/security", "list-keychains", "-d", "user"])).not.toContain(paths.root);

  expect(install(paths)).toBe("");
  expect(leaves(paths.dest)).toEqual([host, helper]);
});

test("a repeat install of unchanged bundles leaves both in place, so a running helper keeps its files", () => {
  const paths = fixture();
  install(paths);
  const inodes = () => ["Aberrant.app", "Aberrant Computer Use.app"].map(name => statSync(join(paths.dest, name)).ino);
  const before = inodes();
  install(paths);
  expect(inodes()).toEqual(before);
});

test("a reinstall of unchanged sources repairs bundles damaged after install", () => {
  const paths = fixture();
  install(paths);
  const bundles = ["Aberrant.app", "Aberrant Computer Use.app"].map(name => join(paths.dest, name));
  for (const bundle of bundles) {
    mkdirSync(join(bundle, "Contents/Resources"), { recursive: true });
    writeFileSync(join(bundle, "Contents/Resources/unsealed.txt"), "damage");
  }
  expect(bundles.map(verifies)).toEqual([false, false]);
  install(paths);
  expect(bundles.map(verifies)).toEqual([true, true]);
});

test("a helper that fails verification leaves both installed bundles untouched", () => {
  const paths = fixture();
  install(paths);
  const installed = ["Aberrant.app", "Aberrant Computer Use.app"].map(name => join(paths.dest, name));
  const inodes = () => installed.map(bundle => statSync(bundle).ino);
  const before = inodes();
  mkdirSync(join(paths.app, "Contents/Resources"));
  writeFileSync(join(paths.app, "Contents/Resources/new.txt"), "a newer host");
  mkdirSync(join(paths.cua, "Contents/Resources"));
  symlinkSync("/etc/hosts", join(paths.cua, "Contents/Resources/outside"));
  expect(runInstall(paths).exitCode).not.toBe(0);
  expect(inodes()).toEqual(before);
  expect(installed.map(verifies)).toEqual([true, true]);
});

test("the keychain password never appears in a spawned command's arguments", () => {
  const paths = fixture();
  const preload = join(paths.root, "record-argv.ts");
  writeFileSync(preload, `import { appendFileSync } from "node:fs";
const spawnSync = Bun.spawnSync;
Bun.spawnSync = ((first, ...rest) => {
  appendFileSync(process.env.HOME + "/argv.jsonl", JSON.stringify(Array.isArray(first) ? first : first.cmd) + "\\n");
  return spawnSync(first, ...rest);
}) as typeof spawnSync;
`);
  for (let run = 0; run < 2; run++) expect(runInstall(paths, ["--preload", preload])).toMatchObject({ exitCode: 0 });
  const password = readFileSync(join(paths.home, ".config/aberrant/signing-keychain-password"), "utf8");
  const commands: string[][] = readFileSync(join(paths.home, "argv.jsonl"), "utf8").trim().split("\n").map(line => JSON.parse(line));
  expect(commands.filter(([tool]) => tool === "/usr/bin/security").length).toBeGreaterThan(4);
  expect(commands.filter(argv => argv.some(arg => arg.includes(password)))).toEqual([]);
});

test("install rebuilds a keychain a crashed run left without an identity", () => {
  const paths = fixture();
  const password = join(paths.home, ".config/aberrant/signing-keychain-password");
  mkdirSync(dirname(password), { recursive: true });
  writeFileSync(password, "left-by-a-crash", { mode: 0o600 });
  mkdirSync(dirname(keychainOf(paths.root)), { recursive: true });
  sh(["/usr/bin/security", "create-keychain", "-p", "left-by-a-crash", keychainOf(paths.root)]);
  expect(install(paths)).toBe("");
  expect(leaves(paths.dest)[0]).toMatch(/^[0-9a-f]{40}$/);
});

for (const damage of ["lost", "wrong"] as const) {
  test(`install keeps an identity whose password file is ${damage}, stops with a reset command, and resumes once it is back`, () => {
    const paths = fixture();
    install(paths);
    const before = leaves(paths.dest);
    const passwordFile = join(paths.home, ".config/aberrant/signing-keychain-password");
    const password = readFileSync(passwordFile, "utf8");
    if (damage === "lost") rmSync(passwordFile);
    else writeFileSync(passwordFile, "not-the-password");
    mkdirSync(join(paths.app, "Contents/Resources"));
    writeFileSync(join(paths.app, "Contents/Resources/new.txt"), "a newer host");

    const stopped = runInstall(paths);
    expect(stopped.exitCode).toBe(1);
    expect(stopped.stderr.trim().split("\n")).toHaveLength(1);
    expect(stopped.stderr).toContain(`security delete-keychain '${keychainOf(paths.root)}'`);
    expect(keychainIdentity(paths.root)).toBe(before[0]);
    expect(leaves(paths.dest)).toEqual(before);

    writeFileSync(passwordFile, password);
    expect(install(paths)).toBe("");
    expect(leaves(paths.dest)).toEqual(before);
  });
}

test("concurrent first installs share one identity", async () => {
  const paths = fixture();
  const dests = [1, 2, 3].map(n => join(paths.root, `Applications${n}`));
  const exits = await Promise.all(dests.map(dest => Bun.spawn([process.execPath, join(import.meta.dir, "install.ts"),
    "--dest", dest, "--source", paths.app, "--cua", paths.cua],
  { env: { ...process.env, HOME: paths.home }, stdout: "ignore", stderr: "ignore" }).exited));
  expect(exits).toEqual([0, 0, 0]);
  const hosts = dests.map(dest => leaves(dest)[0]);
  expect(hosts[0]).toMatch(/^[0-9a-f]{40}$/);
  expect(hosts).toEqual([hosts[0], hosts[0], hosts[0]]);
  expect(keychainIdentity(paths.root)).toBe(hosts[0]);
});

test("install falls back to ad hoc with one warning when it cannot create the keychain", () => {
  const paths = fixture();
  mkdirSync(join(paths.home, "Library"));
  writeFileSync(join(paths.home, "Library/Keychains"), "not a directory");
  const warning = install(paths);
  expect(warning.trim().split("\n")).toHaveLength(1);
  expect(warning).toStartWith("Signing ad hoc");
  for (const name of ["Aberrant.app", "Aberrant Computer Use.app"]) {
    sh(["/usr/bin/codesign", "--verify", "--deep", "--strict", join(paths.dest, name)]);
    expect(requirement(join(paths.dest, name))).toContain("cdhash");
  }
});
