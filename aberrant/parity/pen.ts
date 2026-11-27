import { spawn } from "bun";
import { existsSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";

/** The pen.dev MCP server that Claude Code uses; it relays `execute` calls to the open pen.dev app. */
const serverPath = join(homedir(), ".pencil/mcp/visual_studio_code/out/mcp-server-darwin-arm64");

type Response = { id?: number; result?: { content?: { type: string; text?: string }[]; isError?: boolean }; error?: { message: string } };

/** Runs one `execute` snippet in pen.dev and returns its `Print` lines. */
export async function penExecute(uri: string, input: string): Promise<string[]> {
  if (!existsSync(serverPath)) throw new Error(`pen.dev MCP server not found at ${serverPath}. Install pen.dev and open it.`);
  const server = spawn([serverPath, "--app", "visual_studio_code", "--agent", "claudeCodeCLI"], {
    stdin: "pipe", stdout: "pipe", stderr: "ignore",
  });
  const decoder = new TextDecoder();
  const reader = server.stdout.getReader();
  let buffer = "";
  async function receive(id: number): Promise<Response> {
    for (;;) {
      const newline = buffer.indexOf("\n");
      if (newline >= 0) {
        const line = buffer.slice(0, newline).trim();
        buffer = buffer.slice(newline + 1);
        if (!line) continue;
        const message: Response = JSON.parse(line);
        if (message.id === id) return message;
        continue;
      }
      const chunk = await reader.read();
      if (chunk.done) throw new Error("pen.dev MCP server exited before answering");
      buffer += decoder.decode(chunk.value, { stream: true });
    }
  }
  function send(message: object) {
    server.stdin.write(JSON.stringify({ jsonrpc: "2.0", ...message }) + "\n");
  }
  try {
    send({ id: 1, method: "initialize", params: { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "aberrant-parity", version: "1" } } });
    const init = await receive(1);
    if (init.error) throw new Error(`pen.dev MCP initialize: ${init.error.message}`);
    send({ method: "notifications/initialized" });
    send({ id: 2, method: "tools/call", params: { name: "execute", arguments: { uri, description: "Read frame specs for parity", input } } });
    const reply = await receive(2);
    const text = (reply.result?.content ?? []).map((part) => part.text ?? "").join("\n");
    if (reply.error || reply.result?.isError) throw new Error(`pen.dev execute failed: ${reply.error?.message ?? text}`);
    const marker = "## Print output";
    const start = text.indexOf(marker);
    return start < 0 ? [] : text.slice(start + marker.length).split("\n").map((line) => line.trimEnd()).filter(Boolean);
  } finally {
    server.kill();
  }
}
