// What <signet-line> shows for a connection. The page is built with the first one, and
// signet-line.ts draws the others.
import { DELIVERIES, EVENTS, heard, RESEND, send } from './line.mjs';

export const START = { lag: 100, loss: 10, seed: 13 };
export const WIDTH = 360, HEIGHT = 46;
const TOP = 3, BOTTOM = HEIGHT - 4;
const SECONDS = 1.85, FPS = 60;

export const ENDS = `M0 ${TOP}H${WIDTH}M0 ${BOTTOM}H${WIDTH}`;

const x = (seconds) => (seconds / SECONDS * WIDTH).toFixed(1);
const line = (name, from, to, share = 1) => `<path class="${name}" d="M${x(from)} ${TOP}L${x(from + (to - from) * share)} ${(TOP + (BOTTOM - TOP) * share).toFixed(1)}"/>`;

function lines(events, { latency, jitter }) {
    const lost = (from) => line('is-lost', from, from + latency + jitter / 2, 0.5);
    return events.map(({ sent, at, fate }) => {
        const from = sent / FPS;
        if (fate === 'lost') return lost(from);
        if (fate === 'resent') return lost(from) + line('is-late', from + RESEND, at);
        return line(fate === 'held' ? 'is-late' : `is-${fate}`, from, at, fate === 'stale' ? 0.86 : 1);
    }).join('');
}

function facts(delivery, events) {
    const got = heard(events);
    const count = got.length === EVENTS ? `All ${EVENTS} arrive` : `${got.length} of ${EVENTS} arrive`;
    if (delivery === 'Reliable') {
        const slowest = Math.max(...got.map(({ at, sent }) => at - sent / FPS));
        return `${count}, in order. Slowest: ${Math.round(slowest * 1000)} ms.`;
    }
    if (delivery === 'Latest') return `${count}, never out of order.`;
    let newest = 0, overtaken = 0;
    for (const { index } of got) {
        if (index < newest) overtaken += 1;
        newest = Math.max(newest, index);
    }
    return `${count}, ${overtaken === 0 ? 'in order this time' : `${overtaken} after a newer one`}.`;
}

export function view({ lag, loss, seed }) {
    const conditions = { latency: lag / 1000, jitter: lag / 2000, loss: loss / 100 };
    return {
        lanes: DELIVERIES.map((delivery) => {
            const events = send(delivery, conditions, seed);
            return { delivery, lines: lines(events, conditions), facts: facts(delivery, events) };
        }),
        code: `local sim = SignetTest.Loopback(Combat, {\n\tSeed = ${seed},\n\tConditions = { Latency = ${conditions.latency}, Jitter = ${conditions.jitter}, Loss = ${conditions.loss}, Resend = ${RESEND} },\n})`,
    };
}
