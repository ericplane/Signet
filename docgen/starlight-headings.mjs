// gloss writes an explicit id behind every heading, as `{#id}`. This makes it the
// heading's anchor and takes it out of the text, so Starlight can build its outline.
export default function signetHeadingIds() {
  return (tree) => {
    function visit(node) {
      if (node.type === 'heading') {
        const tail = node.children?.at(-1);
        const match = tail?.type === 'text' && tail.value.match(/\s*\{#([\w-]+)\}\s*$/);
        if (match) {
          tail.value = tail.value.slice(0, match.index);
          node.data ??= {};
          node.data.hProperties ??= {};
          node.data.hProperties.id = match[1];
        }
      }
      for (const child of node.children ?? []) visit(child);
    }
    visit(tree);
  };
}
