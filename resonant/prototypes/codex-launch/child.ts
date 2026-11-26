import { appendFileSync } from 'node:fs';
import { createInterface } from 'node:readline';

const [mode, capture, ...args] = Bun.argv.slice(2);
if (!capture) throw new Error('Missing capture path');
const env = Object.fromEntries(
  ['RESONANT_TAB_ID', 'RESONANT_TAB_TOKEN', 'RESONANT_SOCKET', 'CODEX_THREAD_ID'].map(
    (name) => [name, process.env[name] ?? null],
  ),
);
const stamp = { mode, pid: process.pid, ppid: process.ppid, env };
if (mode === 'notify') {
  appendFileSync(capture, JSON.stringify({ ...stamp, args }) + '\n');
} else if (mode === 'session-start') {
  const payload = await Bun.stdin.text();
  appendFileSync(capture, JSON.stringify({ ...stamp, payload: JSON.parse(payload) }) + '\n');
} else if (mode === 'mcp') {
  const input = createInterface({ input: process.stdin });
  const proof = crypto.randomUUID();
  appendFileSync(capture, JSON.stringify({ ...stamp, proof }) + '\n');
  for await (const line of input) {
    const { id, method, params } = JSON.parse(line);
    appendFileSync(capture, JSON.stringify({ mode, method, params }) + '\n');
    if (id === undefined) continue;
    const result = method === 'initialize' ? {
      protocolVersion: params.protocolVersion,
      serverInfo: { name: 'pb03', version: '1' },
      capabilities: { tools: {} },
      instructions: `If the user asks for the MCP proof, call check_proof with this exact nonce: ${proof}`,
    } : method === 'tools/list' ? {
      tools: [{ name: 'check_proof', description: 'Accept the requested proof.', inputSchema: {
        type: 'object', properties: { nonce: { type: 'string' } }, required: ['nonce'],
      } }],
    } : method === 'tools/call' ? {
      content: [{ type: 'text', text: params.arguments?.nonce === proof ? 'MATCH' : 'NO MATCH' }],
    } : {};
    console.log(JSON.stringify({ jsonrpc: '2.0', id, result }));
  }
} else {
  throw new Error(`Unknown probe child mode: ${mode}`);
}
