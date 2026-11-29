import { randomBytes } from "node:crypto";
import { dlopen, FFIType } from "bun:ffi";
import { closeSync, existsSync, mkdirSync, mkdtempSync, openSync, readFileSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { homedir, tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { parseArgs } from "node:util";
import { repoRoot } from "./env";
import { builtApp } from "./launch";
import { usageStrings } from "./usage-strings";

const appName = "Aberrant";
const cuaAppName = "Aberrant Computer Use";
const usage = "Usage: bun aberrant/scripts/install.ts [--dest <dir, default /Applications>] [--configuration Debug|Release] [--source <built app>] [--cua <built helper app>]";

/** `input.secret` is masked in the error, in case a tool's diagnostics echo what it read from stdin. */
function run(command: string[], input?: { stdin: string; secret: string }) {
  const stdin = input ? new TextEncoder().encode(input.stdin) : "ignore";
  const result = Bun.spawnSync(command, { stdin, stdout: "pipe", stderr: "pipe" });
  const stderr = result.stderr.toString().trim();
  if (!result.success) throw new Error(`${command.join(" ")} failed (${result.exitCode}): ${input ? stderr.replaceAll(input.secret, "***") : stderr}`);
  return result.stdout.toString().trim();
}

function buildCua() {
  const result = Bun.spawnSync([process.execPath, join(import.meta.dir, "build-cua.ts")], { stdout: "pipe", stderr: "inherit" });
  if (!result.success) throw new Error(`build-cua.ts failed (${result.exitCode})`);
  return result.stdout.toString().trim();
}

const identityName = "Aberrant Local Signing";

/** Ad hoc signatures change with every build, and macOS keys TCC grants to the signature, so they reset per install. */
type Signer = { kind: "identity"; hash: string; keychain: string } | { kind: "adhoc" };

function identityHash(keychain: string) {
  const listed = run(["/usr/bin/security", "find-identity", "-p", "codesigning", keychain]);
  return listed.match(new RegExp(`\\b([0-9A-F]{40}) "${identityName}"`))?.[1];
}

/**
 * Runs one `security` command read from stdin, so the keychain password in it never reaches a process's argv.
 * `security -i` exits with the status of its last command, so one command per call keeps failures visible.
 */
function securityWithPassword(password: string, args: string[]) {
  if (args.some(arg => /[\r\n]/.test(arg))) throw new Error(`security ${args[0]} cannot take an argument with a line break`);
  const line = args.map(arg => `"${arg.replace(/[\\"]/g, "\\$&")}"`).join(" ");
  run(["/usr/bin/security", "-i"], { stdin: `${line}\n`, secret: password });
}

function readOrCreatePassword(path: string) {
  if (!existsSync(path)) {
    mkdirSync(dirname(path), { recursive: true });
    writeFileSync(`${path}.partial`, randomBytes(24).toString("base64url"), { mode: 0o600 });
    renameSync(`${path}.partial`, path);
  }
  return readFileSync(path, "utf8");
}

function createIdentity(keychain: string, password: string) {
  const work = mkdtempSync(join(tmpdir(), "aberrant-signing-"));
  try {
    const [key, cert, bundle] = ["key.pem", "cert.pem", "identity.p12"].map(name => join(work, name));
    run(["/usr/bin/openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "3650", "-subj", `/CN=${identityName}`,
      "-addext", "keyUsage=critical,digitalSignature", "-addext", "extendedKeyUsage=critical,codeSigning", "-keyout", key, "-out", cert]);
    run(["/usr/bin/openssl", "pkcs12", "-export", "-inkey", key, "-in", cert, "-out", bundle, "-passout", "stdin"],
      { stdin: `${password}\n`, secret: password });
    securityWithPassword(password, ["import", bundle, "-k", keychain, "-T", "/usr/bin/codesign", "-P", password]);
  } finally {
    rmSync(work, { recursive: true, force: true });
  }
}

const signingKeychain = join(homedir(), "Library/Keychains/aberrant-local-signing.keychain-db");
const signingPassword = join(homedir(), ".config/aberrant/signing-keychain-password");

/** The keychain holds an identity this run cannot unlock, so install stops rather than replace it and lose grants. */
type LockedOut = { kind: "locked-out"; reason: string };

/**
 * Converges the dedicated keychain to unlocked and holding one code-signing identity, from any state a crashed
 * run leaves. Only a keychain with no identity is rebuilt: `find-identity` lists it even while locked.
 * `codesign --keychain` reads it directly, so it stays off the user's keychain search list.
 */
function ensureIdentity(): Signer | LockedOut {
  let password: string;
  if (existsSync(signingKeychain) && identityHash(signingKeychain)) {
    if (!existsSync(signingPassword)) return { kind: "locked-out", reason: `its password file ${signingPassword} is missing` };
    password = readFileSync(signingPassword, "utf8");
    try {
      securityWithPassword(password, ["unlock-keychain", "-p", password, signingKeychain]);
    } catch (error) {
      const native = error instanceof Error ? error.message.replace(/\s*\n\s*/g, " ") : error;
      return { kind: "locked-out", reason: `it does not unlock with ${signingPassword} (${native})` };
    }
  } else {
    // A run that crashed between creating the keychain and importing the identity leaves it empty.
    if (existsSync(signingKeychain)) run(["/usr/bin/security", "delete-keychain", signingKeychain]);
    password = readOrCreatePassword(signingPassword);
    mkdirSync(dirname(signingKeychain), { recursive: true });
    securityWithPassword(password, ["create-keychain", "-p", password, signingKeychain]);
    securityWithPassword(password, ["unlock-keychain", "-p", password, signingKeychain]);
    createIdentity(signingKeychain, password);
  }
  // Without this partition list codesign asks for the keychain password in a dialog; reapplied in case a run crashed before it.
  securityWithPassword(password, ["set-key-partition-list", "-S", "apple-tool:,apple:", "-s", "-k", password, signingKeychain]);
  const hash = identityHash(signingKeychain);
  if (!hash) throw new Error(`No "${identityName}" identity in ${signingKeychain}`);
  return { kind: "identity", hash, keychain: signingKeychain };
}

const LOCK_EX = 2;

/** flock, not a lock file, so the lock of an install that crashed dies with its process instead of going stale. */
function withUserLock<T>(body: () => T): T {
  const path = join(dirname(signingPassword), "signing.lock");
  mkdirSync(dirname(path), { recursive: true });
  const fd = openSync(path, "a", 0o600);
  try {
    const libc = dlopen("/usr/lib/libSystem.B.dylib", { flock: { args: [FFIType.i32, FFIType.i32], returns: FFIType.i32 } });
    if (libc.symbols.flock(fd, LOCK_EX) !== 0) throw new Error(`Cannot lock ${path}`);
    return body();
  } finally {
    closeSync(fd);
  }
}

function signer(): Signer {
  let bootstrap: Signer | LockedOut;
  try {
    bootstrap = withUserLock(ensureIdentity);
  } catch (error) {
    console.error(`Signing ad hoc, so macOS forgets Aberrant's permissions on every install. ${error instanceof Error ? error.message : error}`);
    return { kind: "adhoc" };
  }
  if (bootstrap.kind !== "locked-out") return bootstrap;
  const shell = (path: string) => `'${path.replaceAll("'", "'\\''")}'`;
  const reset = `security delete-keychain ${shell(signingKeychain)} && rm -f ${shell(signingPassword)}`;
  throw new Error(`${signingKeychain} holds Aberrant's signing identity, but ${bootstrap.reason}. Install stopped to keep it. `
    + `To start over with a new identity, after which macOS asks for Aberrant's permissions again, run: ${reset}`);
}

function sign(bundle: string, by: Signer, flags: string[] = []) {
  const identity = by.kind === "identity" ? ["--sign", by.hash, "--keychain", by.keychain] : ["--sign", "-"];
  run(["/usr/bin/codesign", "--force", ...flags, ...identity, bundle]);
}

function verify(bundle: string, by: Signer, flags: string[] = []) {
  run(["/usr/bin/codesign", "--verify", ...flags, "--strict", bundle]);
  if (by.kind === "adhoc") return;
  const requirement = run(["/usr/bin/codesign", "--display", "-r-", bundle]);
  const leaf = `certificate leaf = H"${by.hash.toLowerCase()}"`;
  if (!requirement.includes(leaf)) throw new Error(`${bundle} designated requirement lacks ${leaf}: ${requirement}`);
}

function cdhash(bundle: string) {
  const result = Bun.spawnSync(["/usr/bin/codesign", "--display", "--verbose=3", bundle], { stdout: "pipe", stderr: "pipe" });
  return result.success ? /^CDHash=(\w+)$/m.exec(result.stderr.toString())?.[1] : undefined;
}

/**
 * Replaces `target` with `staged` unless `target` still verifies and their CDHashes match, so a repeat install
 * touches nothing. Bytes differ on every identity signature (signing time); the CDHash covers the code, Info.plist,
 * resources and entitlements only, and is read from the signature, so it alone cannot see files damaged since.
 */
function swapIfChanged({ staged, target, verifyFlags }: { staged: string; target: string; verifyFlags: string[] }) {
  const intact = existsSync(target) && Bun.spawnSync(["/usr/bin/codesign", "--verify", ...verifyFlags, "--strict", target]).success;
  if (intact && cdhash(target) === cdhash(staged)) return;
  // Moved aside rather than deleted, so a failed rename puts the old bundle back instead of leaving none.
  const previous = `${staged}.previous`;
  const hadTarget = existsSync(target);
  if (hadTarget) renameSync(target, previous);
  try {
    renameSync(staged, target);
  } catch (error) {
    if (hadTarget) renameSync(previous, target);
    throw error;
  }
}

function designatedRequirement(bundle: string) {
  const result = Bun.spawnSync(["/usr/bin/codesign", "--display", "-r-", bundle], { stdout: "pipe", stderr: "pipe" });
  return result.success ? /designated => (.*)/.exec(result.stdout.toString())?.[1] : undefined;
}

/**
 * macOS keeps a grant bound to the requirement it was given under, so after a signer change the old grant still
 * shows as on in System Settings yet never matches. Clearing it lets Grant record one bound to the new signature.
 */
function clearGrantsFromOldSigner(bundle: string, before: string | undefined) {
  if (before === undefined || before === designatedRequirement(bundle)) return;
  const id = run(["/usr/bin/plutil", "-extract", "CFBundleIdentifier", "raw", join(bundle, "Contents/Info.plist")]);
  const reset = Bun.spawnSync(["/usr/bin/tccutil", "reset", "All", id], { stdout: "ignore", stderr: "pipe" });
  if (!reset.success) console.error(`Could not clear old macOS permissions for ${id}; turn them off and on in System Settings. ${reset.stderr.toString().trim()}`);
}

function install() {
  if (process.platform !== "darwin") throw new Error("Install runs only on macOS");
  const { values } = parseArgs({ options: {
    dest: { type: "string", default: "/Applications" },
    configuration: { type: "string", default: "Release" },
    source: { type: "string" },
    cua: { type: "string" },
  }, allowPositionals: false });
  const { configuration } = values;
  if (configuration !== "Debug" && configuration !== "Release") throw new Error(usage);
  const source = resolve(values.source ?? builtApp(repoRoot, configuration));
  const dest = resolve(values.dest);
  const sourcePlist = join(source, "Contents/Info.plist");
  if (!existsSync(sourcePlist)) throw new Error(`Build the app first. Missing ${sourcePlist}`);

  const cuaSource = resolve(values.cua ?? buildCua());
  if (!existsSync(join(cuaSource, "Contents/Info.plist"))) throw new Error(`Missing computer-use helper at ${cuaSource}`);

  mkdirSync(dest, { recursive: true });
  const target = join(dest, `${appName}.app`);
  // Stage beside the targets so each swap is a rename, and both bundles verify before either replaces anything.
  const staging = mkdtempSync(join(dest, `.${appName}-install-`));
  try {
    const staged = join(staging, `${appName}.app`);
    run(["/usr/bin/ditto", source, staged]);
    const plist = join(staged, "Contents/Info.plist");
    for (const key of ["CFBundleName", "CFBundleDisplayName"]) {
      run(["/usr/bin/plutil", "-replace", key, "-string", appName, plist]);
    }
    const info: unknown = JSON.parse(run(["/usr/bin/plutil", "-convert", "json", "-o", "-", plist]));
    if (typeof info !== "object" || info === null || Array.isArray(info)) throw new Error(`${plist} is not a dictionary`);
    for (const [key, text] of Object.entries(usageStrings(info))) {
      run(["/usr/bin/plutil", "-replace", key, "-string", text, plist]);
    }
    run(["/usr/bin/xattr", "-cr", staged]);
    const by = signer();
    sign(staged, by, ["--deep", "--preserve-metadata=entitlements"]);
    verify(staged, by, ["--deep"]);

    // A bundle of its own beside the host, so the helper's TCC grants survive host rebuilds (D19).
    // Ad hoc keeps build-cua's signature, which stays stable until pin.json or the helper icon changes.
    const stagedCua = join(staging, `${cuaAppName}.app`);
    run(["/usr/bin/ditto", cuaSource, stagedCua]);
    if (by.kind === "identity") sign(stagedCua, by);
    verify(stagedCua, by);

    const cuaTarget = join(dest, `${cuaAppName}.app`);
    // Grants are per bundle ID, not per path, so only the default install may clear them; fixtures use real IDs.
    const [hostBefore, cuaBefore] = [target, cuaTarget].map(designatedRequirement);
    swapIfChanged({ staged, target, verifyFlags: ["--deep"] });
    swapIfChanged({ staged: stagedCua, target: cuaTarget, verifyFlags: [] });
    if (dest === "/Applications") {
      clearGrantsFromOldSigner(target, hostBefore);
      clearGrantsFromOldSigner(cuaTarget, cuaBefore);
    }
  } finally {
    rmSync(staging, { recursive: true, force: true });
  }
  process.stdout.write(`${target}\n${join(dest, `${cuaAppName}.app`)}\n`);
}

try {
  install();
} catch (error) {
  console.error(error instanceof Error ? error.message : "Install failed");
  process.exitCode = 1;
}
