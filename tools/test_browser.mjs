import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { readFile } from 'node:fs/promises';
import { resolve, relative, extname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { createRequire } from 'node:module';

const { chromium } = createRequire(import.meta.url)('playwright');
const docs = fileURLToPath(new URL('../docs/', import.meta.url));
const searchData = JSON.parse((await readFile(resolve(docs, 'courses/cse-4513/search-index.json'), 'utf8')).replace(/^\uFEFF/, ''));
// Serve under a repository prefix to exercise GitHub Pages routing, not just /.
const prefix = '/IUT-Notes-Archive/';
const mime = { '.html': 'text/html', '.css': 'text/css', '.js': 'application/javascript', '.json': 'application/json', '.svg': 'image/svg+xml', '.png': 'image/png' };
const server = createServer(async (request, response) => {
  try {
    const pathname = decodeURIComponent(new URL(request.url, 'http://localhost').pathname);
    if (!pathname.startsWith(prefix)) throw new Error('Outside test site');
    const file = resolve(docs, pathname.slice(prefix.length) || 'index.html');
    const inside = relative(docs, file);
    if (inside === '..' || inside.startsWith('../') || inside.startsWith('..\\')) throw new Error('Outside test site');
    const bytes = await readFile(file);
    response.writeHead(200, { 'Content-Type': mime[extname(file)] || 'application/octet-stream' });
    response.end(bytes);
  } catch {
    response.writeHead(404); response.end('Not found');
  }
});
await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
let browser;
try {
  browser = await chromium.launch({ headless: true, ...(process.env.PLAYWRIGHT_CHANNEL ? { channel: process.env.PLAYWRIGHT_CHANNEL } : {}) });
  const origin = `http://127.0.0.1:${server.address().port}`;
  for (const viewport of [{ width: 1280, height: 900 }, { width: 375, height: 812 }]) {
    const context = await browser.newContext({ viewport });
    // No external services are needed for these tests, and copying code must
    // inspect the payload without overwriting the user's system clipboard.
    await context.route('**/*', route => new URL(route.request().url()).origin === origin ? route.continue() : route.abort());
    await context.addInitScript(() => Object.defineProperty(navigator, 'clipboard', { configurable: true, value: {
      writeText(text) { window.__copiedText = text; return Promise.resolve(); }
    } }));
    const page = await context.newPage();
    const errors = [];
    const missing = [];
    page.on('pageerror', error => errors.push(error.message));
    page.on('response', response => {
      // The QR image is a known intentional placeholder, outside this change.
      if (response.status() >= 400 && !response.url().endsWith('/assets/img/bkash-qr.png')) missing.push(response.url());
    });
    await page.goto(`${origin}${prefix}courses/cse-4513/notes/note-04-sdlc-models.html`);
    const image = page.locator('.note-img').first();
    await image.focus();
    await image.press('Enter');
    await page.locator('#lightbox-modal').waitFor({ state: 'visible' });
    assert(await page.locator('.lightbox-close').evaluate(el => el === document.activeElement));
    assert(await page.locator('main').evaluate(el => Boolean(el.closest('[inert]'))));
    await page.keyboard.press('Shift+Tab');
    assert(await page.locator('.lightbox-close').evaluate(el => el === document.activeElement));
    await page.keyboard.press('Escape');
    assert(await image.evaluate(el => el === document.activeElement));
    assert(await image.evaluate(el => !el.closest('[inert]')));
    await image.press('Space');
    await page.locator('.lightbox-close').click();
    assert(await image.evaluate(el => el === document.activeElement));

    const support = page.locator('.btn-tea-support');
    async function assertDonationsHidden() {
      assert.equal(await page.locator('.btn-tea-support').count(), 1, 'Donation markup must be retained');
      assert(!(await page.locator('.btn-tea-support').isVisible()), 'Donation footer button must be hidden');
      assert(!(await page.locator('#support-btn').isVisible()), 'Donation header button must be hidden');
      assert.equal(await page.locator('#support-modal').count(), 0, 'Disabled donation modal must not be initialized');
      assert(await page.locator('.btn-github-bottom').isVisible(), 'GitHub link must remain visible');
      const repo = await page.locator('.site-footer .btn-github-bottom').boundingBox();
      const profile = await page.locator('.site-footer .footer-github-link').boundingBox();
      assert(repo && profile, 'Both GitHub links must be visible in the footer');
      assert(Math.abs(repo.y + repo.height / 2 - profile.y - profile.height / 2) < 1, 'GitHub links must share a row');
      assert(Math.abs(repo.width - profile.width) < 1 && Math.abs(repo.height - profile.height) < 1, 'GitHub buttons must have matching dimensions');
    }
    await assertDonationsHidden();
    // Exercise the preserved modal behavior with the feature explicitly enabled.
    await page.evaluate(() => initSupportModal(true));
    assert(await support.isVisible());
    if (viewport.width > 680) assert(await page.locator('#support-btn').isVisible());
    await support.focus(); await support.press('Enter');
    await page.locator('.support-modal-dialog').waitFor({ state: 'visible' });
    assert(await page.locator('#support-modal-close').evaluate(el => el === document.activeElement));
    await page.keyboard.press('Tab');
    assert(await page.locator('#support-modal-close').evaluate(el => el === document.activeElement));
    await page.keyboard.press('Escape');
    assert(await support.evaluate(el => el === document.activeElement));
    assert(await support.evaluate(el => !el.closest('[inert]')));
    if (viewport.width <= 900) {
      await page.locator('#sidebar-toggle').click();
      assert(await page.locator('#app-sidebar').evaluate(el => el.contains(document.activeElement) && !el.inert));
      await page.keyboard.press('Escape');
      assert(await page.locator('#sidebar-toggle').evaluate(el => el === document.activeElement));
    }

    const search = page.locator('#search-input');
    await search.fill('CSE 4513 scrum');
    await page.locator('.search-result-item').first().waitFor({ state: 'visible' });
    assert.equal(await page.locator('.search-result-item').count(), searchData.filter(item => [item.h, item.t, item.c].some(value => value.toLowerCase().includes('scrum'))).length);
    await search.fill('software');
    const expectedMatches = searchData.filter(item => [item.h, item.t, item.c, item.n, item.course].some(value => value.toLowerCase().includes('software'))).length;
    assert(expectedMatches > 12);
    assert.equal(await page.locator('.search-result-item').count(), expectedMatches);
    const lastHref = await page.locator('.search-result-item').last().getAttribute('href');
    const lastUrl = new URL(lastHref, page.url()).href;
    await search.press('ArrowUp');
    assert.equal(await search.getAttribute('aria-activedescendant'), `search-option-${expectedMatches - 1}`);
    await search.press('Enter');
    await page.waitForURL(lastUrl);
    await page.locator('#search-input').fill('Unambiguousness');
    const result = page.locator('.search-result-item').first();
    await result.waitFor({ state: 'visible' });
    assert((await result.getAttribute('href')).startsWith('../../../courses/cse-4513/notes/'));
    await page.locator('#search-input').press('Enter');
    await page.waitForURL(/note-06-requirement-analysis-and-specification\.html#/);
    await page.goto(`${origin}${prefix}courses/cse-4513/notes/note-13-clean-coding.html`);
    const example = page.locator('.code-container').nth(5);
    const code = await example.locator('code').textContent();
    assert(code.startsWith('\t\n'), 'Source tab on the blank code line was changed');
    await example.locator('.btn-copy').click();
    await page.waitForFunction(() => typeof window.__copiedText === 'string');
    assert.equal(await page.evaluate(() => window.__copiedText), code, 'Copying code changed characters or indentation');
    for (const mode of ['denied', 'unavailable', 'false', 'throws']) {
      await page.evaluate(mode => {
        window.__fallbackText = undefined;
        window.__fallbackCalls = 0;
        Object.defineProperty(navigator, 'clipboard', { configurable: true, value: mode === 'unavailable' ? undefined : {
          writeText() { return Promise.reject(new Error('Permission denied fixture')); }
        } });
        document.execCommand = command => {
          if (command !== 'copy') throw new Error('Unexpected clipboard operation');
          window.__fallbackCalls++;
          window.__fallbackText = document.activeElement.value;
          if (mode === 'throws') throw new Error('Fallback denied fixture');
          return mode !== 'false';
        };
      }, mode);
      const button = example.locator('.btn-copy');
      await button.focus();
      const scrollBefore = await page.evaluate(() => scrollY);
      await button.press('Enter');
      await page.waitForFunction(() => window.__fallbackCalls === 1);
      assert.equal(await page.evaluate(() => window.__fallbackText), code);
      assert(await button.evaluate(el => el === document.activeElement), 'Clipboard fallback lost keyboard focus');
      assert.equal(await page.evaluate(() => scrollY), scrollBefore, 'Clipboard fallback moved the page');
      assert.equal(await page.locator('textarea').count(), 0, 'Clipboard fallback left temporary elements behind');
      const success = mode === 'denied' || mode === 'unavailable';
      assert.equal(await button.innerText(), success ? 'Copied!' : 'Copy failed');
      const announcement = await example.locator('[role="status"]').textContent();
      assert(announcement.includes(success ? 'Code copied.' : 'Select the code and copy it manually.'));
    }
    for (const courseId of ['cse-4105', 'phy-4141', 'math-4141', 'cse-4303']) {
      await page.goto(`${origin}${prefix}courses/${courseId}/index.html`);
      await assertDonationsHidden();
      assert(await page.locator('#notes .word-download').count() > 0, `Missing notes for ${courseId}`);
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), `Course hub overflows at ${viewport.width}px: ${courseId}`);
    }
    await page.goto(`${origin}${prefix}index.html`);
    await assertDonationsHidden();
    assert.equal(await page.locator('#general-resources a[download]').count(), 3, 'General resources disappeared.');
    await page.goto(`${origin}${prefix}courses/cse-4303/notes/note-01-asymptotic-complexity-and-big-o-notation.html`);
    assert(await page.locator('article code sup').count() >= 3, 'Complexity exponents were flattened.');
    await page.goto(`${origin}${prefix}courses/cse-4305/notes/note-10-chapter-10-computer-arithmetic.html`);
    assert(await page.locator('article code s').count() >= 6, 'Crossed-out arithmetic became unmarked text.');
    await page.goto(`${origin}${prefix}courses/cse-4503/notes/note-07-8086-hardware-specifications.html`);
    assert(await page.locator('.note-heading .math-inline').count() >= 11, 'Equation-only headings disappeared.');
    const bars = await page.evaluate(() => {
      const fixture = document.createElement('div');
      fixture.innerHTML = '<span class="math-frac"><span class="math-num">n</span><span class="math-den">k</span></span><span class="math-stack"><span class="math-stack-top">n</span><span class="math-stack-bottom">k</span></span>';
      document.body.appendChild(fixture);
      const styles = ['.math-num', '.math-stack-top'].map(selector => getComputedStyle(fixture.querySelector(selector)).borderBottomStyle);
      fixture.remove();
      return styles;
    });
    assert.deepEqual(bars, ['solid', 'none'], 'Word noBar stacks must not display a division bar');
    assert.deepEqual(errors, [], 'Browser JavaScript errors');
    assert.deepEqual(missing, [], 'Missing local assets');
    await context.close();
  }
  console.log('Desktop/mobile browser checks passed: modal focus, diagram activation, navigation, project-prefix search, and exact copied code.');
} finally {
  if (browser) await browser.close();
  await new Promise(resolve => server.close(resolve));
}
