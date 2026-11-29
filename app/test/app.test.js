'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { createApp } = require('../src/app');

// Silence JSON logs during tests.
process.stdout.write = ((write) => (chunk, ...rest) =>
  typeof chunk === 'string' && chunk.startsWith('{"severity"') ? true : write.call(process.stdout, chunk, ...rest))(
  process.stdout.write,
);

const config = {
  candidate: 'Test Candidate',
  commit: 'a1b2c3d',
  region: 'europe-west1',
  apiTokenSecret: 'projects/p/secrets/token',
  dbPasswordSecret: 'projects/p/secrets/dbpw',
};

function fakeDb({ pingOk = true, pingHang = false } = {}) {
  let password = null;
  return {
    pings: 0,
    setPassword(v) { password = v; },
    hasPassword() { return password !== null; },
    get password() { return password; },
    async ping() {
      this.pings += 1;
      if (pingHang) return new Promise((_, reject) => setTimeout(() => reject(new Error('timed out')), 20));
      if (!pingOk) throw new Error('connection refused');
    },
  };
}

function reader({ tokenOk = true, pwOk = true } = {}) {
  const calls = [];
  const fn = async (name) => {
    calls.push(name);
    if (name === config.apiTokenSecret) { if (!tokenOk) throw new Error('PERMISSION_DENIED'); return 'tok'; }
    if (name === config.dbPasswordSecret) { if (!pwOk) throw new Error('PERMISSION_DENIED'); return 'pw'; }
    throw new Error('unknown secret');
  };
  fn.calls = calls;
  return fn;
}

async function request(app, method, path) {
  const server = app.listen(0);
  await new Promise((r) => server.once('listening', r));
  try {
    const res = await fetch(`http://127.0.0.1:${server.address().port}${path}`, { method });
    const text = await res.text();
    return { status: res.status, type: res.headers.get('content-type'), text, json: text ? JSON.parse(text) : null };
  } finally {
    server.close();
  }
}

test('all ok: exact shape, key order, values', async () => {
  const res = await request(createApp({ readSecret: reader(), db: fakeDb() }, config), 'GET', '/health');
  assert.equal(res.status, 200);
  assert.match(res.type, /application\/json/);
  assert.deepEqual(Object.keys(res.json), ['candidate', 'commit', 'region', 'db', 'secret']);
  assert.deepEqual(res.json, { candidate: 'Test Candidate', commit: 'a1b2c3d', region: 'europe-west1', db: 'ok', secret: 'ok' });
});

test('both secrets are read and the DB is queried on every request', async () => {
  const readSecret = reader();
  const db = fakeDb();
  const app = createApp({ readSecret, db }, config);
  await request(app, 'GET', '/health');
  await request(app, 'GET', '/health');
  assert.equal(readSecret.calls.filter((n) => n === config.apiTokenSecret).length, 2);
  assert.equal(readSecret.calls.filter((n) => n === config.dbPasswordSecret).length, 2);
  assert.equal(db.pings, 2);
  assert.equal(db.password, 'pw');
});

test('db error: query fails -> db error, still 200', async () => {
  const res = await request(createApp({ readSecret: reader(), db: fakeDb({ pingOk: false }) }, config), 'GET', '/health');
  assert.equal(res.status, 200);
  assert.equal(res.json.db, 'error');
  assert.equal(res.json.secret, 'ok');
});

test('db timeout -> db error', async () => {
  const res = await request(createApp({ readSecret: reader(), db: fakeDb({ pingHang: true }) }, config), 'GET', '/health');
  assert.equal(res.json.db, 'error');
});

test('api token read fails -> secret error, db still checked', async () => {
  const res = await request(createApp({ readSecret: reader({ tokenOk: false }), db: fakeDb() }, config), 'GET', '/health');
  assert.equal(res.json.secret, 'error');
  assert.equal(res.json.db, 'ok');
});

test('db password read fails on a cold instance -> secret error and db error, no query attempted', async () => {
  const db = fakeDb();
  const res = await request(createApp({ readSecret: reader({ pwOk: false }), db }, config), 'GET', '/health');
  assert.equal(res.json.secret, 'error');
  assert.equal(res.json.db, 'error');
  assert.equal(db.pings, 0);
});

test('no extra keys even when everything fails', async () => {
  const res = await request(
    createApp({ readSecret: reader({ tokenOk: false, pwOk: false }), db: fakeDb({ pingOk: false }) }, config),
    'GET',
    '/health',
  );
  assert.deepEqual(res.json, { candidate: 'Test Candidate', commit: 'a1b2c3d', region: 'europe-west1', db: 'error', secret: 'error' });
});

for (const [method, path] of [['GET', '/'], ['GET', '/healthz'], ['POST', '/health'], ['HEAD', '/health'], ['DELETE', '/health']]) {
  test(`${method} ${path} -> 404`, async () => {
    const readSecret = reader();
    const res = await request(createApp({ readSecret, db: fakeDb() }, config), method, path);
    assert.equal(res.status, 404);
    assert.equal(readSecret.calls.length, 0);
  });
}

test('secret reader recreates the client after a failure', async () => {
  const { createSecretReader } = require('../src/secrets');
  let created = 0;
  const readSecret = createSecretReader({
    timeoutMs: 50,
    createClient: () => {
      created += 1;
      const n = created;
      return {
        close: async () => {},
        accessSecretVersion: async () => {
          if (n === 1) throw new Error('credentials unavailable');
          return [{ payload: { data: Buffer.from('value') } }];
        },
      };
    },
  });
  await assert.rejects(readSecret('projects/p/secrets/s'));
  assert.equal(await readSecret('projects/p/secrets/s'), 'value');
  assert.equal(created, 2);
});

test('secret reader times out a hanging call', async () => {
  const { createSecretReader } = require('../src/secrets');
  const readSecret = createSecretReader({
    timeoutMs: 30,
    createClient: () => ({ close: async () => {}, accessSecretVersion: () => new Promise(() => {}) }),
  });
  await assert.rejects(readSecret('projects/p/secrets/s'), /timed out/);
});
