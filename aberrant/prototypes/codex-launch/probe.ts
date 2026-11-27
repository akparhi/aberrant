import { appendFileSync, copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';

const scratch = join(import.meta.dir, '../../../.tmp');
const root = mkdtempSync(join(scratch, 'pb03-'));
const codexHome = join(root, 'codex');
const capture = join(root, 'children.jsonl');
const child = join(import.meta.dir, 'child.ts');
const bun = process.execPath;
const quoteShell = (value: string) => `'${value.replaceAll("'", "'\\''")}'`;
const expectedEnv = {
  ABERRANT_TAB_ID: 'pb03-tab-a',
  ABERRANT_TAB_TOKEN: 'pb03-fake-token',
  ABERRANT_SOCKET: '/tmp/pb03-fake.sock',
};
const sessionStart = [bun, child, 'session-start', capture].map(quoteShell).join(' ');
const model = process.env.PB03_MODEL ?? 'gpt-5.6-luna';
const forwardEnv = ['-c', `mcp_servers.pb03.env_vars=${JSON.stringify(Object.keys(expectedEnv))}`];
const flags = [
  '-c', `mcp_servers.pb03.command=${JSON.stringify(bun)}`,
  '-c', `mcp_servers.pb03.args=${JSON.stringify([child, 'mcp', capture])}`,
  '-c', 'mcp_servers.pb03.required=true',
  '-c', `notify=${JSON.stringify([bun, child, 'notify', capture, 'sentinel'])}`,
  '-c', `hooks.SessionStart=[{ hooks = [{ type = "command", command = ${JSON.stringify(sessionStart)} }] }]`,
];

mkdirSync(codexHome, { mode: 0o700 });
console.log(root);
try {
  const auth = join(homedir(), '.codex/auth.json');
  if (existsSync(auth)) copyFileSync(auth, join(codexHome, 'auth.json'));
  if (Bun.argv.includes('--tui')) {
    const output = join(root, 'tui.log');
    const tty = new Bun.Terminal({ cols: 100, rows: 28, data: (_, bytes) => appendFileSync(output, bytes) });
    const tui = Bun.spawn([
      'codex', '--no-daemon', '-C', '/private/tmp', '-a', 'never', '-s', 'read-only',
      '--dangerously-bypass-hook-trust', ...flags, ...forwardEnv,
      '-m', model, '-c', 'model_reasoning_effort="low"', 'Reply OK without tools.',
    ], { terminal: tty, env: { ...process.env, ...expectedEnv, ABERRANT_TAB_ID: 'pb03-tab-tui',
      CODEX_HOME: codexHome, TERM: 'xterm-256color' } });
    let observed = false;
    const exitAfterNotify = setInterval(() => {
      if (!observed && existsSync(capture) && readFileSync(capture, 'utf8').includes('"mode":"notify"')) {
        observed = true;
        tty.write('\x03');
      }
    }, 200);
    const limit = setTimeout(() => tui.kill('SIGKILL'), 45_000);
    try {
      const status = await tui.exited;
      if (!observed || status !== 0) throw new Error(`TUI exit ${status}; notify observed: ${observed}; see ${output}`);
    } finally {
      clearInterval(exitAfterNotify);
      clearTimeout(limit);
      tty.close();
    }
  } else {
    const run = (label: string, prompt: string, { thread, forward = false }:
      { thread?: string; forward?: boolean } = {}) => {
      const out = join(root, `${label}.out.jsonl`);
      const err = join(root, `${label}.err`);
      const args = [
        '-C', '/private/tmp', '-a', 'never', '-s', 'read-only', '--disable', 'daemon_auto_start',
        ...(label === 'a' ? ['-c', 'tools.update_plan.enabled=true'] : []),
        ...flags,
        ...(forward ? ['-c', `mcp_servers.pb03.env_vars=${JSON.stringify(Object.keys(expectedEnv))}`] : []),
        'exec', ...(thread ? ['resume', thread] : []),
        '--ignore-user-config', '--ignore-rules', '--skip-git-repo-check',
        '--dangerously-bypass-hook-trust', '--json',
        '-m', process.env.PB03_MODEL ?? 'gpt-5.6-luna', '-c', 'model_reasoning_effort="low"', prompt,
      ];
      const result = Bun.spawnSync(['codex', ...args], {
        env: { ...process.env, ...expectedEnv, ABERRANT_TAB_ID: `pb03-tab-${label}`, CODEX_HOME: codexHome },
        stdin: 'ignore', timeout: 55_000, killSignal: 'SIGTERM',
      });
      return Promise.all([Bun.write(out, result.stdout), Bun.write(err, result.stderr)]).then(() => {
        if (result.exitCode !== 0) throw new Error(`${label}: exit ${result.exitCode}; see ${err} and ${out}`);
        const event = result.stdout.toString().trim().split('\n').map((line) => JSON.parse(line))
          .find((record) => record.type === 'thread.started');
        if (typeof event?.thread_id !== 'string') throw new Error(`${label}: no thread.started`);
        console.log(`${label} ${event.thread_id}`);
        return event.thread_id;
      });
    };
    const thread = await run('a', 'Do not use shell or files. Call update_plan twice: first with steps One (in_progress), Two (pending); then with One (completed), Two (in_progress). Reply OK.');
    await run('b', 'Do not use shell or files. Use the MCP proof now. Then reply OK.', { forward: true });
    await run('r', 'Reply OK without tools.', { thread, forward: true });
  }

} finally {
  rmSync(join(codexHome, 'auth.json'), { force: true });
}
