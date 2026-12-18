import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { startServer, png, type Server } from './helpers.ts';

let s: Server;
let project: string;

before(async () => {
  s = await startServer();
  const { data } = await s.call('POST', '/api/projects', { name: 'Inspiration' });
  project = data.id;
});
after(() => s.stop());

const text = (id: string, extra: Record<string, unknown> = {}) => ({
  id,
  projectId: project,
  kind: 'text',
  text: 'hello',
  fontSize: 24,
  x: 0,
  y: 0,
  w: 100,
  h: 30,
  z: 1,
  ...extra,
});

test('a fresh library has only the board made here', async () => {
  const fresh = await startServer();
  try {
    const empty = await fresh.call('GET', '/api/projects');
    assert.equal(empty.status, 200);
    assert.deepEqual(empty.data, []);
  } finally {
    await fresh.stop();
  }
  const { data } = await s.call('GET', '/api/projects');
  assert.equal(data.length, 1);
  assert.equal(data[0].name, 'Inspiration');
});

test('writes without the app header or from another site are refused', async () => {
  const r1 = await fetch(s.base + '/api/items', {
    method: 'PUT',
    headers: { 'Content-Type': 'application/json' },
    body: '[]',
  });
  assert.equal(r1.status, 403);
  const r2 = await s.call('PUT', '/api/items', [], {
    Origin: 'https://evil.example',
  });
  assert.equal(r2.status, 403);
  const r3 = await s.call('PUT', '/api/items', [], {
    'Sec-Fetch-Site': 'cross-site',
  });
  assert.equal(r3.status, 403);
});

test('requests for another host name are refused (DNS rebinding)', async () => {
  // fetch() won't let a Host header be overridden, so use a raw request.
  const url = new URL(s.base);
  const status = await new Promise<number>((resolve, reject) => {
    http
      .get(
        {
          host: '127.0.0.1',
          port: url.port,
          path: '/api/projects',
          headers: { Host: 'evil.example' },
        },
        (res) => {
          res.resume();
          resolve(res.statusCode ?? 0);
        },
      )
      .on('error', reject);
  });
  assert.equal(status, 403);
});

test('security headers are set', async () => {
  const r = await s.call('GET', '/api/projects');
  assert.equal(r.headers.get('x-frame-options'), 'DENY');
  assert.equal(r.headers.get('x-content-type-options'), 'nosniff');
  assert.match(r.headers.get('content-security-policy') ?? '', /frame-ancestors 'none'/);
});

test('invalid numbers and ids are rejected without changing anything', async () => {
  assert.equal((await s.call('PUT', '/api/items', [text('bad1', { fontSize: -5 })])).status, 400);
  assert.equal((await s.call('PUT', '/api/items', [text('bad2', { w: 0 })])).status, 400);
  assert.equal((await s.call('PUT', '/api/items', [text('../x')])).status, 400);
  assert.equal(
    (
      await s.call('PATCH', `/api/projects/${project}`, {
        view: { x: 0, y: 0, zoom: 0 },
      })
    ).status,
    400,
  );
  // A batch with one bad item leaves nothing behind.
  assert.equal((await s.call('PUT', '/api/items', [text('ok1'), text('bad3', { x: 'nope' })])).status, 400);
  const items = (await s.call('GET', `/api/projects/${project}/items`)).data;
  assert.ok(!items.some((i: { id: string }) => i.id === 'ok1'));
});

test('malformed JSON gets a 400', async () => {
  const r = await fetch(s.base + '/api/items', {
    method: 'PUT',
    headers: { 'X-Crunch': '1', 'Content-Type': 'application/json' },
    body: '{bad',
  });
  assert.equal(r.status, 400);
});

test('a layer cannot be moved onto another board by id reuse', async () => {
  assert.equal((await s.call('PUT', '/api/items', [text('own1')])).status, 200);
  const other = (await s.call('POST', '/api/projects', { name: 'Other' })).data.id;
  const r = await s.call('PUT', '/api/items', [{ ...text('own1'), projectId: other }]);
  assert.equal(r.status, 409);
});

