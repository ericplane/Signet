import { existsSync, readFileSync } from 'node:fs';
import { defineConfig } from 'astro/config';
import starlight from '@astrojs/starlight';
import { unified } from '@astrojs/markdown-remark';
import signetHeadings from '../docgen/starlight-headings.mjs';
import { dark, light, styleOverrides } from './src/code-theme.mjs';

// GitHub Pages serves this custom domain at /, without the repository prefix.
const SITE = 'https://signet.ericplane.dev';

// gloss writes the API entries from the classes the source documents.
const generated = new URL('./src/generated/sidebar.json', import.meta.url);
const api = existsSync(generated) ? JSON.parse(readFileSync(generated, 'utf-8')).api : [];

export default defineConfig({
  site: SITE,
  trailingSlash: 'always',
  outDir: './dist',
  // Starlight forced this before 0.43; signet.css and the custom components are written
  // for it.
  scopedStyleStrategy: 'where',
  markdown: { processor: unified({ remarkPlugins: [signetHeadings] }) },
  integrations: [starlight({
    title: 'Signet',
    disable404Route: true,
    description: 'Sealed, typed networking for Roblox. Learn the basics, build a feature, or explore the API.',
    // Not favicon.png: Scribe's docs serve that address on the same local port, and a
    // browser keeps the first icon it saw at an address.
    favicon: '/assets/signet-favicon.png',
    head: [
      { tag: 'meta', attrs: { property: 'og:image', content: `${SITE}/assets/social-card.png` } },
      { tag: 'meta', attrs: { property: 'og:image:width', content: '1200' } },
      { tag: 'meta', attrs: { property: 'og:image:height', content: '630' } },
      { tag: 'meta', attrs: { property: 'og:image:alt', content: 'Signet: networking, sealed and typed' } },
      { tag: 'meta', attrs: { name: 'twitter:card', content: 'summary_large_image' } },
      { tag: 'meta', attrs: { name: 'twitter:image', content: `${SITE}/assets/social-card.png` } },
    ],
    customCss: ['./src/styles/signet.css'],
    components: {
      SiteTitle: './src/components/SiteTitle.astro',
      PageTitle: './src/components/PageTitle.astro',
      Footer: './src/components/Footer.astro',
    },
    social: [{ icon: 'github', label: 'Signet on GitHub', href: 'https://github.com/ericplane/Signet' }],
    tableOfContents: { minHeadingLevel: 2, maxHeadingLevel: 3 },
    expressiveCode: { themes: [dark, light], styleOverrides },
    sidebar: [
      { label: 'Start here', items: [
        { label: 'Your first event', slug: 'getting-started' },
        { label: 'Use roblox-ts', slug: 'roblox-ts' },
        { label: 'Learn the concepts', slug: 'concepts' },
        { label: 'Copy a common case', slug: 'recipes/common-cases' },
        { label: 'Choose your types', slug: 'types' },
        { label: 'Test without a server', slug: 'testing' },
        { label: 'Read the guide in order', slug: 'guide' },
        { label: 'See the benchmark', link: '/benchmark/' },
      ] },
      { label: 'Build something', collapsed: true, items: [
        'values', 'calls', 'guards', 'actors', 'recipes/scribe-transport',
      ] },
      { label: 'Understand Signet', collapsed: true, items: ['delivery', 'security'] },
      { label: 'Manage your game', collapsed: true, items: [
        'cli',
        { label: 'Migrate to Signet', collapsed: true, items: [
          'migration/remote-events', 'migration/blink', 'migration/zap', 'migration/packet', 'migration/bytenet',
          'migration/quicknet',
        ] },
      ] },
      { label: 'Reference', collapsed: true, items: [
        'configuration', 'reference/limits-and-defaults', 'reference/types-and-byte-costs', 'changelog',
        ...api,
      ] },
      { label: 'Help', items: ['reference/my-event-never-arrives', 'diagnostics', 'faq'] },
    ],
  })],
});
