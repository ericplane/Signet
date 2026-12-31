// What is written on the slip by hand: a changed byte, the line through the printed
// one, and the strokes of the tally. Each digit is drawn in a box of 10 by 16.
const DIGITS = {
    0: 'M5.6 1.6C2.6 1.4 1 5 1.2 9C1.4 13 3 15 5 14.8C8 14.5 9 10.5 8.8 7C8.6 3.5 7 1 4.6 2',
    1: 'M2.4 4.8L5.6 1.5C5.4 6 5 10.5 4.8 15',
    2: 'M1.5 4.5C2 1.5 7.5 .5 8 4C8.4 7.5 3.5 11.5 1.2 14.6C4 13.6 6.5 14.8 9 14',
    3: 'M1.8 2.6C4 .8 8 1.4 7.6 4.2C7.3 6.4 5 7.2 3.6 7.3C6.5 7 9 8.6 8.4 11.4C7.8 14.6 3.5 15.6 1 13.4',
    4: 'M3.4 1.5C2.8 4.5 1.8 7 1 9.6C3.8 9 6.4 9.4 9.4 8.8M7.2 5.2C6.8 8.6 6.4 12 6.2 15.4',
    5: 'M8.6 1.4L3 2C2.7 3.8 2.3 5.4 2 7C5 5.4 8.6 7 8.4 10.4C8.2 14.2 4 15.8 1 13.6',
    6: 'M7.4 1.2C4 3.2 1.4 7 1.4 10.8C1.4 14.2 4.2 15.4 6.4 14C9 12.2 8.4 8.2 5.6 8C3.6 7.9 2 9.4 1.6 11',
    7: 'M1.2 2.4C4 1.8 6.4 2.2 9 1.6C6.6 5.6 4.8 10 3.8 15M2.8 8.6L7.6 7.8',
    8: 'M7.6 3.2C6 .8 2.2 1.4 2.4 4.2C2.6 7 8.2 8 8.2 11.4C8.2 15 2 15.8 1.6 12C1.3 8.6 7 7 7.8 2.8',
    9: 'M8 4.6C6.8 1 2 1.6 1.8 5C1.6 8.4 6.4 8.8 8 5.2C8.2 8.6 7.4 12 6 15.4',
    a: 'M7.6 7.4C5 5.4 1.4 7.6 1.4 11C1.4 15 6 15.4 7.4 10.2C7.6 9 7.8 8 7.8 7C7.4 9.8 7.2 13 9 14.6',
    b: 'M2.6 1C2.2 5.6 1.8 10 1.8 14.4C2 10 4 7.6 6.2 7.8C8.8 8 9 14 5.4 14.8C3.8 15 2.4 14.4 1.8 13',
    c: 'M8 8.2C6 5.8 1.6 7.4 1.4 11C1.2 14.8 5.4 16 8.6 13',
    d: 'M7.2 8.4C5 6.2 1.4 8 1.2 11.4C1 15.4 6 15.6 7.4 10.4C8 7 8.2 4 8.4 1C8 5.6 7.4 10.6 8.8 14.6',
    e: 'M1.6 11C4.4 11.2 7.8 10.2 7.6 8.2C7.2 5.8 1.6 7 1.4 11.2C1.2 15.2 5.8 16 8.8 12.8',
    f: 'M8.2 2.4C6.4 .4 4.4 1.8 4.2 4.6C4 8.2 3.6 11.8 3.2 15.4M1 8C3.4 7.4 5.4 7.6 7.6 7',
};
const LINES = ['M-13 3C-5 -3 4 2 14 -4', 'M-14 1C-6 3 3 -3 13 -2', 'M-12 4C-4 1 5 1 15 -5'];
const TALLY = ['M4 2C3.4 7 3.6 12 2.6 18', 'M10 1C9.8 7 9 11 9.2 17', 'M16.4 2.4C15.6 7 15.8 13 14.8 18.4', 'M22.4 .8C22 6 21.4 11 21.2 17.4'];

const stroke = (path, turn = '') => `<path pathLength="1" d="${path}"${turn && ` transform="${turn}"`}/>`;

/**
 * A byte that somebody changed, around the middle of the printed one: a line through
 * that, and the new value above it.
 */
export function forged(hex, index) {
    const [first, second] = [...hex].map((digit) => DIGITS[digit]);
    const lean = [-5, 3, -2][index % 3];
    return stroke(LINES[index % 3]) + `<g transform="translate(-8 -31) rotate(${lean} 10 8)">${stroke(first)}${stroke(second, 'translate(11.5 .6)')}</g>`;
}

export const tally = (count) => TALLY.slice(0, count).map((path) => stroke(path)).join('');