test('deleted text goes to Recently deleted and restores with its layer properties', async () => {
  await s.call('PUT', '/api/groups', [{ id: 'grp1', projectId: project, name: 'Moodboard' }]);
  const t = text('txt1', {
    name: 'Title',
    locked: true,
    hidden: true,
    opacity: 0.5,
    groupId: 'grp1',
    fontWeight: 600,
    fontFamily: 'serif',
  });
  assert.equal((await s.call('PUT', '/api/items', [t])).status, 200);
  await s.call('DELETE', '/api/items', { ids: ['txt1'] });

  const trash = (await s.call('GET', '/api/trash')).data;
  const entry = trash.find((e: { id: string }) => e.id === 'txt1');
  assert.ok(entry, 'text is in Recently deleted');
  assert.equal(entry.kind, 'text');
  assert.equal(entry.text, 'hello');

  const r = await s.call('POST', '/api/trash/restore', {
    ids: ['txt1'],
    fallbackProjectId: project,
  });
  assert.deepEqual(r.data.restored, [{ id: 'txt1', projectId: project }]);
  const back = (await s.call('GET', `/api/projects/${project}/items`)).data.find((i: { id: string }) => i.id === 'txt1');
  assert.equal(back.name, 'Title');
  assert.equal(back.locked, true);
  assert.equal(back.hidden, true);
  assert.equal(back.opacity, 0.5);
  assert.equal(back.groupId, 'grp1');
  assert.equal(back.fontWeight, 600);
  assert.equal(back.fontFamily, 'serif');
});

test('a sticky note keeps its colour and style, through Recently deleted too', async () => {
  const note = { color: 'blue', align: 'left', valign: 'top', italic: true, underline: false };
  const put = await s.call('PUT', '/api/items', [text('note1', { text: '', note }), text('note2', { note: { color: 'plaid', align: 7 } }), text('note3')]);
  assert.equal(put.status, 200, 'an empty note is fine');
  const get = async (id: string) =>
    (await s.call('GET', `/api/projects/${project}/items`)).data.find((i: { id: string }) => i.id === id);
  assert.deepEqual((await get('note1')).note, note);
  assert.deepEqual((await get('note2')).note, { color: 'yellow', align: 'center', valign: 'middle', italic: false, underline: false });
  assert.equal((await get('note3')).note, null);
  await s.call('DELETE', '/api/items', { ids: ['note1'] });
  const entry = (await s.call('GET', '/api/trash')).data.find((e: { id: string }) => e.id === 'note1');
  assert.deepEqual(entry.note, note);
  await s.call('POST', '/api/trash/restore', { ids: ['note1'], fallbackProjectId: project });
  assert.deepEqual((await get('note1')).note, note);
});

test('a shape keeps its outline, fill and stroke, through Recently deleted too', async () => {
  const star = { type: 'star', fill: '#FFD84D', stroke: '#191919', width: 3 };
  const put = await s.call('PUT', '/api/items', [
    text('shape1', { text: 'Hi', shape: star, note: { color: 'yellow' } }),
    text('shape2', { text: '', shape: { type: 'arrow', fill: '#FF0000', width: 99 } }),
    text('shape3', { shape: { type: 'blob', fill: '#FFFFFF' } }),
    text('shape4', { shape: { type: 'circle', fill: 'red', stroke: 'blue', width: -2 } }),
  ]);
  assert.equal(put.status, 200);
  const get = async (id: string) =>
    (await s.call('GET', `/api/projects/${project}/items`)).data.find((i: { id: string }) => i.id === id);
  assert.deepEqual((await get('shape1')).shape, star);
  assert.deepEqual((await get('shape2')).shape, { type: 'arrow', fill: null, stroke: '#191919', width: 40 }, 'a line has no fill');
  assert.equal((await get('shape3')).shape, null, 'an unknown outline is no shape');
  assert.deepEqual((await get('shape4')).shape, { type: 'circle', fill: null, stroke: '#191919', width: 0 });
  await s.call('DELETE', '/api/items', { ids: ['shape1'] });
  const entry = (await s.call('GET', '/api/trash')).data.find((e: { id: string }) => e.id === 'shape1');
  assert.deepEqual(entry.shape, star);
  await s.call('POST', '/api/trash/restore', { ids: ['shape1'], fallbackProjectId: project });
  assert.deepEqual((await get('shape1')).shape, star);
  // An image is never a shape.
  assert.equal((await s.call('GET', `/api/projects/${project}/items`)).data.filter((i: { kind: string; shape: unknown }) => i.kind === 'image' && i.shape).length, 0);
});

