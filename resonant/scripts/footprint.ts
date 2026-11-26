import { dlopen } from 'bun:ffi';
import { mkdir, mkdtemp, rm, writeFile } from 'node:fs/promises';
import { basename, join } from 'node:path';
import { parseArgs } from 'node:util';

const applications = {
  stock: '/Applications/Ghostty.app',
  cmux: '/Applications/cmux.app',
};
const scratch = join(import.meta.dir, '../../.tmp');
const stockTabs = { 'stock-1': 1, 'stock-5': 5, 'stock-15': 15 };
type Process = { pid: number; ppid: number; uid: number; start: string; executable: string };
type Attribution = 'root' | 'descendant' | 'responsible-pid' | 'bundle-path' | 'bundle-id';

function run(args: string[]) {
  const result = Bun.spawnSync(args, { env: { ...process.env, LC_ALL: 'C' } });
  if (result.exitCode !== 0) throw new Error(`${args[0]} failed: ${result.stderr.toString().trim()}`);
  return result.stdout.toString();
}

function processes(): Process[] {
  return run(['/bin/ps', '-axww', '-o', 'pid=,ppid=,uid=,lstart=,comm=']).trim().split('\n').map(line => {
    const row = line.match(/^\s*(\d+)\s+(\d+)\s+(-?\d+)\s+((?:\S+\s+){4}\S+)\s+(.+)$/);
    if (!row) throw new Error(`Unexpected ps row: ${line}`);
    return { pid: Number(row[1]), ppid: Number(row[2]), uid: Number(row[3]), start: row[4], executable: row[5] };
  });
}

function tree(rows: Process[], roots: Iterable<number>) {
  const pids = new Set(roots);
  let previousSize = 0;
  while (pids.size !== previousSize) {
    previousSize = pids.size;
    for (const row of rows) if (pids.has(row.ppid)) pids.add(row.pid);
  }
  return pids;
}

function sameProcess(left: Process, right: Process) {
  return left.pid === right.pid && left.start === right.start && left.executable === right.executable;
}

function postNewTab(pid: number) {
  const cg = dlopen('/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics', {
    CGPreflightPostEventAccess: { returns: 'bool' },
    CGEventCreateKeyboardEvent: { args: ['ptr', 'u16', 'bool'], returns: 'ptr' },
    CGEventSetFlags: { args: ['ptr', 'u64'], returns: 'void' },
    CGEventPostToPid: { args: ['i32', 'ptr'], returns: 'void' },
  });
  try {
    if (!cg.symbols.CGPreflightPostEventAccess()) {
      throw new Error('Accessibility event posting is not granted; skipping tab creation without a prompt');
    }
    const cf = dlopen('/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation', {
      CFRelease: { args: ['ptr'], returns: 'void' },
    });
    try {
      for (const down of [true, false]) {
        const event = cg.symbols.CGEventCreateKeyboardEvent(null, 17, down); // macOS virtual key for T
        if (!event) throw new Error('Could not create tab key event');
        try {
          cg.symbols.CGEventSetFlags(event, 1n << 20n); // Command modifier
          cg.symbols.CGEventPostToPid(pid, event);
        } finally {
          cf.symbols.CFRelease(event);
        }
      }
    } finally {
      cf.close();
    }
  } finally {
    cg.close();
  }
}

