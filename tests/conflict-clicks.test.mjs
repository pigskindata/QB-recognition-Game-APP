// QB Conflict Defender: player gets the same number of clicks as tagged
// options (Tommy, Dec 29 2026). Two tagged defenders = two taps before
// grading locks, partial credit for one of two.
import { readFileSync } from 'node:fs';
import assert from 'node:assert';

const html = readFileSync(new URL('../index.html', import.meta.url), 'utf8');
function extract(name) {
  const start = html.indexOf(`function ${name}(`);
  assert(start >= 0, `missing ${name}`);
  const next = html.indexOf('\nfunction ', start + 1);
  return html.slice(start, next < 0 ? undefined : next);
}
const src = ['questionTargetCount','expectedTargetCount','clicksRequired','completeQuestion',
  'questionMatch','pickPrompt','toggleReadPick','dist','matchPicks','matchedTargets']
  .map(extract).join('\n');
const api = new Function(`${src}; return {questionTargetCount,expectedTargetCount,clicksRequired,completeQuestion,questionMatch,pickPrompt,toggleReadPick};`)();
const { clicksRequired, completeQuestion, questionMatch, pickPrompt, toggleReadPick } = api;

const two = { readType:'conflict', targets:[{x:.3,y:.4},{x:.7,y:.4}] };
const one = { readType:'conflict', targets:[{x:.5,y:.4}] };
const withheldTwo = { readType:'conflict', keyWithheld:true, keyCount:2, targets:[] };
const defender = { readType:'defender', targets:[{x:.5,y:.4}] };
const prog = { readType:'progression', targetCount:3, targets:[{x:.2,y:.4},{x:.5,y:.4},{x:.8,y:.4}] };

// Clicks equal tagged options, including key-withheld (count only, no key).
assert.equal(clicksRequired(two), 2);
assert.equal(clicksRequired(one), 1);
assert.equal(clicksRequired(withheldTwo), 2);
assert.equal(clicksRequired(defender), 1);
assert.equal(clicksRequired(prog), 3);
assert.equal(completeQuestion(two), true);
assert.equal(completeQuestion({readType:'conflict',targets:[{x:.2,y:.2},{x:.5,y:.2},{x:.8,y:.2}]}), false);
assert.match(pickPrompt(two, 0), /1 of 2/);
assert.match(pickPrompt(two, 1), /2 of 2/);

// First correct tap does not lock: picks grow to the required count.
let picks = [];
toggleReadPick(picks, clicksRequired(two), {x:.3,y:.4});
assert.equal(picks.length, 1);
assert(picks.length < clicksRequired(two), 'must not grade after first of two taps');
toggleReadPick(picks, clicksRequired(two), {x:.7,y:.4});
assert.equal(picks.length, clicksRequired(two));
assert.equal(questionMatch(picks, two), 2, 'both defenders found = full credit');

// Order does not matter.
assert.equal(questionMatch([{x:.7,y:.4},{x:.3,y:.4}], two), 2);
// One right, one wrong = partial credit 1.
assert.equal(questionMatch([{x:.3,y:.4},{x:.5,y:.9}], two), 1);
// Timeout after one correct tap grades what was tapped.
assert.equal(questionMatch([{x:.3,y:.4}], two), 1);
assert.equal(questionMatch([], two), 0);
assert.equal(questionMatch([{x:.1,y:.9},{x:.9,y:.9}], two), 0);
// Two taps on the same defender match it only once.
assert.equal(questionMatch([{x:.3,y:.4},{x:.33,y:.42}], two), 1);

// Duplicate tap on the same spot toggles the pick off, consuming nothing.
picks = [];
toggleReadPick(picks, 2, {x:.3,y:.4});
toggleReadPick(picks, 2, {x:.305,y:.405});
assert.equal(picks.length, 0, 'duplicate tap toggles off');

// One-target conflict and defender keep full-or-nothing 2/0.
assert.equal(questionMatch([{x:.5,y:.4}], one), 2);
assert.equal(questionMatch([{x:.1,y:.9}], one), 0);
assert.equal(questionMatch([{x:.5,y:.4}], defender), 2);
assert.equal(questionMatch([], defender), 0);
// Progression unchanged: ordered, all-or-nothing.
assert.equal(questionMatch(prog.targets, prog), 2);
assert.equal(questionMatch([{x:.5,y:.4},{x:.2,y:.4},{x:.8,y:.4}], prog), 0);

console.log('conflict-clicks: all assertions passed');