test('a text layer keeps only a known font family', async () => {
  await s.call('PUT', '/api/items', [text('fam1', { fontFamily: 'mono' }), text('fam2', { fontFamily: 'comic' })]);
  const items = (await s.call('GET', `/api/projects/${project}/items`)).data;
  assert.equal(items.find((i: { id: string }) => i.id === 'fam1').fontFamily, 'mono');
  assert.equal(items.find((i: { id: string }) => i.id === 'fam2').fontFamily, null);
});

test('an image keeps its own corners and shadow, through trash, restore and duplicating', async () => {
  const asset = (await s.call('POST', '/api/assets/upload', png(177))).data;
  const img = (id: string, extra: Record<string, unknown> = {}) => ({ id, projectId: project, kind: 'image', assetId: asset.id, x: 0, y: 0, w: 10, h: 10, z: 1, ...extra });
  const get = async (id: string, board = project) =>
    (await s.call('GET', `/api/projects/${board}/items`)).data.find((i: { id: string }) => i.id === id);
  await s.call('PUT', '/api/items', [
    img('c1', { corners: [8, 0, 12.5, 4], shadow: true }),
    img('c2'),
    img('c3', { corners: [1, 2, 3], shadow: 'yes' }),
    img('c4', { corners: [-1, 2, 3, 4], shadow: false }),
    text('c5', { corners: [4, 4, 4, 4], shadow: true }),
  ]);
  assert.deepEqual([(await get('c1')).corners, (await get('c1')).shadow], [[8, 0, 12.5, 4], true]);
  for (const id of ['c2', 'c3', 'c5']) assert.deepEqual([(await get(id)).corners, (await get(id)).shadow], [null, null]);
  assert.deepEqual([(await get('c4')).corners, (await get('c4')).shadow], [null, false]);
  await s.call('DELETE', '/api/items', { ids: ['c1'] });
  await s.call('POST', '/api/trash/restore', { ids: ['c1'], fallbackProjectId: project });
  assert.deepEqual([(await get('c1')).corners, (await get('c1')).shadow], [[8, 0, 12.5, 4], true]);
  const copy = (await s.call('POST', `/api/projects/${project}/duplicate`, {})).data.id;
  const copied = (await s.call('GET', `/api/projects/${copy}/items`)).data;
  assert.ok(copied.some((i: { corners: number[]; shadow: boolean }) => i.corners?.[2] === 12.5 && i.shadow));
  await s.call('DELETE', `/api/projects/${copy}`);
});

test('a canvas is created with its own look, and keeps only valid values', async () => {
  const made = await s.call('POST', '/api/projects', {
    name: 'Night', pattern: 'lines', bgColor: '#101820', density: 1.4, look: { strength: 1.5, junk: 1 },
  });
  assert.equal(made.status, 201);
  assert.equal(made.data.pattern, 'lines');
  assert.equal(made.data.bgColor, '#101820');
  assert.equal(made.data.density, 1.4);
  assert.deepEqual(made.data.look, { strength: 1.5 });
  const bad = (await s.call('PATCH', `/api/projects/${made.data.id}`, { pattern: 'zigzag', look: { strength: 99 } })).data;
  assert.equal(bad.pattern, 'lines');
  assert.equal(bad.look, null);
  await s.call('DELETE', `/api/projects/${made.data.id}`);
});

test('opening a canvas records when it was used; other changes keep that time', async () => {
  const used = (await s.call('PATCH', `/api/projects/${project}`, { used: true })).data.usedAt;
  assert.ok(Math.abs(Date.now() - used) < 5000);
  await new Promise((r) => setTimeout(r, 20));
  assert.equal((await s.call('PATCH', `/api/projects/${project}`, { density: 1 })).data.usedAt, used);
});

