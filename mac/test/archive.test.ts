import { test } from 'node:test';
import assert from 'node:assert/strict';
import { startServer, png } from './helpers.ts';

test('export then import into a fresh library brings everything across', async () => {
  const a = await startServer();
  const b = await startServer();
  try {
    const project = (await a.call('POST', '/api/projects', { name: 'Moodboard' })).data.id;
    const asset = (await a.call('POST', '/api/assets/upload', png(3))).data;
    await a.call('PUT', '/api/groups', [{ id: 'g1', projectId: project, name: 'Hero' }]);
    await a.call('PUT', '/api/items', [
      {
        id: 'i1',
        projectId: project,
        kind: 'image',
        assetId: asset.id,
        x: 10,
        y: 20,
        w: 30,
        h: 40,
        z: 1,
        groupId: 'g1',
        name: 'Poster',
        opacity: 0.8,
      },
      {
        id: 't1',
        projectId: project,
        kind: 'text',
        text: 'Warm, flat shapes.',
        fontSize: 32,
        x: 0,
        y: 0,
        w: 200,
        h: 40,
        z: 2,
      },
      {
        id: 't2',
        projectId: project,
        kind: 'text',
        text: 'gone',
        fontSize: 20,
        x: 0,
        y: 0,
        w: 50,
        h: 20,
        z: 3,
      },
    ]);
    await a.call('DELETE', '/api/items', { ids: ['t2'] });

    const exported = await a.call('GET', '/api/export');
    assert.equal(exported.status, 200);
    assert.match(exported.headers.get('content-disposition') ?? '', /crunch-backup-.*\.crunch/);

    const r = await b.call('POST', '/api/import', exported.data, {
      'Content-Type': 'application/x-tar',
    });
    assert.equal(r.status, 200, JSON.stringify(r.data));
    assert.equal(r.data.images, 1);
    assert.equal(r.data.items, 3 - 1);
    assert.equal(r.data.trash, 1);

    const projects = (await b.call('GET', '/api/projects')).data;
    const mood = projects.find((p: { name: string }) => p.name === 'Moodboard');
    assert.ok(mood);
    const items = (await b.call('GET', `/api/projects/${mood.id}/items`)).data;
    const img = items.find((i: { kind: string }) => i.kind === 'image');
    assert.equal(img.name, 'Poster');
    assert.equal(img.opacity, 0.8);
    assert.ok(img.groupId, 'group carried over');
    const groups = (await b.call('GET', `/api/projects/${mood.id}/groups`)).data;
    assert.equal(groups[0].name, 'Hero');
    const file = await fetch(b.base + img.src);
    assert.equal(file.status, 200);

    // Importing twice adds a second copy of the boards but stores the image once.
    const again = await b.call('POST', '/api/import', exported.data, {
      'Content-Type': 'application/x-tar',
    });
    assert.equal(again.status, 200);
    const stats = (await b.call('GET', '/api/stats')).data;
    assert.equal(stats.images, 1);
  } finally {
    await a.stop();
    await b.stop();
  }
});

