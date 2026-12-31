import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { arrive, connect, FIELDS, fire, HITS, SESSIONS } from './seal.mjs';

// docgen/record-home.luau writes this file: frames off the simulated wire, and what the
// server did with each one that arrived.
const { plays } = JSON.parse(readFileSync(new URL('./recorded.json', import.meta.url), 'utf8'));
const home = readFileSync(new URL('../../../docgen/gloss/home.md', import.meta.url), 'utf8');
const hex = (frame) => frame.map((byte) => byte.toString(16).padStart(2, '0')).join('');
const bytes = (text) => text.match(/../g).map((byte) => parseInt(byte, 16));

test('the page has the keys of the recorded sessions', () => {
    assert.deepEqual([...new Set(plays.map(({ key }) => key))], SESSIONS.map(({ key }) => key));
});

test('seals what the library seals, and answers what its server answers', () => {
    const answers = { ran: 0, Mac: 0, Replay: 0, ignored: 0 };
    for (const { key, last, steps } of plays) {
        const session = connect(SESSIONS.findIndex((one) => one.key === key));
        session.sent = session.seen = last;
        for (const step of steps) {
            if (step.act === 'fire') {
                assert.equal(hex(fire(session)), step.frame);
                continue;
            }
            const answer = arrive(session, bytes(step.frame));
            for (const name of ['ran', 'violation', 'score', 'quarantined', 'ignored']) assert.deepEqual(answer[name], step[name], `${name} of ${step.frame}`);
            answers[step.violation ?? (step.ran ? 'ran' : 'ignored')] += 1;
        }
    }
    assert.ok(Object.values(answers).every((count) => count >= 6), JSON.stringify(answers));
});

test('every byte of a frame was changed once, and refused', () => {
    const refused = new Set();
    let sealed;
    for (const { act, frame, violation } of plays.flatMap(({ steps }) => steps)) {
        if (act === 'fire') sealed = bytes(frame);
        else if (violation) bytes(frame).forEach((byte, i) => byte !== sealed[i] && refused.add(i));
    }
    assert.equal(refused.size, FIELDS.length);
});

test('fires what the code on the page fires', () => {
    const fired = [...home.matchAll(/^combat\.Hit\.Fire\(\{ target = (\d+), weapon = "(\w+)", charge = ([\d.]+) \}\)$/gm)];
    assert.deepEqual(fired.map(([, target, weapon, charge]) => ({ target: Number(target), weapon, charge: Number(charge) })), HITS);
});
