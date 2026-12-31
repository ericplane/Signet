// The frame on the home page. The client seals it, someone on its way may change it,
// and the server makes its own seal and compares the two. What the frame holds and what
// the server answers comes from seal.mjs, which does what Signet does. This file shows
// it. A press on a byte changes one bit of it.
import { arrive, changed, connect, FIELDS, fire, HITS, SESSIONS } from './seal.mjs';
import { highlight } from '../luau.mjs';
import { forged, tally } from './pen.mjs';

type Answer = { ran?: { target: number; weapon: string; charge: number }; violation?: string; number?: number; expected?: number[]; score?: number; ignored?: boolean };

const demo = document.getElementById('seal-demo')!;
const isStill = matchMedia('(prefers-reduced-motion: reduce)');
const find = <T extends Element>(selector: string) => demo.querySelector<T>(selector)!;
const all = <T extends Element>(selector: string) => [...demo.querySelectorAll<T>(selector)];
const tiles = all<HTMLButtonElement>('.byte');
const hint = find<HTMLElement>('.slip-hint');
const slip = find<HTMLElement>('.slip');
const fireButton = find<HTMLButtonElement>('.call-fire'), copyButton = find<HTMLButtonElement>('.slip-again'), rejoinButton = find<HTMLButtonElement>('.call-rejoin');

const FLIGHT = 480; // milliseconds that a frame is on its way
const HINT = hint.textContent!;
const HINTS: Record<string, string> = {
    number: 'Counts every frame, so a copy is noticed.',
    event: 'Stands for Hit, in this session only.',
    weapon: 'One of three strings, sent as one byte.',
    charge: 'In steps of 1/255, so it fits one byte.',
    target: 'A t.U16 takes two bytes.',
    seal: 'Made from the rest, with this session’s key.',
};

let which = 0;
let session = connect(which);
let sealed = fire(session); // the frame as the client sealed it
let frame = sealed; // and as it is now
let number = session.sent;
let isTaken = arrive(session, frame).ran !== undefined; // the server has it, so another change needs another frame
let isTouched = false;
let timers: ReturnType<typeof setTimeout>[] = [];

const hex = (byte: number) => byte.toString(16).padStart(2, '0');
const list = new Intl.ListFormat('en');
const codeOf = ({ target, weapon, charge }: { target: number; weapon: string; charge: number }) => `target = ${target}, weapon = "${weapon}", charge = ${charge}`;

function again(element: Element, name: string) {
    element.classList.remove(name);
    void element.getBoundingClientRect(); // starts the animation again
    element.classList.add(name);
}

/** A frame that is still on its way does not arrive. */
function stop() {
    timers.forEach(clearTimeout);
    timers = [];
}

function showFrame() {
    tiles.forEach((tile, i) => {
        const isChanged = frame[i] !== sealed[i];
        tile.querySelector('.byte-print')!.textContent = hex(sealed[i]);
        tile.querySelector('.byte-says')!.textContent = `${hex(frame[i])} ${FIELDS[i]}${isChanged ? `, was ${hex(sealed[i])}` : ''}`;
        if (tile.classList.toggle('is-changed', isChanged) !== (tile.getAttribute('aria-pressed') === 'true')) tile.querySelector('.pen')!.innerHTML = isChanged ? forged(hex(frame[i]), i) : '';
        tile.setAttribute('aria-pressed', String(isChanged));
    });
}

function changes() {
    const names = [...new Set(FIELDS.filter((_, i) => frame[i] !== sealed[i]))];
    if (names.length === 0) return '';
    const text = names.length > 2 ? 'the frame' : list.format(names.map((name) => (['seal', 'number', 'event'].includes(name) ? `the ${name}` : name)));
    return `${text[0].toUpperCase()}${text.slice(1)} changed on the way`;
}

function words(answer: Answer, wasRefused: boolean) {
    if (answer.ran) return wasRefused ? `The seals match. The refused frame did not use up number ${number}.` : `The seals match and number ${number} is new.`;
    if (answer.violation === 'Replay') return answer.number === number ? `The seal is good, but number ${number} was here before.` : `The frame now says number ${answer.number}, and that was here before.`;
    return `${changes()}, so the server’s own seal comes out different.`;
}

/** The client can fire, or only join again. */
function offer(isQuarantined: boolean) {
    fireButton.hidden = isQuarantined;
    rejoinButton.hidden = !isQuarantined;
}

