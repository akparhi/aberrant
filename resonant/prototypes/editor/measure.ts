import { mkdir, stat } from 'node:fs/promises';
import { dirname, join, resolve } from 'node:path';

const root = resolve(import.meta.dir, '../../..');
const scratch = join(root, '.tmp', 'editor-bakeoff');
const developer = process.env.DEVELOPER_DIR ?? '/Applications/Xcode.app/Contents/Developer';
const variants = [
  { name: 'codeedit', package: 'codeedit', product: 'CodeEditProbe' },
  { name: 'textkit', package: 'textkit', product: 'TextKitProbe' },
  { name: 'plain', package: 'textkit', product: 'TextKitProbe', plain: true },
  { name: 'empty', package: 'ProbeSupport', product: 'EmptyProbe' },
];

function run(cmd: string[], env = process.env) {
  const child = Bun.spawnSync(cmd, { env, stderr: 'pipe' });
  if (!child.success) throw Error(`${cmd.join(' ')}: ${child.stderr.toString()}\n${child.stdout.toString()}`);
  return child.stdout.toString().trim();
}

const args = process.argv.slice(2);
const requested = args.filter(arg => variants.some(v => v.name === arg));
const rounds = Number(args.find(a => a.startsWith('--rounds='))?.split('=')[1] ?? 5);
const dryRun = args.includes('--smoke');
const noBuild = args.includes('--no-build');
if (!Number.isInteger(rounds) || rounds < 1) throw Error('Invalid round count');
await mkdir(scratch, { recursive: true });

const selected = variants.filter(v => requested.length ? requested.includes(v.name) || v.name === 'empty' : true);
const builds = new Map<string, string>();
for (const variant of selected) {
  if (builds.has(variant.package)) continue;
  const override = process.env[`EDITOR_BUILD_${variant.package.toUpperCase()}`];
  const build = override ?? join(scratch, variant.package);
  const swift = ['swift', 'build', '--package-path', join(import.meta.dir, variant.package), '--scratch-path', build, '-c', 'release'];
  const env = { ...process.env, DEVELOPER_DIR: developer };
  if (!noBuild) run(swift, variant.name === "codeedit" ? { ...env, DISABLE_SWIFTLINT: "1" } : env);
  builds.set(variant.package, run([...swift, '--show-bin-path'], env));
}

const emptyBin = join(builds.get('ProbeSupport') ?? '', 'EmptyProbe');
const baselineSize = (await stat(emptyBin)).size;
const executable = (v: typeof variants[number]) => join(builds.get(v.package) ?? '', v.product);
for (const v of selected) {
  const bytes = (await stat(executable(v))).size;
  console.log(`BINARY ${v.name} ${bytes} added=${bytes - baselineSize}`);
}

async function withApp<T>(v: typeof variants[number], body: (app: { pid: number; send: (command: string, expected: string) => Promise<string> }) => Promise<T>) {
  const binary = executable(v);
  const child = Bun.spawn([binary, '--bench', ...(v.plain ? ['--plain'] : [])], {
    cwd: dirname(binary), stdin: 'pipe', stdout: 'pipe', stderr: 'inherit',
  });
  const stop = () => child.kill('SIGKILL');
  const timeout = setTimeout(stop, 90_000);
  process.once('SIGINT', stop);
  process.once('SIGTERM', stop);
  const reader = child.stdout.getReader();
  const decoder = new TextDecoder();
  let buffer = '';
  async function receive(expected: string): Promise<string> {
    while (true) {
      const newline = buffer.indexOf('\n');
      if (newline >= 0) {
        const line = buffer.slice(0, newline).trimEnd();
        buffer = buffer.slice(newline + 1);
        if (!line.startsWith('PROBE ')) continue;
        const response = line.slice(6);
        if (response !== expected && !response.startsWith(`${expected} `)) throw Error(`${v.name}: wanted ${expected}, got ${response}`);
        return response;
      }
      const read = await reader.read();
      if (read.done) throw Error(`${v.name} exited while waiting for ${expected}`);
      buffer += decoder.decode(read.value, { stream: true });
    }
  }
  try {
    await receive('READY');
    return await body({ pid: child.pid, send: async (command, expected) => {
      child.stdin.write(`${command}\n`);
      await child.stdin.flush();
      return receive(expected);
    } });
  } finally {
    clearTimeout(timeout);
    process.removeListener('SIGINT', stop);
    process.removeListener('SIGTERM', stop);
    child.kill();
    const force = setTimeout(stop, 2_000);
    await child.exited;
    clearTimeout(force);
  }
}

