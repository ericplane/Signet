import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { DELIVERIES, heard, send } from './line.mjs';
import { START, view } from './line-view.mjs';

// docgen/record-home.luau writes this file: which event of the server reached the
// client's listener, and in which frame.
const { lines } = JSON.parse(readFileSync(new URL('./recorded.json', import.meta.url), 'utf8'));
const home = readFileSync(new URL('../../../docgen/gloss/home.md', import.meta.url), 'utf8');

test('loses, delays and drops what the simulator does, to the frame', () => {
    for (const { delivery, seed, got, ...conditions } of lines) {
        const events = heard(send(delivery, conditions, seed));
        assert.deepEqual(events.map(({ index, arrives }) => [index, arrives]), got, `${delivery}, seed ${seed}, ${JSON.stringify(conditions)}`);
    }
});

test('the recordings show every fate under every delivery', () => {
    const fates = (delivery) => [...new Set(lines.filter((line) => line.delivery === delivery).flatMap(({ seed, ...conditions }) => send(delivery, conditions, seed).map(({ fate }) => fate)))].sort().join(' ');
    assert.deepEqual(DELIVERIES.map(fates), ['arrived held resent', 'arrived lost', 'arrived lost stale']);
});

test('starts with the code that is type-checked, and with a recorded connection', () => {
    assert.ok(home.replaceAll('\r\n', '\n').includes(view(START).code));
    assert.ok(lines.some(({ seed, latency, loss }) => seed === START.seed && latency === START.lag / 1000 && loss === START.loss / 100));
});
