// The words of the benchmark page (src/pages/benchmark.astro). Every sentence that
// names a place or a number is made here from src/data/benchmark.json, which
// bench/tools/site_data.py writes, so a new run needs no change to the text.

export const CATEGORIES = [
    { id: 'Bandwidth', name: 'Bandwidth', anchor: 'bandwidth' },
    { id: 'CPU', name: 'CPU', anchor: 'cpu' },
    { id: 'Latency', name: 'Latency', anchor: 'latency' },
    { id: 'Security', name: 'Security', anchor: 'security' },
    { id: 'StateSync', name: 'State sync', anchor: 'state-sync' },
];
export const COUNTED = CATEGORIES.filter(({ id }) => id !== 'StateSync');

const SCENARIOS = {
    EntitiesMoving20: 'moving characters',
    EntitiesMoving60: 'moving characters every frame',
    SmallEvents: 'small events',
    SmallEventsStress: 'a flood of small events',
    Booleans: 'on/off values',
    MixedStrings: 'profiles with short texts',
    Burst: 'bursts of small events',
    Idle: 'nothing sent',
    StateCrowd: 'a moving crowd',
    StateKeyed: 'a table of records',
    CraftedValues: 'forbidden values',
    RemoteSpyRefire: 'a repeated message',
    MalformedCalls: 'garbage calls',
    OversizedCalls: 'oversized calls',
    NestedBombs: 'nested data bombs',
};
// What a measurement adds to the name of its scenario, where a category has more than
// one of them.
const METRICS = {
    SrvSpanCpuMsPerSec: ' on the server',
    CliSpanCpuMsPerSec: ' on the player’s device',
    LatP50Ms: ' (typical delay)',
    LatP99Ms: ' (slowest 1 in 100)',
    StateAgeMeanMs: ' (mean age)',
    StateAgeP99Ms: ' (oldest 1 in 100)',
    StateConvergeMs: ' (time to catch up)',
    StateKBps: ' (traffic)',
    StateCrowdKBps: ' (traffic)',
    StateSrvCpuMsPerSec: ' (server CPU)',
};

const known = (table, key) => {
    if (!(key in table)) throw new Error(`src/scripts/benchmark.mjs has no words for "${key}".`);
    return table[key];
};

export const count = (value) => value.toLocaleString('en-US');
export const list = (names) => (names.length < 2 ? names.join('') : `${names.slice(0, -1).join(', ')} and ${names.at(-1)}`);
export const day = (date) => new Date(`${date}T00:00:00Z`).toLocaleDateString('en-GB', { day: 'numeric', month: 'long', year: 'numeric', timeZone: 'UTC' });

export function ordinal(place) {
    const whole = Math.round(place);
    const teen = whole % 100 > 10 && whole % 100 < 14;
    return `${whole}${(!teen && { 1: 'st', 2: 'nd', 3: 'rd' }[whole % 10]) || 'th'}`;
}

/** "2nd", or "joint 1st" where others have the same place. */
export const placeName = ([place, sharing]) => (sharing > 1 ? 'joint ' : '') + ordinal(place);

/**
 * The same in a narrow cell: "2", or "=1" where others share it. A mode of Signet that
 * is not ranked has it in brackets.
 */
export const placeCell = (place, mode) => (place ? bracketed((place[1] > 1 ? '=' : '') + place[0], mode) : '–');
export const bracketed = (text, mode) => (mode ? `(${text})` : text);

/** A figure with the digits that a reader can use: 197, 39.7, 2.55. */
export function figure(value) {
    if (value === undefined) return '–';
    const size = Math.abs(value);
    if (Number.isInteger(value) || size >= 100) return count(Math.round(value));
    return value.toFixed(size >= 10 ? 1 : 2);
}

