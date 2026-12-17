import test from 'node:test';
import assert from 'node:assert/strict';
import {auditWindow} from './audit.mjs';

const NOW = 4000000000;
const event = (at_ms, over = {}) =>
  ({at_ms, actor: 'owner', action: 'rename', record_id: '1'.repeat(32), result: 'success', ...over});

test('auditWindow keeps the last 30 days including the boundary', () => {
  const events = [event(NOW), event(NOW - 1), event(NOW - 2592000000), event(NOW - 2592000001), event(1)];
  assert.deepEqual(auditWindow(events, NOW), [events[0], events[1], events[2]]);
});

test('auditWindow caps the result at the first 50 rows', () => {
  const events = [];
  for (let i = 0; i < 55; i++) events.push(event(NOW - i));
  for (let i = 0; i < 30; i++) events.push(event(1000 - i));
  assert.deepEqual(auditWindow(events, NOW), events.slice(0, 50));
  const fifty = [];
  for (let i = 0; i < 50; i++) fifty.push(event(NOW - i));
  assert.equal(auditWindow(fifty, NOW).length, 50);
});

test('auditWindow allows repeated timestamps and keeps input order', () => {
  const events = [event(NOW, {record_id: 'a'.repeat(32)}), event(NOW, {record_id: 'b'.repeat(32)}), event(NOW)];
  assert.deepEqual(auditWindow(events, NOW).map((e) => e.record_id),
    ['a'.repeat(32), 'b'.repeat(32), '1'.repeat(32)]);
});

test('auditWindow accepts an empty list and every board action and result', () => {
  assert.deepEqual(auditWindow([], NOW), []);
  const events = ['create', 'rename', 'rotate', 'delete'].map((action, i) => event(NOW - i, {action}))
    .concat(['success', 'stale', 'disabled'].map((result, i) => event(NOW - 10 - i, {result})));
  assert.equal(auditWindow(events, NOW).length, 7);
});

test('auditWindow returns a new array without modifying the input', () => {
  const events = [event(NOW), event(1000)];
  const snapshot = events.map((e) => ({...e}));
  const result = auditWindow(events, NOW);
  assert.notEqual(result, events);
  assert.deepEqual(events, snapshot);
  assert.equal(result.length, 1);
});

test('auditWindow throws on invalid events, rows or now values', () => {
  const cases = [
    ['events not an array', 'x', NOW],
    ['events null', null, NOW],
    ['now zero', [event(NOW)], 0],
    ['now negative', [event(NOW)], -1],
    ['now fractional', [event(NOW)], 1.5],
    ['now unsafe integer', [event(NOW)], 2 ** 53],
    ['now missing', [event(NOW)], undefined],
    ['row null', [null], NOW],
    ['row is an array', [[1]], NOW],
    ['row primitive', ['x'], NOW],
    ['extra field', [event(NOW, {extra: 1})], NOW],
    ['missing field', [{at_ms: NOW, actor: 'owner', action: 'rename', record_id: '1'.repeat(32)}], NOW],
    ['zero at_ms', [event(0)], NOW],
    ['negative at_ms', [event(-5)], NOW],
    ['fractional at_ms', [event(1.5)], NOW],
    ['unsafe at_ms', [event(2 ** 53)], NOW],
    ['increasing timestamps', [event(NOW - 1), event(NOW)], NOW],
    ['future at_ms', [event(NOW + 1)], NOW],
    ['array record_id', [event(NOW, {record_id: ['1'.repeat(32)]})], NOW],
    ['bad actor', [event(NOW, {actor: 'admin'})], NOW],
    ['bad action', [event(NOW, {action: 'update'})], NOW],
    ['bad result', [event(NOW, {result: 'error'})], NOW],
    ['uppercase record_id', [event(NOW, {record_id: 'A'.repeat(32)})], NOW],
    ['short record_id', [event(NOW, {record_id: '1'.repeat(31)})], NOW],
    ['expired row still strictly validated', [event(1000, {extra: 1})], NOW],
  ];
  for (const [label, events, now] of cases) {
    assert.throws(() => auditWindow(events, now), Error, label);
  }
});
