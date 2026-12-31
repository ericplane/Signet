// The bad connection on the home page, as SignetTest's network plays it
// (testkit/MockNet.luau, testkit/Rng.luau): the same seed gives the same luck.
// line.test.mjs compares it with what arrived in the simulator
// (docgen/record-home.luau).

export const DELIVERIES = ['Reliable', 'Unreliable', 'Latest'];
/** The server fires every second frame, for 1.2 seconds. */
export const EVENTS = 36, EVERY = 2;
/** Seconds until a lost reliable message is sent again. */
export const RESEND = 0.3;
const FRAME = 1 / 60;
const HANDSHAKE = 8; // the draws that joining takes

function randomOf(seed) {
    const state = [];
    for (let i = 0, x = seed; i < 4; i += 1) {
        x = x + 0x9e3779b9 >>> 0;
        // The products are rounded to a double before the remainder, as in Luau.
        let z = ((x ^ x >>> 16) >>> 0) * 0x85ebca6b % 2 ** 32;
        z = ((z ^ z >>> 13) >>> 0) * 0xc2b2ae35 % 2 ** 32;
        state.push((z ^ z >>> 16) >>> 0);
    }
    const turn = (value, by) => value << by | value >>> 32 - by;
    return () => {
        let [a, b, c, d] = state;
        const drawn = Math.imul(turn(Math.imul(b, 5), 7), 9) >>> 0;
        const t = b << 9;
        c ^= a; d ^= b; b ^= c; a ^= d; c ^= t; d = turn(d, 11);
        state.splice(0, 4, a, b, c, d);
        return drawn / 2 ** 32;
    };
}

/**
 * What becomes of each event: the frame it is fired in, and the frame it arrives in.
 * `fate` is 'arrived', 'resent' (lost once), 'held' (behind one that was), 'lost' or
 * 'stale' (a newer one was there first).
 */
export function send(delivery, { latency, jitter, loss }, seed) {
    const random = randomOf(seed);
    for (let i = 0; i < HANDSHAKE; i += 1) random();
    const events = [];
    let last = 0; // when the reliable message before arrives
    for (let i = 0; i < EVENTS; i += 1) {
        const sent = i * EVERY;
        const event = { index: i + 1, sent, at: undefined, fate: 'arrived' };
        const now = sent * FRAME;
        if (delivery === 'Reliable') {
            let at = now + latency + random() * jitter;
            if (random() < loss) {
                at += RESEND;
                event.fate = 'resent';
            }
            if (last > at) event.fate = event.fate === 'resent' ? 'resent' : 'held';
            event.at = last = Math.max(at, last);
        } else if (random() < loss) {
            event.fate = 'lost';
        } else {
            random(); // the draw for a duplicate, which this line never has
            event.at = now + latency + random() * jitter;
            random(); // the draw for a delay, which this line never has
        }
        event.arrives = event.at === undefined ? undefined : Math.ceil(event.at / FRAME - 1e-9);
        events.push(event);
    }
    if (delivery === 'Latest') {
        let newest = 0;
        for (const event of events.filter(({ at }) => at !== undefined).sort((a, b) => a.at - b.at)) {
            if (event.index < newest) event.fate = 'stale';
            else newest = event.index;
        }
    }
    return events;
}

/** The events that reach the listener, in the order in which they do. */
export const heard = (events) => events.filter(({ fate }) => fate !== 'lost' && fate !== 'stale').sort((a, b) => a.at - b.at || a.index - b.index);
