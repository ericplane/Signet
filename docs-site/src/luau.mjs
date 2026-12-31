// The Luau of the home page. This takes a block out of a guide-style Markdown file and
// marks its tokens with the classes that signet.css colours. The guides and the API
// pages use Expressive Code instead.

/**
 * The code of each Luau block, without the lines that `--#` hides and without the
 * comment that says where a file is.
 */
export function codeOf(markdown) {
    const blocks = [...markdown.replaceAll('\r\n', '\n').matchAll(/```lua\n([\s\S]*?)\n```/g)];
    return blocks.map(([, code]) => code.split('\n').filter((line, index) => !line.trimStart().startsWith('--#') && !(index === 0 && line.startsWith('-- '))));
}

const TOKENS = /(--.*)|("(?:[^"\\]|\\.)*")|(`(?:[^`\\]|\\.)*`)|\b(local|function|return|if|then|else|elseif|end|for|in|do|while|and|or|not|true|false|nil)\b|\b([A-Za-z_][\w.]*)(?=\()|\b(\d+(?:\.\d+)?)\b/g;
const escape = (text) => text.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
const mark = (name, text) => `<span class="syntax-${name}">${escape(text)}</span>`;

/** One line of Luau as HTML. */
export function highlight(line) {
    let html = '', at = 0;
    for (const match of line.matchAll(TOKENS)) {
        const [text, comment, string, template, keyword, call, number] = match;
        html += escape(line.slice(at, match.index));
        at = match.index + text.length;
        if (comment) html += mark('comment', text);
        else if (string) html += mark('string', text);
        else if (template) html += template.split(/(\{[^}]*\})/).map((part) => (part.startsWith('{') ? part.replace(/[^{}]+/, (inner) => '\u0000' + inner + '\u0000').split('\u0000').map((piece, index) => (index === 1 ? highlight(piece) : escape(piece))).join('') : part && mark('string', part))).join('');
        else if (keyword) html += mark('keyword', text);
        else if (call) html += mark('function', text);
        else if (number) html += mark('number', text);
    }
    return html + escape(line.slice(at));
}