/** The frame reaches the server. */
function land(wasRefused: boolean) {
    const answer: Answer = arrive(session, frame);
    demo.dataset.state = answer.ran ? 'accepted' : session.isQuarantined ? 'quarantined' : answer.violation === 'Replay' ? 'used' : 'refused';
    if (answer.ran) isTaken = true;
    // The server makes a seal only when it has not seen the number yet.
    find<HTMLElement>('.own-seal').hidden = !answer.expected;
    if (answer.expected) find('.own-seal b').textContent = answer.expected.map(hex).join(' ');
    find('.answer-why').textContent = words(answer, wasRefused);
    find('.answer-ran').textContent = answer.ran ? `Ran with ${codeOf(answer.ran)}` : 'Did not run';
    const strikes = session.score / 8;
    const strikesText = strikes === 0 ? '' : session.isQuarantined ? `${strikes} strikes: quarantined` : `${strikes} strike${strikes === 1 ? '' : 's'}`;
    if (find('.strikes span').textContent !== strikesText) {
        find('.strikes svg').innerHTML = tally(strikes);
        find<SVGElement>('.strikes svg').style.marginRight = `${(strikes - 4) * 0.4}rem`;
    }
    find('.answer-strikes').textContent = strikesText;
    find('.strikes span').innerHTML = strikesText.replace(/:.*/, '<i>$&</i>'); // a phone has no room for the rest
    for (const line of all('[data-part="handler"]')) {
        if (answer.ran) again(line, 'is-lit');
        else line.classList.remove('is-lit');
    }
    const hadFocus = document.activeElement === copyButton;
    copyButton.disabled = session.isQuarantined;
    offer(session.isQuarantined);
    if (session.isQuarantined && hadFocus) rejoinButton.focus();
    for (const tile of tiles) tile.setAttribute('aria-disabled', String(session.isQuarantined));
    point();
}

/** The client seals its next hit, and it leaves. */
function next() {
    stop();
    find('.call-code').innerHTML = highlight(`combat.Hit.Fire({ ${codeOf(HITS[(session.sent - 1) % HITS.length])} })`);
    sealed = frame = fire(session);
    number = session.sent;
    isTaken = false;
    showFrame();
    demo.classList.remove('has-copy');
    again(slip, 'is-new');
    demo.dataset.state = 'flying';
}

function after(ms: number, act: () => void) {
    if (isStill.matches) act();
    else timers.push(setTimeout(act, ms));
}

function send() {
    next();
    after(FLIGHT, () => land(false));
}

let isChanging = false; // a new frame is on its way, and the bytes that were pressed change on it
let pressed = new Set<number>();
function change(index: number) {
    if (session.isQuarantined) return;
    if (demo.dataset.state === 'flying' || isTaken) {
        if (demo.dataset.state !== 'flying') next();
        if (!isChanging) pressed = new Set();
        stop();
        isChanging = true;
        if (!pressed.delete(index)) pressed.add(index);
        after(FLIGHT, () => {
            isChanging = false;
            for (const i of pressed) frame = changed(frame, i);
            showFrame();
            land(false);
        });
        return;
    }
    frame = changed(frame, index);
    showFrame();
    demo.classList.remove('has-copy');
    land(true);
}

const act = (button: HTMLElement, run: () => void) => button.addEventListener('click', () => {
    isTouched = true;
    run();
});
tiles.forEach((tile, index) => act(tile, () => change(index)));
act(fireButton, () => { isChanging = false; send(); });
act(copyButton, () => {
    if (demo.dataset.state === 'flying') return;
    again(demo, 'has-copy');
    land(false);
});
act(rejoinButton, () => {
    which = (which + 1) % SESSIONS.length;
    session = connect(which);
    offer(false);
    fireButton.focus();
    send();
});

// A byte, and the line of the definition that it comes from.
function point(field?: string) {
    hint.textContent = (field && HINTS[field]) ?? (session.isQuarantined ? 'The server reads no more.' : HINT);
    for (const line of all('[data-part]')) line.classList.toggle('is-pointed', line.dataset.part === field);
}
for (const tile of tiles) {
    tile.addEventListener('pointerenter', () => point(tile.dataset.field));
    tile.addEventListener('pointerleave', () => point());
    tile.addEventListener('focus', () => { if (tile.matches(':focus-visible')) point(tile.dataset.field); });
    tile.addEventListener('blur', () => point());
}
for (const button of [...tiles, fireButton, copyButton]) button.disabled = false;

// Shows once by itself what a seal is for, unless somebody has already pressed
// something: first a hit whose target changes on its way, then the same hit as it was.
if (!isStill.matches && 'IntersectionObserver' in window) {
    const observer = new IntersectionObserver(([{ isIntersecting }]) => {
        if (!isIntersecting) return;
        observer.disconnect();
        const step = (ms: number, run: () => void) => setTimeout(() => { if (!isTouched && !document.hidden) run(); }, ms);
        step(2200, () => change(4));
        step(6200, () => { if (!isTaken) change(4); });
    }, { threshold: 0.6 });
    observer.observe(slip);
}
