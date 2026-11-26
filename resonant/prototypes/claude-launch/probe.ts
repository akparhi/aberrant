import { cpSync, existsSync, mkdirSync, mkdtempSync, writeFileSync, appendFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { resolve } from 'node:path';
import { randomBytes, randomUUID } from 'node:crypto';

const route = Bun.argv[2];
if (route !== 'direct' && route !== 'gateway') throw new Error('Usage: bun probe.ts direct|gateway [lifecycle]');
const lifecycle = Bun.argv[3] === 'lifecycle';
const scratch = resolve(import.meta.dir, '../../../.tmp');
mkdirSync(scratch, { recursive: true });
if (!existsSync(resolve(scratch, '.gitignore'))) writeFileSync(resolve(scratch, '.gitignore'), '*\n', { flag: 'wx' });
const run = mkdtempSync(resolve(scratch, `pb02-${route}-`));
const config = resolve(run, 'config');
const cwd = resolve(run, 'cwd');
mkdirSync(config);
mkdirSync(cwd);
const log = resolve(run, 'observations.jsonl');
const env = {
  ...process.env,
  CLAUDE_CONFIG_DIR: config,
  CLAUDE_CODE_ENABLE_TODO_TOOLS: '1',
  CLAUDE_CODE_DISABLE_CLAUDE_MDS: '1',
  CLAUDE_CODE_DISABLE_AUTO_MEMORY: '1',
  ENABLE_TOOL_SEARCH: 'false',
  PB02_DRIVER_PID: String(process.pid),
  RESONANT_TAB_ID: 'pb02-tab',
  RESONANT_TAB_TOKEN: 'pb02-fake-token',
  RESONANT_SOCKET: '/tmp/pb02-fake.sock',
  PB02_LOG: log,
  PB02_NONCE: randomBytes(8).toString('hex'),
};
for (const key of ['CLAUDECODE', 'CLAUDE_CODE_ENTRYPOINT', 'CLAUDE_CODE_SESSION_ID', 'CLAUDE_CODE_CHILD_SESSION', 'CLAUDE_CODE_SESSION_ATTENDED', 'CLAUDE_CODE_CHILD_NOTES_DIR', 'CLAUDE_PID', 'SWITCHBOARD_GATEWAY_TOKEN']) Reflect.deleteProperty(env, key);
const observer = resolve(import.meta.dir, 'observer.ts');
const mcp = resolve(run, 'mcp.json');
const settings = resolve(run, 'settings.json');
const session = randomUUID();
const shellQuote = (word: string) => "'" + word.replaceAll("'", "'\\''") + "'";
const hook = { type: 'command', command: [process.execPath, observer, 'hook'].map(shellQuote).join(' '), timeout: 5 };
writeFileSync(mcp, JSON.stringify({ mcpServers: { pb02: { command: process.execPath, args: [observer] } } }));
writeFileSync(settings, JSON.stringify({
  disableClaudeAiConnectors: true,
  hooks: { SessionStart: [{ hooks: [hook] }], PostToolUse: [{ matcher: 'TodoWrite|mcp__pb02__ping', hooks: [hook] }] },
}));
writeFileSync(resolve(config, '.claude.json'), JSON.stringify({
  hasCompletedOnboarding: true, theme: 'dark', projects: { [cwd]: { hasTrustDialogAccepted: true } },
}));
if (route === 'gateway') {
  const installed: unknown = await Bun.file(resolve(homedir(), '.claude/plugins/installed_plugins.json')).json();
  if (typeof installed !== 'object' || installed === null || !('plugins' in installed) ||
    typeof installed.plugins !== 'object' || installed.plugins === null || !('switchboard@akparhi' in installed.plugins)) {
    throw new Error('Switchboard must already be installed at user scope');
  }
  const entries: unknown = installed.plugins['switchboard@akparhi'];
  const entry: unknown = Array.isArray(entries) ? entries.find((item) => item?.scope === 'user') : undefined;
  if (typeof entry !== 'object' || entry === null || !('installPath' in entry) || typeof entry.installPath !== 'string') {
    throw new Error('Switchboard user plugin has no install path');
  }
  const known: unknown = await Bun.file(resolve(homedir(), '.claude/plugins/known_marketplaces.json')).json();
  const market = typeof known === 'object' && known !== null && 'akparhi' in known ? known.akparhi : null;
  if (typeof market !== 'object' || market === null || !('installLocation' in market) || typeof market.installLocation !== 'string') {
    throw new Error('Switchboard marketplace has no install location');
  }
  const installPath = resolve(config, 'plugins/cache/akparhi/switchboard', 'probe-copy');
  const installLocation = resolve(config, 'plugins/marketplaces/akparhi');
  cpSync(entry.installPath, installPath, { recursive: true, verbatimSymlinks: true });
  mkdirSync(resolve(installLocation, '.claude-plugin'), { recursive: true });
  cpSync(resolve(market.installLocation, '.claude-plugin/marketplace.json'), resolve(installLocation, '.claude-plugin/marketplace.json'));
  for (const component of ['.claude-plugin', 'skills', 'hooks']) {
    cpSync(resolve(installPath, component), resolve(installLocation, 'plugins/switchboard', component), { recursive: true });
  }
  writeFileSync(resolve(config, 'plugins/known_marketplaces.json'), JSON.stringify({ akparhi: { ...market, source: { source: 'directory', path: installLocation }, installLocation } }));
  writeFileSync(resolve(config, 'plugins/installed_plugins.json'), JSON.stringify({
    ...installed, plugins: { 'switchboard@akparhi': [{ ...entry, installPath }] },
  }));
  writeFileSync(resolve(config, 'settings.json'), JSON.stringify({ enabledPlugins: {
    'switchboard@akparhi': true,
    'cc-plugin-agents-md@builtin': false,
    'cc-plugin-plugin-authoring@builtin': false,
    'cc-plugin-privacy@builtin': false,
  } }));
}

const flags = ['switchboard', '--model', 'haiku', '--settings', settings, '--strict-mcp-config', '--mcp-config', mcp,
  '--system-prompt', 'You are participating in a synthetic command-line probe. Answer briefly.',
  '--tools', 'TodoWrite', '--allowedTools', 'TodoWrite', 'mcp__pb02__ping'];
console.log(JSON.stringify({ run, session, expectedHandshake: env.PB02_NONCE }));

const print = async (name: string, sessionFlags: string[], prompt: string) => {
  const child = Bun.spawn([...flags, '-p', '--output-format', 'json', ...sessionFlags, '--', prompt], {
    cwd, env, stdin: 'ignore', stdout: Bun.file(resolve(run, `${name}.json`)), stderr: Bun.file(resolve(run, `${name}.stderr.log`)),
  });
  const timer = setTimeout(() => child.kill(), 30_000);
  try {
    const code = await child.exited;
    if (code !== 0) throw new Error(`${name} exited ${code}; see ${run}`);
  } finally {
    clearTimeout(timer);
  }
};

if (lifecycle) {
  const screenFile = resolve(run, 'screen.log');
  let screen = '';
  const terminal = new Bun.Terminal({ cols: 110, rows: 30, data(_terminal, bytes) {
    appendFileSync(screenFile, bytes);
    screen += Buffer.from(bytes).toString().replace(/\x1b\[[0-?]*[ -/]*[@-~]/g, '');
  } });
  const child = Bun.spawn(['/usr/bin/script', '-q', '/dev/null', ...flags, '--session-id', session], { cwd, env, terminal });
  const enter = async (text: string) => {
    appendFileSync(log, JSON.stringify({ kind: 'input', text }) + '\n');
    screen = '';
    terminal.write(text);
    await Bun.sleep(250);
    terminal.write('\r');
  };
  const waitFor = async (pattern: RegExp, ms: number) => {
    const until = Date.now() + ms;
    while (!pattern.test(screen) && child.exitCode === null && Date.now() < until) await Bun.sleep(50);
    if (!pattern.test(screen)) throw new Error(`No terminal output matching ${pattern}; see ${screenFile}`);
  };
  try {
    await waitFor(/❯/, 15_000);
    await enter('Reply with the uppercase version of banana.');
    await waitFor(/BANANA/, 15_000);
    await enter('/compact');
    await waitFor(/compacted/i, 20_000);
    await enter('/clear');
    await waitFor(/Claude\s*Code/, 10_000);
    await enter('/exit');
    const exitTimer = setTimeout(() => child.kill(), 3_000);
    try { await child.exited; } finally { clearTimeout(exitTimer); }
  } finally {
    if (child.exitCode === null) child.kill();
    await child.exited;
    terminal.close();
  }
  await print('resume', ['--resume', session], 'Reply OK.');
  await print('fork', ['--resume', session, '--fork-session'], 'Reply OK.');
} else {
  await print('result', ['--session-id', session], 'Call TodoWrite once with one completed item named PB02 probe, then call the PB02 ping tool. Reply with only the PB02 handshake code from the server instructions.');
}
