import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import {
    attacksOf, CATEGORIES, categorySentence, chartsOf, cutOffSentence, drawn, figure, firstPlace, modeSentence, ordinal, overallSentence, placeCell,
    placeName, rangeSentence, repeatCharts, repeatSentence, securityReason, securityRows, sureSentences, withModes, workloads,
} from './benchmark.mjs';

const real = JSON.parse(readFileSync(new URL('../data/benchmark.json', import.meta.url), 'utf8'));

/**
 * The page's data with these overall places, in this order; every category has the same
 * places.
 */
function run(places) {
    const setups = Object.entries(places).map(([name, place]) => {
        const own = [place, Object.values(places).filter((other) => other === place).length];
        return { name, version: '1.0', place: own, score: place, places: Object.fromEntries(CATEGORIES.map(({ id }) => [id, own])), means: Object.fromEntries(CATEGORIES.map(({ id }) => [id, place])) };
    });
    return { ...real, setups, modes: [] };
}
const row = (name, facts) => ({ name, invalid: 0, errors: 0, stallMs: 0, heapMB: 0, ...facts });
/** Every entry is [name, recorded copies let through, calls let through]. */
const resent = (rows, modes = []) => {
    const entry = ([name, raw, own]) => row(name, { copies: Math.max(raw, own), raw, own, place: [1, 1] });
    return { id: 'RemoteSpyRefire', cutOff: [], rows: rows.map(entry), modes: modes.map(entry) };
};

test('names places and figures', () => {
    assert.deepEqual([1, 2, 3, 4, 11, 12, 13, 21, 22, 103, 111].map(ordinal), ['1st', '2nd', '3rd', '4th', '11th', '12th', '13th', '21st', '22nd', '103rd', '111th']);
    assert.deepEqual([placeName([2, 1]), placeName([10, 2])], ['2nd', 'joint 10th']);
    assert.deepEqual([placeCell([2, 1]), placeCell([10, 2]), placeCell([10, 2], true), placeCell(undefined, true)], ['2', '=10', '(=10)', '–']);
    assert.deepEqual([197.08, 39.729, 2.552, 1000, 0, undefined].map(figure), ['197', '39.7', '2.55', '1,000', '0', '–']);
});

test('says plainly where Signet came, first, last or level', () => {
    assert.equal(overallSentence(run({ Signet: 1, Courier: 2, Red: 3 })), 'Overall, Signet came 1st of 3, ahead of Courier.');
    assert.equal(overallSentence(run({ Courier: 1, Signet: 2, Red: 3 })), 'Overall, Signet came 2nd of 3, behind Courier.');
    assert.equal(overallSentence(run({ Courier: 1, Signet: 1, Red: 3 })), 'Overall, Signet came joint 1st of 3, level with Courier.');
    assert.equal(overallSentence(run({ Zap: 1, Blink: 2, Red: 3, Jolt: 4, Signet: 5 })), 'Overall, Signet came 5th of 5. Zap came first.');
    assert.equal(categorySentence(run({ Zap: 1, Blink: 1, Signet: 3 }), 'CPU'), 'Signet came 3rd of 3. Zap and Blink came first.');
    assert.equal(categorySentence(run({ Zap: 1, Blink: 1, Red: 1, Jolt: 1, Signet: 5 }), 'CPU'), 'Signet came 5th of 5. 4 setups share the first place.');
    assert.equal(categorySentence(run({ Zap: 1, Signet: 1, Red: 3 }), 'CPU'), 'Signet came joint 1st of 3, with Zap.');
    assert.equal(firstPlace(run({ Zap: 1, Blink: 1, Signet: 1 }), 'CPU'), '3 share it');
    assert.throws(() => overallSentence(run({ Zap: 1 })), /no overall place/);
});

test('always names the weakest measurement', () => {
    const of = (...cells) => rangeSentence({ signet: { CPU: cells } }, 'CPU');
    const small = { scenario: 'SmallEvents', metric: 'CliSpanCpuMsPerSec', place: [17, 2] };
    const moving = { scenario: 'EntitiesMoving20', metric: 'SrvSpanCpuMsPerSec', place: [1, 2] };
    assert.equal(of(moving, small), 'Signet was first, alone or with others, in 1 of 2 measurements. Its weakest: small events on the player’s device, joint 17th.');
    assert.equal(of(small), 'Signet was first in none of 1 measurements. Its weakest: small events on the player’s device, joint 17th.');
    assert.equal(of(moving, moving), 'Signet was first, alone or with others, in all 2 measurements.');
    assert.match(of(small, { scenario: 'Idle', metric: 'SrvSpanCpuMsPerSec', counts: 18, unsettled: true }), /nothing sent on the server, a reading that did not settle, counted as 18th\.$/);
    assert.throws(() => of({ ...small, scenario: 'NewScenario' }), /no words for "NewScenario"/);
});

