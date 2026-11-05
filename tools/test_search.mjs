import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import vm from 'node:vm';

// Exercise the search event handlers without a browser or external dependencies.
class Element {
  constructor(attributes = {}) {
    this.attributes = { ...attributes };
    this.style = {};
    this.listeners = new Map();
    this.children = [];
    this.items = [];
    this.value = '';
    this.classList = { add() {}, remove() {} };
  }
  get id() { return this.attributes.id; }
  set id(value) { this.attributes.id = value; }
  setAttribute(key, value) { this.attributes[key] = String(value); }
  getAttribute(key) { return this.attributes[key] ?? null; }
  removeAttribute(key) { delete this.attributes[key]; }
  addEventListener(type, handler) { this.listeners.set(type, handler); }
  appendChild(child) { this.children.push(child); }
  querySelectorAll() { return this.items; }
  closest() { return container; }
  contains(element) { return element === input || element === this; }
  blur() {}
  focus() {}
  select() {}
  scrollIntoView() {}
  set innerHTML(value) {
    this.items = [...value.matchAll(/<a\b([^>]*)>/g)].map(match => {
      const attributes = Object.fromEntries([...match[1].matchAll(/([\w-]+)="([^"]*)"/g)].map(m => [m[1], m[2]]));
      return new Element(attributes);
    });
  }
  dispatch(type, extra = {}) {
    this.listeners.get(type)?.({ target: this, preventDefault() {}, ...extra });
  }
}
const input = new Element({ id: 'search-input' });
const panel = new Element({ id: 'search-results-panel' });
const container = new Element();
panel.style.display = 'none';
const document = {
  body: { dataset: { siteRoot: './' } },
  getElementById(id) { return id === 'search-input' ? input : panel; },
  createElement() { return new Element(); },
  addEventListener() {},
};
const window = {
  location: { pathname: '/IUT-Notes-Archive/index.html', href: '' },
  COURSE_SEARCH_DATA: [
    { h: 'Alpha basics', t: 'First note', c: 'Introduction', n: '01', u: 'a.html', p: 'courses/first/notes/a.html', course: 'FIRST', s: '#one' },
    { h: 'Alpha advanced', t: 'Second note', c: 'Details', n: '02', u: 'b.html', p: 'courses/second/notes/b.html', course: 'SECOND', s: '#two' },
  ],
};
const fixtureData = window.COURSE_SEARCH_DATA;
const root = new URL('../', import.meta.url);
const context = vm.createContext({ document, window });
vm.runInContext(readFileSync(new URL('docs/assets/js/main.js', root), 'utf8'), context);
context.initSearch();
const status = container.children.find(child => child.getAttribute('role') === 'status');
assert(status);
assert.equal(input.getAttribute('role'), 'combobox');
assert.equal(input.getAttribute('aria-controls'), panel.id);
assert.equal(input.getAttribute('aria-expanded'), 'false');
assert.equal(panel.getAttribute('role'), 'listbox');
input.value = 'alpha';
input.dispatch('input');
assert.equal(input.getAttribute('aria-expanded'), 'true');
assert.equal(panel.items.length, 2);
assert.match(status.textContent, /2 matching sections/);
assert.equal(input.getAttribute('aria-activedescendant'), panel.items[0].id);
input.dispatch('keydown', { key: 'ArrowDown' });
assert.equal(input.getAttribute('aria-activedescendant'), panel.items[1].id);
assert.equal(panel.items[0].getAttribute('aria-selected'), 'false');
assert.equal(panel.items[1].getAttribute('aria-selected'), 'true');
input.dispatch('keydown', { key: 'ArrowUp' });
assert.equal(input.getAttribute('aria-activedescendant'), panel.items[0].id);
input.dispatch('keydown', { key: 'Enter' });
assert.equal(window.location.href, './courses/first/notes/a.html#one');
function assertClosed() {
  assert.equal(input.getAttribute('aria-expanded'), 'false');
  assert.equal(input.getAttribute('aria-activedescendant'), null);
  assert.equal(panel.style.display, 'none');
}
assertClosed();

// A result owns its destination even when it belongs to another course, and
// relative roots must keep working under GitHub Pages repository prefixes.
for (const siteRoot of ['./', '../../', '../../../']) {
  document.body.dataset.siteRoot = siteRoot;
  input.value = 'advanced';
  input.dispatch('input');
  assert.equal(panel.items[0].getAttribute('href'), `${siteRoot}courses/second/notes/b.html#two`);
}
for (const malformedData of [[], {}, null]) {
  window.COURSE_SEARCH_DATA = malformedData;
  input.dispatch('input');
  assertClosed();
}
const actualData = JSON.parse(readFileSync(new URL('docs/courses/cse-4513/search-index.json', root), 'utf8').replace(/^\uFEFF/, ''));
window.COURSE_SEARCH_DATA = actualData;
for (const query of ['Outlines', 'Unambiguousness']) {
  input.value = query;
  input.dispatch('input');
  assert(panel.items.length > 0, `Word run boundaries made '${query}' unsearchable`);
}
for (const query of ['CSE 4513 scrum', 'cse 4513']) {
  input.value = query;
  input.dispatch('input');
  assert(panel.items.length > 0, `Course metadata was not searched for '${query}'`);
  assert(panel.items.every(item => item.getAttribute('href').includes('/courses/cse-4513/')));
}
input.value = 'software';
input.dispatch('input');
const expectedMatches = actualData.filter(item => [item.h, item.t, item.c, item.n, item.course].some(value => value.toLowerCase().includes('software'))).length;
assert(expectedMatches > 12);
assert.equal(panel.items.length, expectedMatches, 'Search hid matches beyond the first twelve');
input.dispatch('keydown', { key: 'ArrowUp' });
assert.equal(input.getAttribute('aria-activedescendant'), panel.items.at(-1).id, 'Last search result is unreachable by keyboard');
input.dispatch('keydown', { key: 'Enter' });
assert.equal(window.location.href, panel.items.at(-1).getAttribute('href'), 'Last search result cannot be opened');
window.COURSE_SEARCH_DATA = fixtureData;
document.body.dataset.siteRoot = './';
input.value = 'no-matching-section';
input.dispatch('input');
assert.equal(input.getAttribute('aria-activedescendant'), null);
assert.match(status.textContent, /No matching/);
input.dispatch('keydown', { key: 'Escape' });
assertClosed();
input.value = 'alpha';
input.dispatch('input');
input.dispatch('keydown', { key: 'Tab' });
assertClosed();
input.dispatch('input');
input.value = '';
input.dispatch('input');
assertClosed();

const notes = new URL('docs/courses/cse-4513/notes/', root);
const pages = [new URL('docs/index.html', root), new URL('docs/courses/cse-4513/index.html', root),
  ...readdirSync(notes).filter(f => f.endsWith('.html')).map(f => new URL(f, notes))];
for (const page of pages) {
  const html = readFileSync(page, 'utf8');
  const tag = html.match(/<input\b[^>]*id="search-input"[^>]*>/)?.[0];
  assert(tag && /aria-label="[^"]+"/.test(tag), `Missing accessible search name in ${page.pathname}`);
}
console.log('Search labels, keyboard selection, result announcements, dismissal, and navigation passed.');