test('a canvas duplicates with its layers and groups', async () => {
  const from = (await s.call('POST', '/api/projects', { name: 'Original', look: { strength: 0.5 } })).data.id;
  await s.call('PUT', '/api/groups', [{ id: 'dup-g', name: 'Hero', projectId: from }]);
  await s.call('PUT', '/api/items', [
    { ...text('dup1'), projectId: from, groupId: 'dup-g' },
    { ...text('dup2', { note: { color: 'blue' } }), projectId: from },
    { ...text('dup3', { shape: { type: 'heart', fill: '#F2665E' } }), projectId: from },
  ]);
  const copy = await s.call('POST', `/api/projects/${from}/duplicate`, {});
  assert.equal(copy.status, 201);
  assert.equal(copy.data.name, 'Original copy');
  assert.deepEqual(copy.data.look, { strength: 0.5 });
  const items = (await s.call('GET', `/api/projects/${copy.data.id}/items`)).data;
  const groups = (await s.call('GET', `/api/projects/${copy.data.id}/groups`)).data;
  assert.equal(items.length, 3);
  assert.ok(!items.some((i: { id: string }) => i.id.startsWith('dup')));
  assert.equal(items.find((i: { shape: { type: string } | null }) => i.shape)?.shape.type, 'heart');
  assert.equal(items.filter((i: { note: unknown }) => i.note).length, 1);
  assert.equal(groups.length, 1);
  assert.notEqual(groups[0].id, 'dup-g');
  assert.ok(items.some((i: { groupId: string }) => i.groupId === groups[0].id));
  assert.equal((await s.call('GET', `/api/projects/${from}/items`)).data.length, 3);
  assert.equal((await s.call('POST', '/api/projects/nope/duplicate', {})).status, 404);
  await s.call('DELETE', `/api/projects/${from}`);
  await s.call('DELETE', `/api/projects/${copy.data.id}`);
});

test('deleting a board keeps its text and images in Recently deleted', async () => {
  const board = (await s.call('POST', '/api/projects', { name: 'Doomed' })).data.id;
  const asset = (await s.call('POST', '/api/assets/upload', png(1))).data;
  await s.call('PUT', '/api/items', [
    { ...text('d-text'), projectId: board },
    {
      id: 'd-img',
      projectId: board,
      kind: 'image',
      assetId: asset.id,
      x: 0,
      y: 0,
      w: 10,
      h: 10,
      z: 0,
    },
  ]);
  await s.call('DELETE', `/api/projects/${board}`);
  const ids = (await s.call('GET', '/api/trash')).data.map((e: { id: string }) => e.id);
  assert.ok(ids.includes('d-text'));
  assert.ok(ids.includes('d-img'));
});

test('emptying with a cutoff keeps entries deleted afterwards (another tab)', async () => {
  await s.call('PUT', '/api/items', [text('late1'), text('late2')]);
  await s.call('DELETE', '/api/items', { ids: ['late1'] });
  const seen = (await s.call('GET', '/api/trash')).data;
  const before = Math.max(...seen.map((e: { deletedAt: number }) => e.deletedAt));
  await new Promise((r) => setTimeout(r, 5));
  await s.call('DELETE', '/api/items', { ids: ['late2'] }); // after the user confirmed
  await s.call('DELETE', '/api/trash', { before });
  const left = (await s.call('GET', '/api/trash')).data.map((e: { id: string }) => e.id);
  assert.deepEqual(left, ['late2']);
});