test('a chart always has Signet and RemoteEvent, and marks what it leaves out', () => {
    const rows = Array.from({ length: 14 }, (_, index) => ({ name: `Lib${index + 1}`, value: index + 1, place: [index + 1, 1] }));
    rows[11].name = 'Signet';
    rows[13] = { name: 'RemoteEvent', value: 40, unsettled: true };
    const shown = drawn(rows);
    assert.deepEqual(shown.map(({ name }) => name), [...rows.slice(0, 8).map(({ name }) => name), 'Signet', 'RemoteEvent']);
    assert.deepEqual(shown.filter(({ skips }) => skips).map(({ name }) => name), ['Signet', 'RemoteEvent']);
    assert.equal(shown.at(-1).share, 1);
    assert.equal(shown[0].share, 1 / 40);
});

test('Signet’s other modes stand under it and take no place', () => {
    const rows = Array.from({ length: 9 }, (_, index) => ({ name: `Lib${index + 1}`, value: index + 1, place: [index + 1, 1] }));
    rows.push({ name: 'Signet', value: 10, place: [10, 1] }, { name: 'RemoteEvent', value: 11, place: [11, 1] });
    const shown = drawn(rows, [{ name: 'Signet (Off)', value: 22, place: [1, 1] }]);
    assert.deepEqual(shown.map(({ name }) => name), [...rows.slice(0, 8).map(({ name }) => name), 'Signet', 'Signet (Off)', 'RemoteEvent']);
    assert.deepEqual(shown.filter(({ mode }) => mode).map(({ name, share }) => [name, share]), [['Signet (Off)', 1]]);
    assert.deepEqual(shown.filter(({ skips }) => skips).map(({ name }) => name), ['Signet']);
    assert.deepEqual(withModes([{ name: 'Zap' }], [{ name: 'Signet (Off)' }]), [{ name: 'Zap' }]);
    const data = run({ Courier: 1, Signet: 2 });
    data.modes = [{ ...data.setups[0], name: 'Signet (Off)' }];
    assert.equal(overallSentence(data), 'Overall, Signet came 2nd of 2, behind Courier.');
    assert.equal(firstPlace(data, 'CPU'), 'Courier');
});

test('says what another mode let through, and only where it differs', () => {
    const data = { ...run({ Signet: 1, Zap: 2 }), settings: { replays: 1000 }, attacks: [resent([['Signet', 0, 173], ['Zap', 1000, 1000]], [['Signet (Off)', 558, 173], ['Signet (S2C signed)', 0, 173]])] };
    data.modes = ['Signet (Off)', 'Signet (S2C signed)'].map((name) => ({ ...data.setups[0], name }));
    assert.match(modeSentence(data, 'Signet (Off)'), /sent 1,000 more times .*: 558 got through with this mode and none with the default\. Both have the same place/);
    assert.equal(modeSentence(data, 'Signet (S2C signed)'), undefined);
    assert.deepEqual(attacksOf(data).map(({ signet, tally, others }) => [signet, tally, others]), [
        ['stopped', 'Stopped by 1 of 2.', ['Signet (Off): 558 copies got through.']],
        ['173 messages got through', 'Stopped by none of 2, limited by 1.', []],
    ]);
    data.modes[0] = { ...data.modes[0], places: { ...data.modes[0].places, Security: [2, 1] } };
    assert.doesNotMatch(modeSentence(data, 'Signet (Off)'), /same place/);
});

