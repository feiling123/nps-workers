import test from 'node:test';
import assert from 'node:assert/strict';
import {deviceName} from './admin-input.mjs';

test('deviceName rejects invalid body shapes', () => {
  for (const body of [null, undefined, 5, 'x', true, [], ['x'], {}, {other: 'a'},
                      {name: 'a', extra: 1}, {name: 5}, {name: null}]) {
    assert.equal(deviceName(body), null, JSON.stringify(body));
  }
});

test('deviceName rejects control characters and empty results', () => {
  for (const name of ['', '   ', '\u00a0', 'a\u0000b', 'a\u001f', '\u007f', '\u009f', 'a\nb', 'a\tb', 'a\ud800']) {
    assert.equal(deviceName({name}), null, JSON.stringify(name));
  }
});

test('deviceName trims and enforces 1..64 Unicode scalars', () => {
  assert.equal(deviceName({name: '  Mac  '}), 'Mac');
  assert.equal(deviceName({name: 'a b'}), 'a b');
  assert.equal(deviceName({name: ' 设备 '}), '设备');
  assert.equal(deviceName({name: 'a'}), 'a');
  assert.equal(deviceName({name: 'a'.repeat(64)}), 'a'.repeat(64));
  assert.equal(deviceName({name: '😀'.repeat(64)}), '😀'.repeat(64));
  assert.equal(deviceName({name: 'a'.repeat(65)}), null);
  assert.equal(deviceName({name: '😀'.repeat(65)}), null);
});