export const signetOf = (data) => {
    const signet = data.setups.find(({ name }) => name === 'Signet');
    if (!signet?.place) throw new Error('Signet has no overall place in src/data/benchmark.json.');
    return signet;
};
/**
 * The rows with Signet's other modes under Signet's own. They are marked, as they take
 * no place from anybody.
 */
export const withModes = (rows, modes) => rows.flatMap((row) => (row.name === 'Signet' ? [row, ...modes.map((mode) => ({ ...mode, mode: true }))] : [row]));
const placeIn = (setup, category) => (category ? setup.places[category] : setup.place);
const leaders = (data, category) => data.setups.filter((setup) => placeIn(setup, category)?.[0] === 1).map(({ name }) => name);

/** Who came first, short enough for one cell: names, or how many share it. */
export function firstPlace(data, category) {
    const names = leaders(data, category);
    if (names.length < 3) return list(names);
    return `${names.length} share it`;
}

/** Signet's overall place in one sentence, with who is ahead or next. */
export function overallSentence(data) {
    const signet = signetOf(data);
    const [place, sharing] = signet.place;
    const start = `Overall, Signet came ${placeName(signet.place)} of ${data.setups.length}`;
    const others = data.setups.filter(({ name, place: its }) => its && name !== 'Signet');
    if (sharing > 1) return `${start}, level with ${list(others.filter((setup) => setup.place[0] === place).map(({ name }) => name))}.`;
    const ahead = others.filter((setup) => setup.place[0] < place).map(({ name }) => name);
    if (!ahead.length) return `${start}, ahead of ${others[0].name}.`;
    return ahead.length < 4 ? `${start}, behind ${list(ahead)}.` : `${start}. ${list(leaders(data))} came first.`;
}

/** Signet's place in a category, and who came first there. */
export function categorySentence(data, category) {
    const place = signetOf(data).places[category];
    if (!place) return `Signet has no place here, of ${data.setups.length}.`;
    const names = leaders(data, category);
    const start = `Signet came ${placeName(place)} of ${data.setups.length}`;
    if (place[0] > 1) return `${start}. ${names.length < 4 ? `${list(names)} came first` : `${names.length} setups share the first place`}.`;
    return names.length < 2 ? `${start}.` : `${start}, with ${names.length < 5 ? list(names.filter((name) => name !== 'Signet')) : `${names.length - 1} others`}.`;
}

const cellName = ({ scenario, metric }) => known(SCENARIOS, scenario) + (metric in METRICS ? METRICS[metric] : '');
const cellPlace = ({ place, counts }) => (place ? place[0] : counts);

/**
 * How often Signet was first in a category's measurements, and where it did worst. The
 * page always names the worst.
 */
export function rangeSentence(data, category) {
    const cells = data.signet[category];
    const first = cells.filter((cell) => cell.place?.[0] === 1).length;
    const worst = cells.reduce((a, b) => (cellPlace(b) > cellPlace(a) ? b : a));
    if (first === cells.length) return `Signet was first, alone or with others, in all ${cells.length} measurements.`;
    const start = first ? `Signet was first, alone or with others, in ${first} of ${cells.length} measurements.` : `Signet was first in none of ${cells.length} measurements.`;
    const how = worst.unsettled ? `a reading that did not settle, counted as ${ordinal(worst.counts)}` : placeName(worst.place);
    return `${start} Its weakest: ${cellName(worst)}, ${how}.`;
}

export const workloads = (data) => list(data.signet.Bandwidth.map(({ scenario }) => known(SCENARIOS, scenario)));