test('uploads are deduplicated and purged files are removed only when unused', async () => {
  const a = (await s.call('POST', '/api/assets/upload', png(7))).data;
  const b = (await s.call('POST', '/api/assets/upload', png(7))).data;
  assert.equal(a.id, b.id);
  const file = path.join(s.store.imagesDir, path.basename(a.src));
  assert.ok(fs.existsSync(file));

  const place = (id: string) => ({
    id,
    projectId: project,
    kind: 'image',
    assetId: a.id,
    x: 0,
    y: 0,
    w: 1,
    h: 1,
    z: 0,
  });
  await s.call('PUT', '/api/items', [place('p1'), place('p2')]);
  await s.call('DELETE', '/api/items', { ids: ['p1'] });
  await s.call('DELETE', '/api/trash', { ids: ['p1'] });
  assert.ok(fs.existsSync(file), 'still used by p2');
  await s.call('DELETE', '/api/items', { ids: ['p2'] });
  await s.call('DELETE', '/api/trash', { ids: ['p2'] });
  assert.ok(!fs.existsSync(file), 'removed once nothing uses it');
  assert.ok(fs.existsSync(path.join(s.store.backupsDir, 'images', path.basename(file))), 'kept aside for two weeks');
});

test('non-images are refused', async () => {
  const r = await s.call('POST', '/api/assets/upload', Buffer.from('not an image'));
  assert.equal(r.status, 415);
});

test('image files are served sandboxed and path traversal is blocked', async () => {
  const a = (await s.call('POST', '/api/assets/upload', png(9))).data;
  const r = await fetch(s.base + a.src);
  assert.equal(r.status, 200);
  assert.match(r.headers.get('content-security-policy') ?? '', /sandbox/);
  const bad = await fetch(s.base + '/files/..%2fcrunch.db');
  assert.notEqual(bad.status, 200);
});

test('downloads from private addresses are refused', async () => {
  for (const url of [
    'http://127.0.0.1/x',
    'http://localhost/x',
    'http://169.254.169.254/latest/meta-data',
    'http://[::1]/',
    'http://2130706433/',
    'http://10.0.0.1/',
    'http://example.com:22/',
    'file:///etc/passwd',
  ]) {
    const r = await s.call('POST', '/api/assets/url', { url });
    assert.equal(r.status, 400, url);
  }
});

test('settings keep only simple known-shaped values', async () => {
  const r = await s.call('PATCH', '/api/settings', {
    imageRadius: 4,
    weird: { nested: true },
    'bad key': 1,
    long: 'x'.repeat(500),
  });
  assert.equal(r.data.imageRadius, 4);
  assert.ok(!('weird' in r.data));
  assert.ok(!('bad key' in r.data));
  assert.ok(!('long' in r.data));
});

test('stats do not reveal file paths', async () => {
  const r = await s.call('GET', '/api/stats');
  assert.ok(!('dataDir' in r.data));
  assert.ok(!('imagesDir' in r.data));
});

test('a preview can be stored for an image and is listed with its layers', async () => {
  const a = (await s.call('POST', '/api/assets/upload', png(11))).data;
  await s.call('PUT', '/api/items', [{ id: 'th1', projectId: project, kind: 'image', assetId: a.id, x: 0, y: 0, w: 10, h: 10, z: 0 }]);
  assert.equal((await s.call('PUT', `/api/assets/${a.id}/thumb`, Buffer.from('nope'))).status, 415);
  const ok = await s.call('PUT', `/api/assets/${a.id}/thumb`, png(12));
  assert.equal(ok.status, 200);
  const item = (await s.call('GET', `/api/projects/${project}/items`)).data.find((i: { id: string }) => i.id === 'th1');
  assert.equal(item.thumb, ok.data.thumb);
  assert.equal((await fetch(s.base + item.thumb)).status, 200);
});

/** The start of an MP4 (an `ftyp` box), padded: enough for Crunch to know it's a video. */
const mp4 = (seed = 0) => Buffer.concat([Buffer.from([0, 0, 0, 0x18]), Buffer.from('ftypisom'), Buffer.alloc(12), Buffer.from(`video${seed}`)]);

