import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';

// Exercise the real event handlers with a small DOM model. Keep these scenarios
// separate from the sidebar tests: modal focus behavior must not regress while
// navigation continues to pass.
class Element {
  constructor(tag, attributes = {}) {
    this.tagName = tag;
    this.attributes = { ...attributes };
    this.children = [];
    this.listeners = new Map();
    this.inert = false;
    this.dataset = {};
    const classes = new Set((attributes.class || '').split(/\s+/));
    this.classList = { add: x => classes.add(x), remove: x => classes.delete(x), contains: x => classes.has(x) };
  }
  get id() { return this.attributes.id; }
  setAttribute(name, value) { this.attributes[name] = String(value); }
  getAttribute(name) { return this.attributes[name] ?? null; }
  removeAttribute(name) { delete this.attributes[name]; }
  appendChild(child) { child.parent = this; this.children.push(child); return child; }
  contains(child) { return child === this || this.children.some(x => x.contains(child)); }
  matches(selector) {
    if (selector.startsWith('#')) return this.id === selector.slice(1);
    if (selector.startsWith('.')) return this.classList.contains(selector.slice(1));
    if (selector === '[inert]') return this.inert;
    if (selector.startsWith('[tabindex]')) return this.getAttribute('tabindex') !== null && this.getAttribute('tabindex') !== '-1';
    if (selector === 'a[href]') return this.tagName === 'a' && this.getAttribute('href') !== null;
    if (selector.startsWith('button')) return this.tagName === 'button';
    if (selector.startsWith('input')) return this.tagName === 'input';
    return this.tagName === selector;
  }
  querySelectorAll(selectors) {
    return this.children.flatMap(child => [child, ...child.descendants()])
      .filter(child => selectors.split(',').some(selector => child.matches(selector.trim())));
  }
  descendants() { return this.children.flatMap(child => [child, ...child.descendants()]); }
  querySelector(selector) { return this.querySelectorAll(selector)[0] || null; }
  closest(selector) { for (let n = this; n; n = n.parent) if (n.matches(selector)) return n; return null; }
  get isConnected() { return body.contains(this); }
  getClientRects() { return [{}]; }
  focus() { if (!this.closest('[inert]')) document.activeElement = this; }
  addEventListener(type, handler) {
    const handlers = this.listeners.get(type) || [];
    handlers.push(handler); this.listeners.set(type, handlers);
  }
  dispatch(type, properties = {}) {
    const event = { target: this, prevented: false, preventDefault() { this.prevented = true; }, ...properties };
    for (const handler of this.listeners.get(type) || []) handler(event);
    return event;
  }
}
const body = new Element('body');
body.dataset.siteRoot = '../../../';
const main = body.appendChild(new Element('main'));
const image = main.appendChild(new Element('img', { class: 'note-img' }));
image.src = 'diagram.svg'; image.alt = 'Lecture diagram';
const trigger = main.appendChild(new Element('button', { id: 'support-btn' }));
const unrelated = body.appendChild(new Element('div')); unrelated.inert = true;
const lightbox = body.appendChild(new Element('div', { id: 'lightbox-modal' }));
const lightboxClose = lightbox.appendChild(new Element('button', { class: 'lightbox-close' }));
const enlargedImage = lightbox.appendChild(new Element('img', { class: 'lightbox-content' }));
const support = body.appendChild(new Element('div', { id: 'support-modal' }));
const dialog = support.appendChild(new Element('div', { role: 'dialog' }));
const supportClose = dialog.appendChild(new Element('button', { id: 'support-modal-close' }));
const supportLast = dialog.appendChild(new Element('a', { href: '#details' }));
const document = {
  body, documentElement: new Element('html'), activeElement: trigger, listeners: new Map(),
  getElementById: id => body.descendants().find(x => x.id === id) || null,
  querySelectorAll: selectors => body.querySelectorAll(selectors),
  addEventListener(type, handler) {
    const handlers = this.listeners.get(type) || [];
    handlers.push(handler); this.listeners.set(type, handlers);
  },
  dispatch(type, properties) {
    const event = { prevented: false, preventDefault() { this.prevented = true; }, ...properties };
    for (const handler of this.listeners.get(type) || []) handler(event);
    return event;
  }
};
const context = vm.createContext({ document, window: {} });
vm.runInContext(readFileSync(new URL('../docs/assets/js/main.js', import.meta.url), 'utf8'), context);
context.initLightbox();
context.initSupportModal();
assert(!document.documentElement.classList.contains('donations-enabled'), 'Donations must be disabled by default');
assert(!trigger.listeners.has('click'), 'Disabled donations must not register a modal trigger');
context.initSupportModal(true);
assert(document.documentElement.classList.contains('donations-enabled'), 'Enabling donations must reveal the buttons');
assert(lightbox.inert && support.inert);
assert.equal(image.getAttribute('tabindex'), '0');
assert.equal(image.getAttribute('role'), 'button');
assert.equal(image.getAttribute('aria-controls'), lightbox.id);

for (const key of ['Enter', ' ']) {
  image.focus();
  assert(image.dispatch('keydown', { key }).prevented, 'Space must not scroll the page while opening a diagram');
  assert.equal(document.activeElement, lightboxClose);
  assert(main.inert && !lightbox.inert);
  assert(body.classList.contains('modal-open'));
  assert.equal(enlargedImage.src, image.src);
  assert.equal(enlargedImage.alt, image.alt);
  assert(document.dispatch('keydown', { key: 'Tab' }).prevented);
  assert.equal(document.activeElement, lightboxClose, 'Lightbox focus must wrap');
  assert(document.dispatch('keydown', { key: 'Escape' }).prevented);
  assert.equal(document.activeElement, image);
  assert(lightbox.inert && !main.inert && unrelated.inert);
  assert(!body.classList.contains('modal-open'));
}
image.dispatch('click');
lightboxClose.dispatch('click');
assert.equal(document.activeElement, image);
image.dispatch('click');
lightbox.dispatch('click');
assert(lightbox.inert);

for (const dismiss of ['escape', 'close', 'backdrop']) {
  trigger.focus(); trigger.dispatch('click');
  assert.equal(document.activeElement, supportClose);
  assert(main.inert && !support.inert && lightbox.inert);
  document.dispatch('keydown', { key: 'Tab', shiftKey: true });
  assert.equal(document.activeElement, supportLast);
  document.dispatch('keydown', { key: 'Tab' });
  assert.equal(document.activeElement, supportClose);
  if (dismiss === 'escape') document.dispatch('keydown', { key: 'Escape' });
  else if (dismiss === 'close') supportClose.dispatch('click');
  else support.dispatch('click');
  assert.equal(document.activeElement, trigger);
  assert(support.inert && !main.inert && unrelated.inert);
  assert(!body.classList.contains('modal-open'));
}
console.log('Modal keyboard activation, focus entry/trapping/restoration, background state, and dismissal passed.');