const TITLES = {
    'Bandwidth EntitiesMoving20': (s) => ({ title: `${count(s.entities)} moving characters`, unit: `KB a second to the player, ${count(s.entityRate)} updates a second`, column: 'KB a second, characters' }),
    'Bandwidth SmallEvents': (s) => ({ title: 'Small events from a player', unit: `KB a second from the player, ${count(s.smallRate)} events a second`, column: 'KB a second, small events' }),
    'CPU EntitiesMoving20': (s) => ({ title: `Server: ${count(s.entities)} moving characters`, unit: `ms of work a second, ${count(s.entityRate)} updates a second`, column: 'Server, ms a second' }),
    'CPU SmallEvents': (s) => ({ title: 'Player’s device: small events', unit: `ms of work a second, ${count(s.smallRate)} events a second`, column: 'Player’s device, ms a second' }),
    'Latency EntitiesMoving20': (s) => ({ title: 'Typical delay', unit: `ms, ${count(s.entities)} moving characters`, column: 'Typical delay, ms' }),
    'Latency SmallEventsStress': (s) => ({ title: 'Slowest 1 in 100, under load', unit: `ms, ${count(s.stressRate)} small events a second from a player`, column: 'Slowest 1 in 100, ms' }),
    'StateSync StateCrowdKBps': (s) => ({ title: `Traffic for a crowd of ${count(s.crowdEntities)}`, unit: `KB a second to the player, ${count(s.crowdRate)} updates a second`, column: 'KB a second' }),
    'StateSync StateSrvCpuMsPerSec': () => ({ title: 'Server work for the same crowd', unit: 'ms of work a second', column: 'Server, ms a second' }),
};

/** The charts of a category, each with its words. */
export const chartsOf = (data, category) => data.charts.filter((chart) => chart.category === category).map((chart) => ({
    ...chart,
    ...known(TITLES, `${category} ${category === 'StateSync' ? chart.metric : chart.scenario}`)(data.settings),
}));

const SHOWN = 8;
export const BASELINE = 'RemoteEvent';
/**
 * The rows that a chart draws: the first eight, Signet with its other modes and the
 * plain RemoteEvent, whatever their places. `skips` marks a row that does not follow
 * the one above it in the full list. A bar's share is of the longest one.
 */
export function drawn(rows, modes = []) {
    const placed = rows.filter((row) => row.place);
    const picked = rows.filter((row) => placed.indexOf(row) >= 0 && placed.indexOf(row) < SHOWN || ['Signet', BASELINE].includes(row.name));
    const marked = picked.map((row, index) => ({ ...row, skips: index > 0 && rows.indexOf(row) !== rows.indexOf(picked[index - 1]) + 1 }));
    const all = withModes(marked, modes);
    const longest = Math.max(...all.map(({ value }) => value ?? 0)) || 1;
    return all.map((row) => ({ ...row, share: Math.max(0, row.value ?? 0) / longest }));
}

const ATTACKS = {
    CraftedValues: () => ['Forbidden values', 'Values that the game’s types do not allow, sent with the library’s own functions'],
    raw: (s) => ['A recorded message', `The same bytes, sent ${count(s.replays)} more times`],
    own: (s) => ['The game’s own function', `Called ${count(s.replays)} times in a second, which makes a new message each time`],
    MalformedCalls: (s) => ['Garbage', `${count(s.malformed)} malformed calls on the library’s remotes`],
    OversizedCalls: (s) => ['Oversized messages', `${count(s.oversized)} messages far larger than the game sends`],
    NestedBombs: () => ['Data bombs', 'Deeply nested tables and buffers, made to stall the server'],
};
const isRepeat = ({ id }) => id === 'RemoteSpyRefire';
/**
 * The attacks as the page lists them. An exploiter can repeat a message in two ways, and
 * a library can recognise only one of them, so each has a line of its own. The report
 * ranks both as one attack, by the larger count.
 */
const listed = (data) => data.attacks.flatMap((attack) => {
    if (!isRepeat(attack)) return [attack];
    const only = (way) => (row) => ({ ...row, copies: row[way] });
    return ['raw', 'own'].map((way) => ({ ...attack, id: way, rows: attack.rows.map(only(way)), modes: attack.modes.map(only(way)) }));
});
/**
 * An attack is stopped where nothing of it reached the game's code and it caused no
 * error, stall or memory growth.
 */