test('exporting one canvas leaves everything else out', async () => {
  const a = await startServer();
  const b = await startServer();
  try {
    const other = (await a.call('POST', '/api/projects', { name: 'Other' })).data.id;
    const one = (await a.call('POST', '/api/projects', { name: 'Just this', pattern: 'lines', look: { strength: 0.5 } })).data.id;
    const mine = (await a.call('POST', '/api/assets/upload', png(1))).data;
    const theirs = (await a.call('POST', '/api/assets/upload', png(2))).data;
    const clip = (await a.call('POST', '/api/assets/file', Buffer.concat([Buffer.from([0, 0, 0, 0x18]), Buffer.from('ftypqt  '), Buffer.alloc(12), Buffer.from('clip')]), { 'X-File-Name': 'clip.mov', 'X-Width': '640', 'X-Height': '480' })).data;
    const box = { x: 0, y: 0, w: 10, h: 10, z: 1 };
    await a.call('PUT', '/api/groups', [{ id: 'g1', name: 'Set', projectId: one }]);
    await a.call('PUT', '/api/items', [
      { id: 'i1', projectId: one, kind: 'image', assetId: mine.id, groupId: 'g1', corners: [1, 2, 3, 4], shadow: true, ...box },
      { id: 't1', projectId: one, kind: 'text', text: 'note', note: { color: 'blue' }, fontSize: 18, ...box },
      { id: 't2', projectId: one, kind: 'text', text: 'deleted', fontSize: 18, ...box },
      { id: 'v1', projectId: one, kind: 'video', assetId: clip.id, ...box },
      { id: 't3', projectId: one, kind: 'text', text: 'shape', shape: { type: 'diamond', fill: '#6AB0F3', stroke: '#191919', width: 2 }, fontSize: 18, ...box },
      { id: 'i2', projectId: other, kind: 'image', assetId: theirs.id, ...box },
    ]);
    await a.call('DELETE', '/api/items', { ids: ['t2'] });
    await a.call('PATCH', '/api/settings', { accent: '#FF0000' });

    const exported = await a.call('GET', `/api/projects/${one}/export`);
    assert.equal(exported.status, 200);
    assert.ok(!Buffer.from(exported.data).includes('#FF0000'));
    const r = await b.call('POST', '/api/import', exported.data, { 'Content-Type': 'application/x-tar' });
    assert.equal(r.status, 200, JSON.stringify(r.data));
    assert.deepEqual([r.data.projects, r.data.items, r.data.images, r.data.trash], [1, 4, 2, 0]);
    const p = (await b.call('GET', '/api/projects')).data.find((x: { name: string }) => x.name === 'Just this');
    assert.equal(p.pattern, 'lines');
    assert.deepEqual(p.look, { strength: 0.5 });
    const items = (await b.call('GET', `/api/projects/${p.id}/items`)).data;
    const img = items.find((i: { kind: string }) => i.kind === 'image');
    assert.ok(img.groupId);
    assert.deepEqual([img.corners, img.shadow], [[1, 2, 3, 4], true]);
    assert.equal((await fetch(b.base + img.src)).status, 200);
    assert.equal(items.find((i: { text: string }) => i.text === 'note').note.color, 'blue');
    const vid = items.find((i: { kind: string }) => i.kind === 'video');
    assert.deepEqual([vid.fileName, vid.mime, vid.naturalW, vid.naturalH], ['clip.mov', 'video/quicktime', 640, 480]);
    assert.equal((await fetch(b.base + vid.src)).status, 200);
    assert.deepEqual(items.find((i: { text: string }) => i.text === 'shape').shape, { type: 'diamond', fill: '#6AB0F3', stroke: '#191919', width: 2 });

    assert.equal((await a.call('GET', '/api/projects/nope/export')).status, 404);

    const both = await a.call('GET', `/api/export?ids=${one},${other}`);
    assert.equal(both.status, 200);
    assert.ok(!Buffer.from(both.data).includes('#FF0000'));
    const r2 = await b.call('POST', '/api/import', both.data, { 'Content-Type': 'application/x-tar' });
    assert.equal(r2.status, 200, JSON.stringify(r2.data));
    assert.deepEqual([r2.data.projects, r2.data.items, r2.data.images], [2, 5, 3]);
    assert.equal((await a.call('GET', `/api/export?ids=${one},nope`)).status, 404);
    assert.equal((await a.call('GET', '/api/export?ids=')).status, 400);
  } finally {
    await a.stop();
    await b.stop();
  }
});

test('a file that is not a backup is refused and changes nothing', async () => {
  const s = await startServer();
  try {
    const before = (await s.call('GET', '/api/projects')).data.length;
    const r = await s.call('POST', '/api/import', Buffer.from('hello'), {
      'Content-Type': 'application/x-tar',
    });
    assert.equal(r.status, 400);
    assert.equal((await s.call('GET', '/api/projects')).data.length, before);
  } finally {
    await s.stop();
  }
});
