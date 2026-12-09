// Checks the MCP script against a stub of Aethera's bridge: `node --test scripts/mcp/`.
// It speaks to the owner's real account in use, so what is checked here is what would hurt there: the token goes with
// every call, a dump is complete and resumable, file names stay inside the dump, and failures say what to do.
import { spawn } from 'node:child_process';
import { mkdirSync, mkdtempSync, readFileSync, writeFileSync, existsSync } from 'node:fs';
import { createServer } from 'node:http';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after, before, test } from 'node:test';
import assert from 'node:assert/strict';

const SCRIPT = new URL('./aethera-telegram.mjs', import.meta.url).pathname;
const TOKEN = 'test-token';
const home = mkdtempSync(join(tmpdir(), 'aethera-mcp-'));
const calls = [];
let server;

const history = {
  chatId: -1001, topicId: 7, chat: 'Group', topic: 'Leads', count: 3,
  messages: [
    { id: 1, date: '2026-12-01T10:00:00Z', from: 'A', type: 'messageText', text: 'hi', media: null },
    { id: 2, date: '2026-12-01T10:01:00Z', from: 'B', type: 'messageVoiceNote', text: '',
      media: { kind: 'voice', fileId: 11, duration: 3, size: 4, ext: '.ogg' } },
    { id: 3, date: '2026-12-01T10:02:00Z', from: 'C', type: 'messageDocument', text: '',
      media: { kind: 'document', fileId: 12, size: 4, name: 'x', ext: '/../../evil' } },
  ],
};

before(async () => {
  const source = join(home, 'tdlib-file');
  writeFileSync(source, 'data');
  server = createServer((req, res) => {
    let body = '';
    req.on('data', (c) => { body += c; });
    req.on('end', () => {
      calls.push({ path: req.url, auth: req.headers.authorization, body: JSON.parse(body || '{}') });
      const send = (status, json) => { res.writeHead(status, { 'Content-Type': 'application/json' }); res.end(JSON.stringify(json)); };
      if (req.headers.authorization !== `Bearer ${TOKEN}`) return send(401, { error: 'unauthorized' });
      if (req.url === '/topics') return send(200, [{ id: 7, name: 'Leads', lastDate: '2026-12-09T08:00:00Z', unread: 2 }]);
      if (req.url === '/history') return send(200, history);
      if (req.url === '/download') return send(200, { path: source, size: 4 });
      if (req.url === '/send') return send(400, { error: 'Telegram didn\'t send it: CHAT_WRITE_FORBIDDEN' });
      return send(404, { error: 'no such route' });
    });
  });
  await new Promise((done) => server.listen(0, '127.0.0.1', done));
  const dir = join(home, 'Library/Application Support/Aethera');
  mkdirSync(dir, { recursive: true });
  writeFileSync(join(dir, 'telegram-bridge.json'), JSON.stringify({ port: server.address().port, token: TOKEN }));
});

after(() => server.close());

/** Runs the MCP script with `messages` on stdin and returns its answers by id. */
function mcp(messages, env = {}) {
  return new Promise((done) => {
    const child = spawn(process.execPath, [SCRIPT], { env: { ...process.env, HOME: home, ...env } });
    let out = '';
    child.stdout.on('data', (c) => { out += c; });
    child.on('close', () => done(Object.fromEntries(out.trim().split('\n').filter(Boolean).map((l) => JSON.parse(l)).map((m) => [m.id, m]))));
    child.stdin.end(messages.map((m) => JSON.stringify(m)).join('\n') + '\n');
  });
}

const callTool = (id, name, args) => ({ jsonrpc: '2.0', id, method: 'tools/call', params: { name, arguments: args } });

test('handshake: the client\'s protocol version is echoed and all six tools are listed', async () => {
  const r = await mcp([
    { jsonrpc: '2.0', id: 1, method: 'initialize', params: { protocolVersion: '2025-06-18', capabilities: {} } },
    { jsonrpc: '2.0', method: 'notifications/initialized' },
    { jsonrpc: '2.0', id: 2, method: 'tools/list' },
    { jsonrpc: '2.0', id: 3, method: 'nope' },
  ]);
  assert.equal(r[1].result.protocolVersion, '2025-06-18');
  assert.deepEqual(r[2].result.tools.map((t) => t.name),
    ['tg_chats', 'tg_topics', 'tg_dump', 'tg_transcribe', 'tg_send', 'tg_send_file']);
  // The send tools must tell Claude to ask the owner first — it is the only confirmation there is.
  for (const t of r[2].result.tools.filter((x) => x.name.startsWith('tg_send'))) assert.match(t.description, /explicit yes/);
  assert.equal(r[3].error.code, -32601);
});

test('every call carries the token, and topics come back one per line', async () => {
  calls.length = 0;
  const r = await mcp([callTool(1, 'tg_topics', { chat_id: -1001 })]);
  assert.equal(r[1].result.content[0].text, '7\tLeads\t2026-12-09T08:00:00Z\tunread 2');
  assert.equal(calls[0].auth, `Bearer ${TOKEN}`);
  assert.deepEqual(calls[0].body, { chatId: -1001 });
});

test('a dump saves messages.json and media, keeps file names inside its folder, and a re-run downloads nothing again', async () => {
  const out = join(home, 'dump');
  calls.length = 0;
  const r = await mcp([callTool(1, 'tg_dump', { chat_id: -1001, topic_id: 7, out_dir: out, since: '2026-12-01' })]);
  assert.match(r[1].result.content[0].text, /3 messages/);
  const saved = JSON.parse(readFileSync(join(out, 'messages.json'), 'utf8'));
  assert.equal(saved.messages[1].media.path, 'media/2.ogg');
  assert.equal(saved.messages[2].media.path, 'media/3.bin');  // a hostile extension became .bin
  assert.ok(existsSync(join(out, 'media/2.ogg')));
  // "since" is the owner's local midnight, sent as unix seconds.
  assert.equal(calls[0].body.since, Math.floor(new Date('2026-12-01T00:00:00').getTime() / 1000));

  calls.length = 0;
  const again = await mcp([callTool(1, 'tg_dump', { chat_id: -1001, topic_id: 7, out_dir: out })]);
  assert.match(again[1].result.content[0].text, /0 downloaded, 2 already there/);
  assert.equal(calls.filter((c) => c.path === '/download').length, 0);
});

test('topic 0 means no topic, as tg.mjs callers pass it', async () => {
  calls.length = 0;
  await mcp([callTool(1, 'tg_send', { chat_id: -1001, topic_id: 0, text: 'x' })]);
  assert.equal(calls[0].body.topicId, undefined);
});

test('a refused send comes back as an error with Telegram\'s reason', async () => {
  const r = await mcp([callTool(1, 'tg_send', { chat_id: -1001, topic_id: 7, text: 'test' })]);
  assert.equal(r[1].result.isError, true);
  assert.match(r[1].result.content[0].text, /CHAT_WRITE_FORBIDDEN/);
});

test('with Aethera not running the error says how to turn the bridge on', async () => {
  const empty = mkdtempSync(join(tmpdir(), 'aethera-mcp-empty-'));
  const r = await mcp([callTool(1, 'tg_chats', {})], { HOME: empty });
  assert.equal(r[1].result.isError, true);
  assert.match(r[1].result.content[0].text, /telegram\.bridge\.enabled/);
});

test('a relative file path is refused before anything is sent', async () => {
  calls.length = 0;
  const r = await mcp([callTool(1, 'tg_send_file', { chat_id: -1001, path: 'notes.txt' })]);
  assert.equal(r[1].result.isError, true);
  assert.equal(calls.length, 0);
});