export const stopped = (row) => !(row.invalid || row.copies || row.errors || row.stallMs || row.heapMB);

export function outcome(row, repeated = 'copies') {
    if (!row) return 'not measured';
    if (stopped(row)) return 'stopped';
    const parts = [];
    if (row.copies) parts.push(`${count(row.copies)} ${repeated} got through`);
    if (row.invalid) parts.push(`${count(row.invalid)} wrong ${row.invalid === 1 ? 'value' : 'values'} got through`);
    if (row.errors) parts.push(`${count(row.errors)} server ${row.errors === 1 ? 'error' : 'errors'}`);
    if (row.stallMs) parts.push('the server stalled');
    if (row.heapMB) parts.push('the server’s memory grew');
    return list(parts);
}

/**
 * Who missed an attack because an earlier one had cut its player off, or nothing where
 * nobody did.
 */
export function cutOffSentence(data) {
    const names = [...new Set(data.attacks.flatMap(({ cutOff }) => cutOff))].sort();
    if (!names.length) return undefined;
    return `${list(names)} had already cut ${names.length === 1 ? 'its' : 'their'} player off in an earlier attack. An attack missed for that reason counts as last place.`;
}

export const attacksOf = (data) => listed(data).map(({ id, rows, modes }) => {
    const [title, about] = known(ATTACKS, id)(data.settings);
    const signet = rows.find(({ name }) => name === 'Signet');
    const held = rows.filter(stopped).length;
    const limited = id === 'own' ? rows.filter((row) => row.copies && row.copies < data.settings.replays).length : 0;
    const came = (row) => outcome(row, id === 'own' ? 'messages' : 'copies');
    return { id, title, about, measured: rows.length, stopped: held, tally: `Stopped by ${held || 'none'} of ${rows.length}${limited ? `, limited by ${limited}` : ''}.`, signet: came(signet), signetStopped: Boolean(signet) && stopped(signet), others: modes.filter((mode) => came(mode) !== came(signet)).map((mode) => `${mode.name}: ${came(mode)}.`) };
});

const resent = (data) => data.attacks.find(isRepeat);

/** What each setup let through of a repeated message, a chart for each way to repeat it. */
export function repeatCharts(data) {
    const { rows, modes } = resent(data);
    const sent = count(data.settings.replays);
    const chart = (way, title, unit) => {
        const bar = (among) => (row) => ({ name: row.name, value: row[way], place: [1 + among.filter((other) => other[way] < row[way]).length] });
        return {
            title,
            unit,
            rows: rows.map(bar(rows)).sort((a, b) => a.value - b.value || a.name.localeCompare(b.name)),
            modes: modes.map(bar(rows.filter(({ name }) => name !== 'Signet'))),
        };
    };
    return [
        chart('raw', 'Copies of a recorded message', `that got through, of ${sent}`),
        chart('own', 'Calls of the game’s own function', `that got through, of ${sent} in a second`),
    ];
}

/** The two ways to repeat a message, and who stopped the one that can be stopped. */
export function repeatSentence(data) {
    const held = resent(data).rows.filter(({ raw }) => raw === 0).map(({ name }) => name);
    return `An exploiter can repeat a message in two ways. One is to record it and send the same bytes again. A library can recognise those${held.length ? `, and ${list(held)} stopped every copy` : ', but none stopped every copy'}. The other is to call the game’s own function in a loop. That makes a new, genuine message each time, as if the player had clicked very fast, so a library can only limit how many arrive.`;
}

/**
 * How a captured packet, sent again straight to the remote, fared in another mode of
 * Signet; nothing where they are level.
 */
