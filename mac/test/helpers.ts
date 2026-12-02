/**
 * API test helpers: start the library server (target/debug/crunch-server) on a throwaway
 * library, and make requests to it the way the canvas does.
 */
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import readline from 'node:readline';

const BIN = path.resolve(import.meta.dirname, '../target/debug/crunch-server');

export async function startServer() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'crunch-rs-test-'));
  const child = spawn(BIN, ['--data', dir, '--port', '0'], { stdio: ['ignore', 'pipe', 'inherit'] });
  const port = await new Promise<number>((resolve, reject) => {
    const rl = readline.createInterface({ input: child.stdout! });
    rl.on('line', (l) => {
      const m = /^listening (\d+)$/.exec(l);
      if (m) resolve(Number(m[1]));
    });
    child.once('exit', (code) => reject(new Error(`crunch-server exited (${code})`)));
  });
  const base = `http://localhost:${port}`;

  async function call(method: string, url: string, body?: unknown, headers: Record<string, string> = {}) {
    const isBuf = body instanceof Uint8Array;
    const res = await fetch(base + url, {
      method,
      headers: {
        'X-Crunch': '1',
        ...(body === undefined ? {} : { 'Content-Type': isBuf ? 'application/octet-stream' : 'application/json' }),
        ...headers,
      },
      body: body === undefined ? undefined : isBuf ? new Blob([body as Uint8Array<ArrayBuffer>]) : JSON.stringify(body),
    });
    const type = res.headers.get('content-type') ?? '';
    const data = type.includes('json') ? await res.json() : Buffer.from(await res.arrayBuffer());
    return { status: res.status, data, headers: res.headers };
  }

  const store = { dataDir: dir, imagesDir: path.join(dir, 'images'), backupsDir: path.join(dir, 'backups') };
  return {
    dir,
    store,
    base,
    call,
    async stop() {
      child.kill('SIGINT');
      await new Promise((r) => child.once('exit', r));
      fs.rmSync(dir, { recursive: true, force: true });
    },
  };
}

/** A valid 1×1 PNG (optionally made unique so it is not deduplicated). */
export function png(seed = 0): Buffer {
  const base = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==', 'base64');
  return seed ? Buffer.concat([base, Buffer.from(`seed${seed}`)]) : base;
}
export type Server = Awaited<ReturnType<typeof startServer>>;
