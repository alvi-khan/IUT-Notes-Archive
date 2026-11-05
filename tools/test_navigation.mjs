import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';

const window = { innerWidth: 375, listeners: new Map(), addEventListener(name, fn) { this.listeners.set(name, fn); } };
class Element {
  constructor(tag, id = '') {
    this.tagName = tag;
    this.id = id;
    this.children = [];
    this.attributes = new Map();
    this.listeners = new Map();
    this.inert = false;
    this.classes = new Set();
    this.classList = {
      add: name => this.classes.add(name),
      remove: name => this.classes.delete(name),
      contains: name => this.classes.has(name),
    };
  }
  appendChild(child) { child.parent = this; this.children.push(child); }
  setAttribute(name, value) { this.attributes.set(name, String(value)); }
  getAttribute(name) { return this.attributes.get(name) ?? null; }
  removeAttribute(name) { this.attributes.delete(name); }
  addEventListener(name, fn) { this.listeners.set(name, fn); }
  contains(child) { return child === this || this.children.some(element => element.contains(child)); }
  closest(selector) {
    for (let node = this; node; node = node.parent) {
      if ((selector === '[inert]' && node.inert) || (selector === 'a' && node.tagName === 'a')) return node;
    }
    return null;
  }
  get isConnected() { return body.contains(this); }
  getClientRects() { return [{}]; }
  focus() { if (!this.closest('[inert]')) document.activeElement = this; }
  querySelectorAll() {
    return this.children.flatMap(child => [child, ...child.querySelectorAll()]).filter(child => child.tagName === 'a' || child.tagName === 'button');
  }
  querySelector() { return this.querySelectorAll().find(element => element.tagName === 'a'); }
  dispatch(name, extra = {}) { this.listeners.get(name)?.({ target: this, preventDefault() {}, ...extra }); }
}
const body = new Element('body');
const header = new Element('header');
const toggle = new Element('button', 'sidebar-toggle');
const layout = new Element('div');
const sidebar = new Element('aside', 'app-sidebar');
const first = new Element('a');
const last = new Element('a');
const main = new Element('main');
const alreadyInert = new Element('div');
alreadyInert.inert = true;
body.appendChild(header); header.appendChild(toggle);
body.appendChild(layout); layout.appendChild(sidebar); layout.appendChild(main);
sidebar.appendChild(first); sidebar.appendChild(last);
body.appendChild(alreadyInert);
const document = {
  body, activeElement: toggle, listeners: new Map(),
  createElement: tag => new Element(tag),
  getElementById: id => [toggle, sidebar].find(element => element.id === id),
  addEventListener(name, fn) {
    const handlers = this.listeners.get(name) || [];
    handlers.push(fn); this.listeners.set(name, handlers);
  },
  dispatch(name, extra) { for (const fn of this.listeners.get(name) || []) fn({ preventDefault() {}, ...extra }); },
};
const root = new URL('../', import.meta.url);
const context = vm.createContext({ document, window });
vm.runInContext(readFileSync(new URL('docs/assets/js/main.js', root), 'utf8'), context);
context.initSidebarToggle();
assert.equal(sidebar.inert, true);
assert.equal(sidebar.getAttribute('aria-hidden'), 'true');
first.focus();
assert.equal(document.activeElement, toggle, 'Closed navigation must not receive focus');
toggle.dispatch('click');
assert.equal(sidebar.inert, false);
assert.equal(document.activeElement, first);
assert.equal(sidebar.getAttribute('aria-modal'), 'true');
assert.equal(toggle.getAttribute('aria-expanded'), 'true');
assert(main.inert && !toggle.closest('[inert]'), 'Page content must be unavailable while the navigation toggle remains usable');
document.dispatch('keydown', { key: 'Tab', shiftKey: true });
assert.equal(document.activeElement, last, 'Shift+Tab must wrap to the last drawer link');
document.dispatch('keydown', { key: 'Tab', shiftKey: false });
assert.equal(document.activeElement, first, 'Tab must wrap back to the first navigation link');
document.dispatch('keydown', { key: 'Escape' });
assert.equal(document.activeElement, toggle);
assert(sidebar.inert && !header.inert && !main.inert);
assert(alreadyInert.inert, 'Closing the drawer must preserve existing inert state');
toggle.dispatch('click');
toggle.dispatch('click');
assert(sidebar.inert);
toggle.dispatch('click');
sidebar.dispatch('click', { target: first });
assert(sidebar.inert);
toggle.dispatch('click');
body.children.at(-1).dispatch('click'); // Backdrop
assert(sidebar.inert);
toggle.dispatch('click');
window.innerWidth = 1280;
window.listeners.get('resize')();
assert.equal(sidebar.inert, false);
assert.equal(sidebar.getAttribute('aria-hidden'), null);
assert.equal(sidebar.getAttribute('aria-modal'), null);
assert.equal(document.activeElement, first, 'Desktop resize must retain focus on a visible navigation link');
window.innerWidth = 375;
window.listeners.get('resize')();
assert(sidebar.inert);
assert.equal(document.activeElement, toggle);

const css = readFileSync(new URL('docs/assets/css/style.css', root), 'utf8');
const variables = Object.fromEntries([...css.match(/:root\s*\{([^}]+)\}/)[1].matchAll(/(--[\w-]+):\s*(#[\da-f]{6})/gi)].map(m => [m[1], m[2]]));
function luminance(hex) {
  const channels = hex.slice(1).match(/../g).map(c => parseInt(c, 16) / 255).map(c => c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4);
  return channels[0] * 0.2126 + channels[1] * 0.7152 + channels[2] * 0.0722;
}
let minimum = Infinity;
for (const text of ['--text-muted', '--text-faint']) {
  for (const background of ['--bg-page', '--bg-sidebar', '--bg-surface', '--bg-surface-hover', '--bg-code']) {
    const a = luminance(variables[text]), b = luminance(variables[background]);
    const ratio = (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05);
    assert(ratio >= 4.5, `${text} on ${background} has insufficient contrast: ${ratio.toFixed(2)}`);
    minimum = Math.min(minimum, ratio);
  }
}
console.log(`Navigation focus, dismissal, resize, background restoration, and text contrast passed (minimum ${minimum.toFixed(2)}:1).`);