export function modeSentence(data, name) {
    const again = resent(data);
    const [signet, mode] = [again.rows.find((row) => row.name === 'Signet'), again.modes.find((row) => row.name === name)];
    if (!signet || !mode || signet.raw === mode.raw) return undefined;
    const [own, its] = [signetOf(data), data.modes.find((row) => row.name === name)];
    const level = own.places.Security?.[0] === its.places.Security?.[0];
    const through = (row) => (row.raw ? count(row.raw) : 'none');
    return `In the security tests, a captured packet was sent ${count(data.settings.replays)} more times straight to the remote: ${through(mode)} got through with this mode and ${through(signet)} with the default.${level ? ' Both have the same place in security, because a place shows the order and not the distance.' : ''}`;
}

/**
 * The attacks added up, one row for each setup, in the order of the security standing.
 */
export function securityRows(data) {
    return byPlace(data, 'Security').map(({ name, places, means, mode }) => {
        const find = (attacks) => attacks.map(({ rows, modes }) => [...rows, ...modes].find((row) => row.name === name)).filter(Boolean);
        const [own, lines] = [find(data.attacks), find(listed(data))];
        const sum = (key) => own.reduce((total, row) => total + (row[key] ?? 0), 0);
        const [again] = find([resent(data)]);
        return { name, mode, place: places.Security, mean: means.Security, stopped: lines.filter(stopped).length, measured: lines.length, copies: again?.copies, raw: again?.raw, own: again?.own, invalid: sum('invalid'), errors: sum('errors'), stallMs: Math.max(0, ...own.map((row) => row.stallMs ?? 0)) };
    });
}

/**
 * Why the first in security is ahead of others that stopped as many attacks, or nothing
 * where nobody else did.
 */
export function securityReason(data) {
    const rows = securityRows(data).filter(({ mode }) => !mode);
    const first = rows.filter(({ place }) => place[0] === 1);
    const held = Math.max(...first.map((row) => row.stopped));
    const level = rows.filter((row) => row.place[0] > 1 && row.stopped === held);
    if (!level.length) return undefined;
    const start = `${first.length + level.length} setups stopped ${held} of the ${listed(data).length} attacks. ${list(first.map(({ name }) => name))} came first among them because`;
    const most = Math.max(...first.map(({ copies }) => copies ?? Infinity));
    const others = level.map(({ copies }) => copies ?? 0);
    const [low, high] = [Math.min(...others), Math.max(...others)];
    if (!(most < low)) return `${start} less came of the attacks that got through.`;
    const theirs = low === high ? `${low === data.settings.replays ? 'all ' : ''}${count(low)}` : `${count(low)} to ${count(high)}`;
    const rest = level.length === 1 ? level[0].name : `each of the other ${level.length}`;
    return `${start} only ${count(most)} of ${count(data.settings.replays)} repeated messages got through, against ${theirs} with ${rest}.`;
}

/**
 * The setups in the order of a category's places, or of the overall ones, with Signet's
 * other modes under Signet.
 */
export const byPlace = (data, category) => withModes(data.setups.filter((setup) => placeIn(setup, category)).sort((a, b) => placeIn(a, category)[0] - placeIn(b, category)[0]), data.modes);

/**
 * How sure the places are, from the report's copies of the run (bench/README.md, "How
 * sure a place is").
 */
export function sureSentences(data) {
    const measured = COUNTED.filter(({ id }) => data.ranges[id]);
    if (!measured.length) return [];
    const lower = ({ name }) => (name === 'CPU' ? name : name.toLowerCase());
    const came = measured.map((category) => {
        const [best, worst] = data.ranges[category.id];
        return `${best === worst ? ordinal(best) : `${ordinal(best)} to ${ordinal(worst)}`} in ${lower(category)}`;
    });
    const without = COUNTED.filter(({ id }) => !data.ranges[id]).map(lower);
    return [
        `To see how far, the report ranks 100 copies of the run, each changed by as much as the run’s own rounds differed. In 90 of them, Signet came ${list(came)}.`,
        ...(without.length ? [`For ${list(without)} there is no such figure.`] : []),
    ];
}