test('keeps the two ways to repeat a message apart', () => {
    const data = { ...run({ Signet: 1, Zap: 2, Red: 3 }), settings: { replays: 1000 }, attacks: [resent([['Red', 1000, 1000], ['Signet', 0, 173], ['Zap', 119, 110]], [['Signet (Off)', 558, 173]])] };
    const [raw, own] = repeatCharts(data).map(({ rows, modes }) => [...rows, ...modes].map(({ name, value, place }) => [place[0], name, value]));
    assert.deepEqual(raw, [[1, 'Signet', 0], [2, 'Zap', 119], [3, 'Red', 1000], [2, 'Signet (Off)', 558]]);
    assert.deepEqual(own, [[1, 'Zap', 110], [2, 'Signet', 173], [3, 'Red', 1000], [2, 'Signet (Off)', 173]]);
    assert.match(repeatSentence(data), /recognise those, and Signet stopped every copy\./);
    assert.match(repeatSentence({ ...data, attacks: [resent([['Zap', 119, 110]])] }), /recognise those, but none stopped every copy\./);
    assert.deepEqual(securityRows(data).map(({ name, stopped, measured, raw: copies, own: calls }) => [name, stopped, measured, copies, calls])[0], ['Signet', 1, 2, 0, 173]);
});

test('gives the reason where the first in security stopped no more attacks than others', () => {
    const clean = { id: 'CraftedValues', cutOff: [], rows: ['Signet', 'Zap', 'Red', 'Jolt'].map((name) => row(name, name === 'Jolt' ? { errors: 3 } : {})), modes: [] };
    const of = (places, ...copies) => securityReason({ ...run(places), settings: { replays: 1000 }, attacks: [clean, resent(copies.map(([name, own]) => [name, own, own]))] });
    assert.equal(of({ Signet: 1, Zap: 2, Red: 2, Jolt: 4 }, ['Signet', 173], ['Zap', 1000], ['Red', 1000], ['Jolt', 1]),
        '3 setups stopped 1 of the 3 attacks. Signet came first among them because only 173 of 1,000 repeated messages got through, against all 1,000 with each of the other 2.');
    assert.match(of({ Zap: 1, Signet: 2, Red: 3, Jolt: 4 }, ['Zap', 5], ['Signet', 173], ['Red', 900], ['Jolt', 1]), /Zap came first .* only 5 of 1,000 .* against 173 to 900 with each of the other 2\.$/);
    assert.match(of({ Zap: 1, Signet: 2, Jolt: 4 }, ['Zap', 9], ['Signet', 9], ['Jolt', 1]), /because less came of the attacks that got through\.$/);
    assert.equal(of({ Signet: 1, Zap: 1, Red: 1, Jolt: 4 }, ['Signet', 9], ['Zap', 9], ['Red', 9], ['Jolt', 1]), undefined);
    assert.equal(of({ Signet: 1, Zap: 2, Jolt: 4 }, ['Signet', 0], ['Zap', 9], ['Jolt', 1]), undefined);
});

test('counts an attack as stopped only if nothing came of it', () => {
    const attacks = [
        { id: 'CraftedValues', cutOff: [], rows: [row('Signet', { invalid: 1 }), row('Zap'), row('Red', { stallMs: 5 })], modes: [] },
        { id: 'RemoteSpyRefire', cutOff: ['Red'], rows: [row('Signet', { copies: 173, raw: 0, own: 173, place: [2, 1] }), row('Zap', { copies: 0, raw: 0, own: 0, place: [1, 1] })], modes: [] },
    ];
    const data = { ...run({ Signet: 1, Zap: 2, Red: 3 }), attacks };
    assert.deepEqual(attacksOf(data).map(({ tally, signet }) => [tally, signet]), [
        ['Stopped by 1 of 3.', '1 wrong value got through'],
        ['Stopped by 2 of 2.', 'stopped'],
        ['Stopped by 1 of 2, limited by 1.', '173 messages got through'],
    ]);
    assert.deepEqual(securityRows(data).map(({ name, stopped, measured }) => [name, stopped, measured]), [['Signet', 1, 3], ['Zap', 3, 3], ['Red', 0, 1]]);
    assert.match(cutOffSentence(data), /^Red had already cut its player off/);
    assert.equal(cutOffSentence({ attacks: attacks.slice(0, 1) }), undefined);
});

test('the run on the page has words for all that it holds', () => {
    for (const { id } of CATEGORIES) {
        assert.ok(categorySentence(real, id) && rangeSentence(real, id));
        if (id !== 'Security') assert.equal(chartsOf(real, id).length, 2);
    }
    assert.equal(workloads(real).split(/, | and /).length, real.workloads);
    assert.equal(real.modes.length, 2);
    for (const { modes } of [...real.charts, ...real.attacks]) assert.deepEqual(modes.map(({ name }) => name), real.modes.map(({ name }) => name));
    for (const { name } of real.modes) assert.doesNotMatch(String(modeSentence(real, name)), /NaN|undefined \w/);
    assert.ok(attacksOf(real).length && sureSentences(real).length);
});