function footprint(pid: number) {
  const raw = run(['/usr/bin/footprint', '--noCategories', '-f', 'bytes', String(pid)]);
  const match = raw.match(/phys_footprint:\s+(\d+) B/);
  const bytes = Number(match?.[1]);
  if (!Number.isSafeInteger(bytes) || bytes <= 0) throw Error(`No footprint for ${pid}: ${raw}`);
  return bytes;
}

function fixture(lines: number, index: number) {
  return Array.from({ length: lines }, (_, i) => `let value${i} = "editor sample ${index}" // line ${i + 1}`).join('\n');
}

if (args.includes('--grammars')) {
  const textkit = selected.find(v => v.name === 'textkit');
  if (!textkit) throw Error('--grammars needs textkit');
  const examples = {
    swift: 'let x = "sample"', zig: 'const x = "sample";', ts: 'interface Item { value: string }',
    tsx: 'interface Item { value: string }; const x = <p>hello</p>;', js: 'const x = "sample";',
    json: '{"x": 123}', md: '# Sample heading', yaml: 'x: 123', sh: 'echo "sample"',
    py: 'x = "sample"', go: 'package sample\nvar x = "sample"', rs: 'let x = "sample";',
  };
  await withApp(textkit, async ({ send }) => {
    for (const [extension, source] of Object.entries(examples)) {
      const file = join(scratch, `grammar.${extension}`);
      await Bun.write(file, `${source}\n`);
      await send(`open\t${file}`, 'OPEN 1');
      const status = await send('status', 'STATUS');
      if (!/^STATUS TextKit2:[1-9]\d*$/.test(status)) throw Error(`${extension}: ${status}`);
      console.log(`GRAMMAR ${extension} ${status}`);
      await send('release', 'RELEASE 0');
    }
  });
  process.exit(0);
}

const scenarios = dryRun ? [2_000] : [200, 2_000, 20_000];
for (const lines of scenarios) {
  for (let i = 1; i <= (lines === 2_000 ? 10 : 1); i++) {
    await Bun.write(join(scratch, `${lines}-${i}.swift`), fixture(lines, i));
  }
}

for (let round = 1; round <= (dryRun ? 1 : rounds); round++) {
  const candidates = selected.filter(v => v.name !== 'empty');
  if (round % 2 === 0) candidates.reverse();
  for (const lines of scenarios) {
    for (const variant of candidates) {
      await withApp(variant, async ({ pid, send }) => {
        const file = (index: number) => join(scratch, `${lines}-${index}.swift`);
        await Bun.sleep(300);
        const base = footprint(pid);
        await send(`open\t${file(1)}`, 'OPEN 1');
        const cold = lines === 2_000 ? Number((await send('key', 'KEY')).split(' ')[1]) : null;
        await Bun.sleep(400);
        if (round === 1 && lines === 2_000) await send(`shot\t${join(scratch, variant.name + ".png")}`, "SHOT");
        const textStatus = await send('status', 'STATUS');

        if (variant.name === 'textkit' && !/^STATUS TextKit2:[1-9]\d*$/.test(textStatus)) throw Error(textStatus);
        if (variant.name === 'plain' && textStatus !== 'STATUS TextKit2:plain') throw Error(textStatus);
        const one = footprint(pid);
        const warm: number[] = [];
        let three: number | null = null;
        let nine: number | null = null;
        let ten: number | null = null;
        if (lines === 2_000) {
          for (let index = 0; index < 30; index++) {
            warm.push(Number((await send('key', 'KEY')).split(' ')[1]));
            await Bun.sleep(16);
          }
          for (let index = 2; index <= 10; index++) {
            await send(`open\t${file(index)}`, `OPEN ${index}`);
            if ([3, 9, 10].includes(index)) {
              await Bun.sleep(400);
              const amount = footprint(pid);
              if (index === 3) three = amount;
              if (index === 9) nine = amount;
              if (index === 10) ten = amount;
            }
          }
        }
        await send('release', 'RELEASE 0');
        await Bun.sleep(dryRun ? 300 : lines === 2_000 ? 10_000 : 1_000);
        const released = footprint(pid);
        console.log(JSON.stringify({ variant: variant.name, round, lines, base, one, three, nine, ten, released, cold, warm, textStatus }));
      });
    }
  }
}
