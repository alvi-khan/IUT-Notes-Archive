import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';

const root = new URL('../', import.meta.url);
const context = { document: { readyState: 'loading', addEventListener() {} }, window: {} };
vm.runInNewContext(readFileSync(new URL('docs/assets/js/prism.js', root), 'utf8'), context);
const prism = context.window.Prism;
const linked = {
  className: 'language-markup',
  querySelector: selector => selector === 'a.doc-link' ? {} : null,
  innerHTML: '<a class="doc-link" href="https://example.test">target</a>',
  textContent: 'target',
};
const original = linked.innerHTML;
prism.highlightElement(linked);
assert.equal(linked.innerHTML, original, 'Highlighting erased a link inside code.');
const decode = value => value.replace(/&(?:amp|lt|gt|quot|apos|#\d+|#x[\da-f]+);/gi, entity => {
  const named = { '&amp;': '&', '&lt;': '<', '&gt;': '>', '&quot;': '"', '&apos;': "'" };
  if (named[entity]) return named[entity];
  return String.fromCodePoint(entity.toLowerCase().startsWith('&#x') ? parseInt(entity.slice(3), 16) : parseInt(entity.slice(2), 10));
});
function checkRoundTrip(raw, language) {
  const highlighted = prism.highlight(raw, prism.languages[language] || prism.languages.clike, language);
  const plain = highlighted.replace(/<\/?span\b[^>]*>/g, '');
  assert(!plain.includes('<') && !plain.includes('>'), 'Code must never become HTML elements');
  assert.equal(decode(plain), raw, 'Highlighting must preserve displayed and copied text');
}
for (const language of ['java', 'csharp', 'c', 'cpp', 'python', 'sql', 'bash']) {
  checkRoundTrip('"<button>Save</button> &amp; & <mod> <phk@FreeBSD.ORG>"', language);
  checkRoundTrip('// <img src=x onerror=alert(1)>\nint x = a < b && b > 0;', language);
}
let count = 0;
const notes = new URL('docs/courses/cse-4513/notes/', root);
for (const filename of readdirSync(notes)) {
  if (!filename.endsWith('.html')) continue;
  const html = readFileSync(fileURLToPath(new URL(filename, notes)), 'utf8');
  for (const match of html.matchAll(/<code class="language-([^"]+)">([\s\S]*?)<\/code>/g)) {
    checkRoundTrip(decode(match[2]), match[1]);
    count++;
  }
}
assert(count > 0);
console.log(`Highlighting preserved all ${count} generated code blocks and markup/entity fixtures.`);
