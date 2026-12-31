// node --experimental-strip-types --test tests/VisualBudgetChecks/visualClock.test.mjs
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { VisualScheduler } from '../../web/src/visualClock.ts';

const rates = JSON.parse(readFileSync(new URL('./rates.json', import.meta.url), 'utf8'));
function fixture(rhythm, flow) {
  const clock = new VisualScheduler();
  const r = [], f = [];
  clock.rhythm.setRate(rhythm);
  clock.flow.setRate(flow);
  clock.rhythm.setRenderer(dt => r.push(dt));
  clock.flow.setRenderer(dt => f.push(dt));
  return { clock, r, f };
}

test('ten seconds per fixed pair, both callbacks, no duplicate or cumulative overrun', () => {
  for (const [monitor, profiles] of Object.entries(rates)) {
    const hz = Number(monitor);
    if (hz < 30 || hz > 480) continue;
    for (const [rhythm, flow] of profiles) {
      const { clock, r, f } = fixture(rhythm, flow);
      for (let i = 0; i <= hz * 10; i++) {
        const t = 12345 + i * 1000 / hz;
        clock.frame(t);
        clock.frame(t);
        // At most one timestamp quantum early, with no accumulating credit.
        assert.ok(r.length * hz <= (i + hz / 10000) * rhythm);
        assert.ok(f.length * hz <= (i + hz / 10000) * flow);
      }
      assert.deepEqual([r.length, f.length], [rhythm * 10, flow * 10], monitor);
      for (const values of [r, f])
        assert.ok(Math.abs(values.reduce((a, b) => a + b, 0) - 10) < 1e-8);
    }
  }
});

test('rounded rAF timestamps do not drop every third frame at display rate', () => {
  for (const hz of [30, 60, 120, 144, 160, 165, 240, 360, 480]) {
    const { clock, r, f } = fixture(hz, hz);
    for (let i = 0; i <= 10 * hz; i++) {
      const t = Math.round(i * 10000 / hz) / 10;
      clock.frame(t);
      clock.frame(t);
    }
    assert.deepEqual([r.length, f.length], [10 * hz, 10 * hz]);
  }
});

test('30 Hz Auto can dispatch flow alone, and the inverse is also possible', () => {
  for (const pair of [[24, 30], [30, 24]]) {
    const { clock, r, f } = fixture(...pair);
    clock.frame(0);
    clock.frame(1000 / 30);
    assert.deepEqual([r.length, f.length], pair.map(hz => Number(hz === 30)));
  }
});

test('changing one rate or renderer, including off/on, leaves the other clock intact', () => {
  const { clock, r, f } = fixture(24, 30);
  clock.frame(0);
  clock.frame(40);
  clock.rhythm.setRate(90);
  clock.flow.setRate(30);
  clock.frame(50);
  clock.frame(70);
  clock.rhythm.setRate(0);
  clock.frame(110);
  clock.rhythm.setRate(24);
  clock.frame(150);
  clock.frame(195);
  assert.deepEqual(r, [.020, .045]);
  assert.deepEqual(f, [.040, .030, .040, .040, .045]);
  clock.flow.setRenderer(null);
  clock.frame(235);
  clock.flow.setRenderer(dt => f.push(dt));
  clock.frame(280);
  clock.frame(315);
  assert.equal(r.length, 4); // 165 ms after restart, fourth 24 Hz slot isn't due yet
  clock.frame(320);
  assert.deepEqual(r.slice(-3), [.040, .045, .040]);
  assert.equal(f.length, 6);
  assert.equal(f.at(-1), .035);
});

test('slow callbacks use real elapsed, skip missed slots and do not catch up', () => {
  const { clock, r, f } = fixture(90, 45);
  for (const t of [0, 125, 125, 126, 250, 500]) clock.frame(t);
  assert.deepEqual(r, [.125, .125, .250]);
  assert.deepEqual(f, r);
  const slow = fixture(1, 12);
  for (let i = 0; i <= 10; i++) slow.clock.frame(i * 100);
  assert.deepEqual(slow.r, [1]); // suspension measured between callbacks, not draws
  assert.deepEqual(slow.f, Array(10).fill(.1));
});

test('suspension, backward time and bad input reanchor without a jump', () => {
  const { clock, r, f } = fixture(30, 30);
  for (const t of [0, 40, 291, 291, 331, 22, 62, NaN, 100, Infinity, 200, 240])
    clock.frame(t);
  assert.deepEqual(f, [.04, .04, .04, .04]);
  assert.deepEqual(r, f);
  for (const off of [0, -1, NaN, Infinity]) {
    clock.flow.setRate(off);
    clock.frame(280);
    clock.frame(320);
  }
  assert.equal(f.length, 4);
});

test('fractional cadence retains phase across 5 minutes of jitter', () => {
  const { clock, r, f } = fixture(90, 45);
  for (let i = 0; i <= 160 * 300; i++) {
    const t = 6.25 * i + [0, .1, -.2, .3, -.1][i % 5];
    clock.frame(t);
    assert.ok(Math.abs(r.length - t * .090) < 1.000001);
    assert.ok(Math.abs(f.length - t * .045) < 1.000001);
  }
  assert.deepEqual([r.length, f.length], [27000, 13500]);
});