export async function withStockGhostty<T>(
  { tabs, idleShell }: { tabs: number; idleShell: boolean },
  use: (pid: number, signal: AbortSignal) => Promise<T>,
) {
  const abort = new AbortController();
  const interrupt = () => abort.abort(new Error('Interrupted'));
  process.on('SIGINT', interrupt);
  process.on('SIGTERM', interrupt);
  let fixture: string | undefined;
  try {
    await mkdir(scratch, { recursive: true });
    fixture = await mkdtemp(join(scratch, 'ghostty-'));
    await mkdir(join(fixture, 'ghostty'));
    const config = join(fixture, 'ghostty/config.ghostty');
    await writeFile(config, `window-save-state = never
confirm-close-surface = false
quit-after-last-window-closed = true
auto-update = off
shell-integration = none
title = Resonant Ghostty fixture
keybind = super+t=new_tab
`);
    const executable = `${applications.stock}/Contents/MacOS/ghostty`;
    const args = ['--config-default-files=false', `--config-file=${config}`];
    run([executable, '+validate-config', `--config-file=${config}`]);
    const app = Bun.spawn([executable, ...args], {
      cwd: fixture,
      env: {
        HOME: process.env.HOME, USER: process.env.USER, LOGNAME: process.env.LOGNAME,
        SHELL: process.env.SHELL, PATH: process.env.PATH,
        XDG_CONFIG_HOME: fixture, XDG_STATE_HOME: fixture, XDG_CACHE_HOME: fixture,
        ...(idleShell ? { ZDOTDIR: fixture } : {}),
      },
      stdout: 'ignore', stderr: 'inherit',
    });
    const waitForShells = async (expected: number) => {
      const deadline = performance.now() + 5000;
      while (performance.now() < deadline) {
        abort.signal.throwIfAborted();
        if (app.exitCode !== null) throw new Error(`Ghostty exited with ${app.exitCode}`);
        const rows = processes();
        const pids = tree(rows, [app.pid]);
        const actual = rows.filter(row => pids.has(row.pid) && /^-?zsh$/.test(basename(row.executable))).length;
        if (actual === expected || (!idleShell && actual >= expected)) return;
        if (actual > expected) throw new Error(`Expected ${expected} fixture shells, found ${actual}`);
        await Bun.sleep(100);
      }
      throw new Error(`Expected ${expected} fixture shells before timeout`);
    };
    try {
      await waitForShells(1);
      for (let count = 2; count <= tabs; count++) {
        postNewTab(app.pid);
        await waitForShells(count);
      }
      return await use(app.pid, abort.signal);
    } finally {
      let children: Process[] = [];
      try {
        const rows = processes();
        const pids = tree(rows, [app.pid]);
        children = rows.filter(row => row.pid !== app.pid && pids.has(row.pid));
      } finally {
        if (app.exitCode === null) app.kill('SIGKILL');
        await app.exited;
      }
      for (const row of processes()) {
        if (children.some(child => sameProcess(child, row))) {
          try { process.kill(row.pid, 'SIGKILL'); } catch (error) {
            if (!(error instanceof Error && 'code' in error && error.code === 'ESRCH')) throw error;
          }
        }
      }
    }
  } finally {
    process.off('SIGINT', interrupt);
    process.off('SIGTERM', interrupt);
    if (fixture) await rm(fixture, { recursive: true, force: true });
  }
}

function bundleIds() {
  const ids = new Map<number, string>();
  for (const record of run(['/usr/bin/lsappinfo', 'list']).split(/^\d+\) /m)) {
    const pid = record.match(/^\s+pid = (\d+) /m);
    const id = record.match(/^\s+bundleID="([^"]+)"/m);
    if (pid && id) ids.set(Number(pid[1]), id[1]);
  }
  return ids;
}

function appInfo(bundle: string, key: string) {
  return run(['/usr/libexec/PlistBuddy', '-c', `Print ${key}`, `${bundle}/Contents/Info.plist`]).trim();
}

type Target = { pid: number; bundle: string; bundleId: string; executable: string; helperPath?: string };

function attribute(rows: Process[], target: Target) {
  const ids = bundleIds();
  const byPid = new Map(rows.map(row => [row.pid, row]));
  const descendants = tree(rows, [target.pid]);
  const uniqueRoot = rows.filter(row => row.executable === target.executable).length === 1;
  const attributed = new Map<number, Attribution>();
  const ambiguous = [];
  // LaunchServices bundle IDs alone cannot distinguish system helpers shared by several apps.
  const { symbols, close } = dlopen('/usr/lib/libSystem.B.dylib', {
    responsibility_get_pid_responsible_for_pid: { args: ['i32'], returns: 'i32' },
  });
  try {
    for (const row of rows) {
      if (descendants.has(row.pid)) {
        attributed.set(row.pid, row.pid === target.pid ? 'root' : 'descendant');
        continue;
      }
      const id = ids.get(row.pid) ?? '';
      const bundlePath = row.executable.startsWith(`${target.bundle}/`) ||
        (target.helperPath !== undefined && row.executable.startsWith(target.helperPath));
      const bundleId = id.startsWith(`${target.bundleId}.`) ||
        (target.bundleId === 'com.cmuxterm.app' && id === 'com.cmuxterm.cua');
      if (!bundlePath && !bundleId && !row.executable.includes('.xpc/') && !id.startsWith('com.apple.WebKit.')) continue;
      const responsible = symbols.responsibility_get_pid_responsible_for_pid(row.pid);
      if (descendants.has(responsible)) attributed.set(row.pid, 'responsible-pid');
      else if (responsible > 1 && responsible !== row.pid && byPid.has(responsible)) continue;
      else if (uniqueRoot && (bundlePath || bundleId)) attributed.set(row.pid, bundlePath ? 'bundle-path' : 'bundle-id');
      else ambiguous.push({ pid: row.pid, name: basename(row.executable), responsiblePid: responsible });
    }
  } finally {
    close();
  }
  return { attributed, ambiguous };
}

