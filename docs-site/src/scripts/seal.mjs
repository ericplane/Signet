// The frames on the home page, sealed and checked as src/Security/Frame.luau does it,
// with one-time keys from ChaCha8 and a Poly1305 tag. The keys belong to three
// simulated sessions. seal.test.mjs compares every frame and every answer with what the
// library did (docgen/record-home.luau).

/**
 * The session's key for what the client sends, and the number that stands for `Hit` in
 * that session.
 */
export const SESSIONS = [
    { key: 'ae5777c9e02c9c35b42d88a3d3ab587306415bec377d833418af5c323f1b5f2d', id: 0x14 },
    { key: 'd4602406aee6ce2323d84e201325570e202a06fab38580a95f0cebd426549114', id: 0x6b },
    { key: '74c3815abccf6bf09e8a647adb4f94bc540fa34b47afdf4d3facce48206ba998', id: 0x5b },
];
const HANDSHAKE = 1; // the frames that a client has sent when it is ready

/** What the client fires, in turn: the third block of docgen/gloss/home.md. */
export const HITS = [
    { target: 7, weapon: 'bow', charge: 0.8 },
    { target: 12, weapon: 'sword', charge: 1 },
    { target: 7, weapon: 'staff', charge: 0.2 },
    { target: 260, weapon: 'bow', charge: 0.4 },
];
const WEAPONS = ['sword', 'bow', 'staff'];

/** What each byte of a frame belongs to. */
export const FIELDS = ['number', 'event', 'weapon', 'charge', 'target', 'target', 'seal', 'seal', 'seal', 'seal'];
const TAG = 6; // where the seal starts

const STRIKE = 8, QUARANTINE = 32; // Const.Points.High, Const.Violation.QuarantineAt

const bytesOf = (hex) => hex.match(/../g).map((byte) => parseInt(byte, 16));
const wordsOf = (bytes) => bytes.length === 0 ? [] : Array.from({ length: bytes.length / 4 }, (_, i) => (bytes[4 * i] | bytes[4 * i + 1] << 8 | bytes[4 * i + 2] << 16 | bytes[4 * i + 3] << 24) >>> 0);
const numberOf = (bytes) => bytes.reduceRight((sum, byte) => sum << 8n | BigInt(byte), 0n);

/** The first block of ChaCha8 for a nonce, as 64 bytes. */
function chacha8(key, nonce) {
    const start = [0x61707865, 0x3320646e, 0x79622d32, 0x6b206574, ...wordsOf(bytesOf(key)), 0, ...nonce];
    const x = Uint32Array.from(start);
    const turn = (a, b, c, d) => {
        for (const [left, right] of [[16, 12], [8, 7]]) {
            x[a] += x[b]; x[d] ^= x[a]; x[d] = x[d] << left | x[d] >>> 32 - left;
            x[c] += x[d]; x[b] ^= x[c]; x[b] = x[b] << right | x[b] >>> 32 - right;
        }
    };
    for (let round = 0; round < 4; round += 1) {
        for (let i = 0; i < 4; i += 1) turn(i, 4 + i, 8 + i, 12 + i);
        for (let i = 0; i < 4; i += 1) turn(i, 4 + (i + 1) % 4, 8 + (i + 2) % 4, 12 + (i + 3) % 4);
    }
    return [...x].flatMap((word, i) => [0, 8, 16, 24].map((shift) => (word + start[i]) >>> shift & 255));
}

/**
 * The four bytes that Signet puts behind a payload: only who has the session's key can
 * make them.
 */
export function sealOf(session, number, payload) {
    // One block keys three frames; each takes 20 bytes of it.
    const block = chacha8(session.key, [Math.floor(number / 3), 1, 0x4e455453]);
    const key = block.slice(number % 3 * 20, number % 3 * 20 + 20);
    const r = numberOf(key.slice(0, 16)) & 0x0ffffffc0ffffffc0ffffffc0fffffffn;
    const padded = [...payload, ...Array(-payload.length & 15).fill(0), ...Array(8).fill(0), payload.length & 255, payload.length >> 8, ...Array(6).fill(0)];
    let sum = 0n;
    for (let at = 0; at < padded.length; at += 16) {
        sum = (sum + numberOf(padded.slice(at, at + 16)) + (1n << 128n)) * r % ((1n << 130n) - 5n);
    }
    const tag = Number(BigInt.asUintN(32, sum + numberOf(key.slice(16))));
    return [0, 8, 16, 24].map((shift) => tag >>> shift & 255);
}

function read([weapon, charge, low, high]) {
    return { target: low + high * 256, weapon: WEAPONS[weapon], charge: Math.round(charge / 255 * 1000) / 1000 };
}

/** One client and its server, right after the handshake. */
export function connect(which = 0) {
    return { ...SESSIONS[which], sent: HANDSHAKE, seen: HANDSHAKE, score: 0, isQuarantined: false };
}

/** The client's next frame. */
export function fire(session) {
    const hit = HITS[(session.sent - HANDSHAKE) % HITS.length];
    const number = session.sent += 1;
    const payload = [session.id, WEAPONS.indexOf(hit.weapon), Math.round(hit.charge * 255), hit.target & 255, hit.target >> 8];
    return [number & 255, ...payload, ...sealOf(session, number, payload)];
}

/**
 * What the server does with a frame that arrives. `expected` is the seal it makes
 * itself, if it gets that far.
 */
export function arrive(session, frame) {
    if (session.isQuarantined) return { ignored: true };
    let ahead = (frame[0] - session.seen) & 255;
    if (ahead > 128) ahead -= 256;
    const number = session.seen + ahead;
    const refuse = (violation, expected) => {
        session.score += STRIKE;
        session.isQuarantined = session.score >= QUARANTINE;
        return { violation, number, expected, score: session.score, quarantined: session.isQuarantined };
    };
    if (number <= session.seen) return refuse('Replay');
    const expected = sealOf(session, number, frame.slice(1, TAG));
    if (expected.some((byte, i) => byte !== frame[TAG + i])) return refuse('Mac', expected);
    session.seen = number;
    return { ran: read(frame.slice(2, TAG)), number, expected };
}

/** The frame with one bit of the byte at `index` changed. */
export const changed = (frame, index) => frame.map((byte, i) => (i === index ? byte ^ 1 : byte));