test('videos and other files are kept with their kind, name and size', async () => {
  const video = await s.call('POST', '/api/assets/file', mp4(1), { 'X-File-Name': encodeURIComponent('Trip clip.mp4'), 'X-Width': '1920', 'X-Height': '1080' });
  assert.equal(video.status, 201, JSON.stringify(video.data));
  assert.deepEqual([video.data.kind, video.data.mime, video.data.name, video.data.width, video.data.height], ['video', 'video/mp4', 'Trip clip.mp4', 1920, 1080]);
  assert.match(video.data.src, /^\/files\/[0-9a-f]{32}\.mp4$/);

  const pdf = await s.call('POST', '/api/assets/file', Buffer.from('%PDF-1.4 not really'), { 'X-File-Name': encodeURIComponent('../../Brief.PDF') });
  assert.equal(pdf.status, 201);
  assert.deepEqual([pdf.data.kind, pdf.data.mime, pdf.data.name], ['file', 'application/pdf', 'Brief.PDF']);
  assert.match(pdf.data.src, /\.pdf$/);

  const odd = await s.call('POST', '/api/assets/file', Buffer.from('anything'), { 'X-File-Name': encodeURIComponent('notes') });
  assert.equal(odd.data.kind, 'file');
  assert.match(odd.data.src, /\.bin$/);

  // An image sent this way is kept as an image; the same bytes again give the same file.
  const image = await s.call('POST', '/api/assets/file', png(77), { 'X-File-Name': 'dot.png' });
  assert.equal(image.data.kind, 'image');
  assert.equal((await s.call('POST', '/api/assets/file', mp4(1), {})).data.id, video.data.id);

  assert.equal((await s.call('POST', '/api/assets/file', Buffer.alloc(0), {})).status, 400, 'an empty file');

  // Served: a video plays in place, any other file is a download.
  const served = await fetch(s.base + pdf.data.src);
  assert.equal(served.headers.get('content-disposition'), 'attachment');
  assert.equal(served.headers.get('content-type'), 'application/pdf');
  assert.equal((await fetch(s.base + video.data.src)).headers.get('content-type'), 'video/mp4');
  assert.deepEqual(Buffer.from(await (await fetch(s.base + video.data.src)).arrayBuffer()), mp4(1));

  // Layers: a video and a file keep their kind, through Recently deleted too.
  const box = { projectId: project, x: 0, y: 0, w: 160, h: 90, z: 5 };
  assert.equal((await s.call('PUT', '/api/items', [
    { id: 'vid1', kind: 'video', assetId: video.data.id, ...box },
    { id: 'file1', kind: 'file', assetId: pdf.data.id, ...box },
  ])).status, 200);
  const items = (await s.call('GET', `/api/projects/${project}/items`)).data;
  const v = items.find((i: { id: string }) => i.id === 'vid1'), f = items.find((i: { id: string }) => i.id === 'file1');
  assert.deepEqual([v.kind, v.fileName, v.mime, v.naturalW], ['video', 'Trip clip.mp4', 'video/mp4', 1920]);
  assert.deepEqual([f.kind, f.fileName, f.fileBytes], ['file', 'Brief.PDF', 19]);
  await s.call('DELETE', '/api/items', { ids: ['vid1', 'file1'] });
  const trash = (await s.call('GET', '/api/trash')).data;
  assert.equal(trash.find((t: { id: string }) => t.id === 'vid1').kind, 'video');
  assert.equal(trash.find((t: { id: string }) => t.id === 'file1').fileName, 'Brief.PDF');
  await s.call('POST', '/api/trash/restore', { ids: ['vid1', 'file1'], fallbackProjectId: project });
  const back = (await s.call('GET', `/api/projects/${project}/items`)).data;
  assert.equal(back.find((i: { id: string }) => i.id === 'file1').kind, 'file');
  await s.call('DELETE', '/api/items', { ids: ['vid1', 'file1'] });
});

test('a file over 2 GB is refused before it is read', async () => {
  const r = await new Promise<number>((resolve, reject) => {
    const req = http.request(s.base + '/api/assets/file', { method: 'POST', headers: { 'X-Crunch': '1', 'Content-Length': String(2 * 1024 ** 3 + 1) } }, (res) => {
      res.resume();
      resolve(res.statusCode ?? 0);
    });
    req.on('error', reject);
    req.end();
  });
  assert.equal(r, 413);
});