function sample(target: Target) {
  const rows = processes();
  const { attributed, ambiguous } = attribute(rows, target);
  if (!rows.some(row => row.pid === target.pid && row.executable === target.executable)) {
    throw new Error(`App PID ${target.pid} no longer matches ${target.executable}`);
  }
  const text = run(['/usr/bin/footprint', '--noCategories', '-f', 'bytes', ...[...attributed.keys()].map(String)]);
  const bytesByPid = new Map<number, number>();
  let pid: number | undefined;
  for (const line of text.split('\n')) {
    const header = line.match(/^.+ \[(\d+)\]:/);
    if (header) pid = Number(header[1]);
    const bytes = line.match(/^\s*phys_footprint: (\d+) B\s*$/);
    if (!bytes) continue;
    if (pid === undefined || bytesByPid.has(pid)) throw new Error(`Unexpected footprint entry for PID ${pid}`);
    bytesByPid.set(pid, Number(bytes[1]));
  }
  const after = processes();
  const current = attribute(after, target).attributed;
  const members = [];
  const unmeasured = [];
  for (const row of rows) {
    const via = attributed.get(row.pid);
    if (!via) continue;
    if (!current.has(row.pid) || !after.some(live => sameProcess(row, live))) {
      throw new Error(`Inconclusive: PID ${row.pid} changed during footprint sampling`);
    }
    const member = { pid: row.pid, name: basename(row.executable), via };
    const bytes = bytesByPid.get(row.pid);
    if (bytes !== undefined) members.push({ ...member, bytes });
    else if (row.uid !== process.geteuid?.()) unmeasured.push({ ...member, uid: row.uid });
    else throw new Error(`Inconclusive: no footprint for PID ${row.pid} (${member.name})`);
  }
  if (current.size !== members.length + unmeasured.length || bytesByPid.size !== members.length) {
    throw new Error('Inconclusive: process membership changed during footprint sampling');
  }
  return { bytes: members.reduce((sum, member) => sum + member.bytes, 0), members, unmeasured, ambiguous };
}

async function measure(target: Target, count: number, signal?: AbortSignal) {
  const samples = [];
  for (let index = 0; index < count; index++) {
    signal?.throwIfAborted();
    samples.push(sample(target));
    if (index + 1 < count) await Bun.sleep(1000);
  }
  const totals = samples.map(row => row.bytes).sort((a, b) => a - b);
  const middle = Math.floor(totals.length / 2);
  const medianBytes = totals.length % 2 ? totals[middle] : (totals[middle - 1] + totals[middle]) / 2;
  return {
    version: appInfo(target.bundle, 'CFBundleShortVersionString'),
    status: samples.some(sample => sample.unmeasured.length > 0) ? 'lower-bound' : 'measured',
    medianBytes, minBytes: totals[0], maxBytes: totals[totals.length - 1],
    spreadBytes: totals[totals.length - 1] - totals[0], samples,
  };
}

async function main() {
  const { values } = parseArgs({ options: { scenario: { type: 'string' }, samples: { type: 'string' } } });
  const names = values.scenario?.split(',') ?? [];
  const count = Number(values.samples ?? '3');
  if (!names.length || !Number.isSafeInteger(count) || count < 1 ||
      names.some(name => name !== 'cmux' && !Object.hasOwn(stockTabs, name))) {
    throw new Error('Usage: bun resonant/scripts/footprint.ts --scenario stock-1,stock-5,stock-15,cmux [--samples N]');
  }
  const results: Record<string, Awaited<ReturnType<typeof measure>>> = {};
  for (const name of names) {
    const bundle = name === 'cmux' ? applications.cmux : applications.stock;
    const bundleId = appInfo(bundle, 'CFBundleIdentifier');
    const executable = `${bundle}/Contents/MacOS/${appInfo(bundle, 'CFBundleExecutable')}`;
    if (name === 'cmux') {
      const candidates = processes().filter(row => row.executable === executable);
      if (candidates.length !== 1 || !process.env.HOME) throw new Error('Expected one running installed cmux and a HOME');
      const helperPath = join(process.env.HOME, 'Library/Application Support/cmux/cmux-cua/helper', bundleId) + '/';
      results[name] = await measure({ pid: candidates[0].pid, bundle, bundleId, executable, helperPath }, values.samples ? count : 1);
    } else {
      const tabs = Object.entries(stockTabs).find(([scenario]) => scenario === name)?.[1];
      if (!tabs) throw new Error(`Unknown scenario ${name}`);
      results[name] = await withStockGhostty({ tabs, idleShell: true }, async (pid, signal) => {
        const settled = Bun.sleep(20_000);
        await Promise.race([settled, new Promise<void>(resolve => signal.addEventListener('abort', () => resolve(), { once: true }))]);
        return measure({ pid, bundle, bundleId, executable }, count, signal);
      });
    }
  }
  process.stdout.write(JSON.stringify(results, null, 2) + '\n');
}

if (import.meta.main) await main();
