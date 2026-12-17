import { test } from 'node:test';
import assert from 'node:assert/strict';
import { validateSettings } from './settings.mjs';

const hex64 = 'a'.repeat(64);
const uuid = '123e4567-e89b-42d3-a456-426614174000';
const base = {
  workerName: 'my-worker-1',
  databaseId: uuid,
  adminHost: 'admin.example.com',
  issuer: 'https://team.cloudflareaccess.com',
  audience: hex64,
  ownerSub: 'user|12345'
};

const valid = [
  base,
  { ...base, workerName: 'abc' },
  { ...base, workerName: 'a'.repeat(48) },
  { ...base, workerName: 'a-1' },
  { ...base, issuer: 'https://other-team.cloudflareaccess.com' },
  { ...base, ownerSub: '~!@#$%^&*()_+`-=[]\\{}|;\':",./<>?' }
];

test('accepts valid fixtures and returns equivalent copy', () => {
  for (const s of valid) {
    const out = validateSettings(s);
    assert.deepStrictEqual(out, s);
    assert.notEqual(out, s);
  }
});

test('rejects missing fields', () => {
  for (const k of Object.keys(base)) {
    const s = { ...base };
    delete s[k];
    assert.throws(() => validateSettings(s));
  }
});

const badWorker = ['My-Worker', '-worker', 'worker-', 'ab', 'a'.repeat(49), 'wo rker', 'wo_rker', 'a'];
const badDb = ['not-a-uuid', '00000000-0000-0000-0000-000000000000', uuid.toUpperCase(), '123e4567e89b42d3a456426614174000'];
const badHost = ['*.example.com', 'example.com:8443', 'example.com/path', 'team.example.workers.dev', 'Example.com', 'example', '127.0.0.1', 'a'.repeat(64)+'.com', ''];
const badIssuer = ['http://team.cloudflareaccess.com', 'https://team.cloudflareaccess.com/', 'https://Team.cloudflareaccess.com', 'https://team.cloudflareaccess.com/extra', 'https://evil.example.com'];
const badAud = ['g'.repeat(64), hex64.slice(1), '0'.repeat(64), hex64.toUpperCase()];
const badSub = ['', 'has space', 'a'.repeat(129), 'a\tb'];

test('rejects invalid field values', () => {
  for (const workerName of badWorker) assert.throws(() => validateSettings({ ...base, workerName }));
  for (const databaseId of badDb) assert.throws(() => validateSettings({ ...base, databaseId }));
  for (const adminHost of badHost) assert.throws(() => validateSettings({ ...base, adminHost }));
  for (const issuer of badIssuer) assert.throws(() => validateSettings({ ...base, issuer }));
  for (const audience of badAud) assert.throws(() => validateSettings({ ...base, audience }));
  for (const ownerSub of badSub) assert.throws(() => validateSettings({ ...base, ownerSub }));
});

test('rejects extraneous fields (secrets)', () => {
  const extras = ['secret', 'apiToken', 'password', 'extra'];
  for (const k of extras) {
    const s = { ...base, [k]: 'x' };
    assert.throws(() => validateSettings(s));
  }
});

test('rejects incorrect types and non-plain-object input', () => {
  for (const input of [null, undefined, 42, 'str', [], new Map(), true, () => {}]) {
    assert.throws(() => validateSettings(input));
  }
  for (const k of Object.keys(base)) {
    assert.throws(() => validateSettings({ ...base, [k]: 123 }));
    assert.throws(() => validateSettings({ ...base, [k]: null }));
  }
  assert.throws(() => validateSettings(Object.assign(Object.create(null), base)));
});

test('does not echo secret-like input values in errors', () => {
  const secretVal = 'SUPER SECRET VALUE XYZ';
  for (const k of Object.keys(base)) {
    try {
      validateSettings({ ...base, [k]: secretVal });
      assert.fail(`expected throw for ${k}`);
    } catch (err) {
      const msg = String(err && err.message || err);
      assert.ok(!msg.includes(secretVal), `error leaked value for ${k}: ${msg}`);
    }
  }
  try {
    validateSettings({ ...base, apiToken: secretVal });
    assert.fail('expected throw');
  } catch (err) {
    assert.ok(!String(err.message).includes(secretVal));
  }
});

