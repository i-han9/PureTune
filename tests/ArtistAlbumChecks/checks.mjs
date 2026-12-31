import assert from 'node:assert/strict';
import { albumColumns, albumMoved, albumPreview, albumPressMatches } from '../../web/src/albumGrid.ts';
for (let w = 160; w < 4000; w++) {
  const count = albumColumns(w);
  const card = (w - 20 * (count - 1)) / count;
  assert.ok(card >= 160 && count >= 1 && count <= 8);
  assert.ok(count === 8 || (w - 20 * count) / (count + 1) < 160);
}
assert.equal(albumMoved(5, 5, 8, 9), false);
assert.equal(albumMoved(5, 5, 11, 5), true);
assert.equal(albumPressMatches('QQ:1','QQ:2'), false);
assert.equal(albumPressMatches(undefined,undefined), false);
assert.equal(albumPressMatches('QQ:1','QQ:1'), true);
const cards = Array.from({length: 100}, (_, i) => i);
assert.deepEqual(albumPreview(cards), [0,1,2,3,4,5,6,7,8,9]);
assert.deepEqual(albumPreview(cards.slice(0,3)), [0,1,2]);
console.log("PASS album grid widths and pointer threshold");
