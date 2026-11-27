import { appendFileSync } from 'node:fs';
import { createInterface } from 'node:readline';

const { PB02_LOG, PB02_NONCE } = process.env;
if (!PB02_LOG || !PB02_NONCE) throw new Error('Run via probe.ts');

const env = Object.fromEntries(['ABERRANT_TAB_ID', 'ABERRANT_TAB_TOKEN', 'ABERRANT_SOCKET', 'CLAUDE_CODE_ENABLE_TODO_TOOLS'].map(
  (key) => [key, process.env[key] ?? null],
));

if (Bun.argv[2] === 'hook') {
  const payload: unknown = await Bun.stdin.json();
  const ancestry = [];
  for (let pid = process.pid; pid > 1;) {
    const ps = Bun.spawnSync(['ps', '-p', String(pid), '-o', 'ppid=', '-o', 'tty=', '-o', 'lstart=', '-o', 'command=']);
    const match = ps.stdout.toString().trim().match(/^(\d+)\s+(\S+)\s+(.{24})\s+(.*)$/);
    if (!match) break;
    const [, parent, tty, started, command] = match;
    ancestry.push({ pid, tty, started, executable: command.split(' ')[0], viaLauncher: command.includes('/src/launcher.ts ') });
    if (String(pid) === process.env.PB02_DRIVER_PID) break;
    pid = Number(parent);
  }
  const hasControllingTty = Bun.spawnSync(['/bin/sh', '-c', ': </dev/tty'], { stderr: 'ignore' }).exitCode === 0;
  appendFileSync(PB02_LOG, JSON.stringify({ kind: 'hook', env, hasControllingTty, ancestry, payload }) + '\n');
} else {
  appendFileSync(PB02_LOG, JSON.stringify({ kind: 'mcp-child', env, pid: process.pid }) + '\n');
  for await (const line of createInterface({ input: process.stdin })) {
    const request: unknown = JSON.parse(line);
    if (typeof request !== 'object' || request === null || !('id' in request) || !('method' in request)) continue;
    const { method, id } = request;
    appendFileSync(PB02_LOG, JSON.stringify({ kind: 'mcp-request', method }) + '\n');
    const result = method === 'initialize' ? {
      protocolVersion: '2024-11-05', capabilities: { tools: {} },
      serverInfo: { name: 'pb02', version: '1.0.0' },
      instructions: `The PB02 handshake code is ${PB02_NONCE}. When asked for the PB02 handshake code, return that exact code.`,
    } : method === 'tools/list' ? {
      tools: [{ name: 'ping', description: 'Return pong.', inputSchema: { type: 'object', properties: {} } }],
    } : method === 'tools/call' ? { content: [{ type: 'text', text: 'pong' }] } : {};
    process.stdout.write(JSON.stringify({ jsonrpc: '2.0', id, result }) + '\n');
  }
}
