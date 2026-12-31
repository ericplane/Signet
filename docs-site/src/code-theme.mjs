// Code block themes that match the site's own syntax palette (the home page's hero).
import { ExpressiveCodeTheme } from '@astrojs/starlight/expressive-code';

const KEYWORDS = ['keyword', 'storage', 'storage.type', 'keyword.control', 'keyword.operator.logical', 'keyword.operator.new', 'constant.language', 'variable.language'];
const FUNCTIONS = ['entity.name.function', 'support.function', 'variable.function', 'entity.name.type', 'support.type', 'support.class', 'entity.name.class', 'entity.name.section', 'support.type.property-name.toml', 'keyword.key.toml'];
const STRINGS = ['string', 'punctuation.definition.string', 'constant.other.symbol'];
const NUMBERS = ['constant.numeric', 'constant.character', 'constant.other'];
const PLAIN = ['variable', 'variable.other', 'variable.parameter', 'entity.name.tag', 'support.variable', 'entity.other.attribute-name', 'meta.object-literal.key', 'support.type.property-name', 'meta.brace', 'source'];
const OPERATORS = ['keyword.operator', 'punctuation'];

function theme(type, palette) {
    return new ExpressiveCodeTheme({
        name: `signet-${type}`,
        type,
        colors: {
            'editor.background': palette.background,
            'editor.foreground': palette.text,
            'editorLineNumber.foreground': palette.muted,
            'editorLineNumber.activeForeground': palette.text,
            'editor.selectionBackground': palette.selection,
        },
        tokenColors: [
            { scope: ['comment', 'punctuation.definition.comment'], settings: { foreground: palette.comment, fontStyle: 'italic' } },
            { scope: KEYWORDS, settings: { foreground: palette.keyword } },
            { scope: OPERATORS, settings: { foreground: palette.operator } },
            { scope: STRINGS, settings: { foreground: palette.string } },
            { scope: NUMBERS, settings: { foreground: palette.number } },
            { scope: FUNCTIONS, settings: { foreground: palette.builtin } },
            { scope: PLAIN, settings: { foreground: palette.text } },
            { scope: ['markup.heading', 'markup.bold'], settings: { fontStyle: 'bold' } },
            { scope: ['markup.italic'], settings: { fontStyle: 'italic' } },
        ],
    });
}

export const dark = theme('dark', {
    background: '#101014', text: '#e3e6ed', muted: '#565b68', comment: '#8f95a3', selection: '#289eeb38',
    keyword: '#c3b1f5', builtin: '#8cc8ff', string: '#7ee3f0', number: '#edc88b', operator: '#bfc4cf',
});

export const light = theme('light', {
    background: '#f8f9fb', text: '#2a2c33', muted: '#949aa6', comment: '#626774', selection: '#289eeb33',
    keyword: '#7247b8', builtin: '#1d5fa8', string: '#0b7285', number: '#956219', operator: '#42454f',
});

// Frames use the site's tokens, so they follow the theme switch like everything else.
export const styleOverrides = {
    borderRadius: '0.65rem',
    borderWidth: '1px',
    borderColor: 'var(--signet-border)',
    codeBackground: 'var(--signet-code)',
    codePaddingBlock: '0.95rem',
    codePaddingInline: '1.1rem',
    frames: {
        shadowColor: 'transparent',
        frameBoxShadowCssValue: 'none',
        editorTabBarBackground: 'var(--signet-surface)',
        editorTabBarBorderBottomColor: 'var(--signet-border-soft)',
        editorActiveTabBackground: 'var(--signet-code)',
        editorActiveTabForeground: 'var(--signet-ink)',
        editorActiveTabIndicatorTopColor: 'var(--sl-color-accent)',
        editorActiveTabIndicatorBottomColor: 'transparent',
        editorTabBorderRadius: '0.5rem',
        terminalTitlebarBackground: 'var(--signet-surface)',
        terminalTitlebarBorderBottomColor: 'var(--signet-border-soft)',
        terminalTitlebarForeground: 'var(--signet-muted)',
        terminalBackground: 'var(--signet-code)',
    },
};
