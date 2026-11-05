import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { chromium } from 'playwright';

const fixture = await mkdtemp(join(tmpdir(), 'iut-math-browser-'));
let browser;
try {
  const htmlPath = join(fixture, 'math.html');
  execFileSync('pwsh', ['-NoProfile', '-File', fileURLToPath(new URL('./test_math.ps1', import.meta.url)), '-HtmlOutput', htmlPath]);
  const html = await readFile(htmlPath, 'utf8');
  const prism = await readFile(new URL('../docs/assets/js/prism.js', import.meta.url), 'utf8');
  browser = await chromium.launch({ headless: true, ...(process.env.PLAYWRIGHT_CHANNEL ? { channel: process.env.PLAYWRIGHT_CHANNEL } : {}) });
  for (const viewport of [{ width: 1280, height: 900 }, { width: 375, height: 812 }]) {
    const page = await browser.newPage({ viewport });
    await page.route('**/*', route => route.abort());
    await page.setContent(html);
    await page.addScriptTag({ content: prism });
    await page.evaluate(() => window.Prism.highlightAll());
    assert.equal(await page.locator('#annotated code .math-inline sub').textContent(), '1', 'Syntax highlighting erased code annotations.');
    const scripts = await page.locator('#paired .math-scripts').evaluate(group => {
      const lower = group.querySelector('sub').getBoundingClientRect();
      const upper = group.querySelector('sup').getBoundingClientRect();
      return { offset: Math.abs(lower.x - upper.x), overlap: upper.bottom - lower.top };
    });
    assert(scripts.offset < 1 && scripts.overlap <= 1, 'Paired scripts must share a column without overlap.');
    assert.equal(await page.locator('#annotated code').textContent(), 'f();\n\t// c1 <n', 'Annotated code lost text or whitespace in the browser.');
    for (const id of ['integral', 'summation']) {
      const boxes = await page.locator(`#${id} .math-nary`).evaluate(element => {
        const box = selector => {
          const r = element.querySelector(selector).getBoundingClientRect();
          return { x: r.x, y: r.y, right: r.right, bottom: r.bottom, width: r.width, height: r.height };
        };
        return { symbol: box('.math-nary-symbol'), lower: box('.math-nary-lower'), upper: box('.math-nary-upper'), operator: box('.math-nary-operator'), body: box('.math-nary-body') };
      });
      const { symbol, lower, upper, operator, body } = boxes;
      assert(symbol.width > 0 && symbol.height > 0);
      assert(body.x >= operator.right - 1, 'Limits overlapped the operand.');
      if (id === 'integral') {
        assert(lower.x >= symbol.right - 1 && upper.x >= symbol.right - 1, 'Side limits were not beside the integral.');
        assert(upper.bottom <= lower.y + 1, 'Upper and lower limits overlapped.');
      } else {
        assert(upper.bottom <= symbol.y + 1 && lower.y >= symbol.bottom - 1, 'Summation limits were not above and below the operator.');
      }
    }
    for (const id of ['reaction', 'groupTop']) {
      const positions = await page.locator(`#${id} .math-group`).evaluate(element => {
        const symbol = element.querySelector('.math-group-symbol').getBoundingClientRect();
        const body = element.querySelector('.math-group-body').getBoundingClientRect();
        return { symbolY: symbol.y, symbolBottom: symbol.bottom, bodyY: body.y, bodyBottom: body.bottom };
      });
      if (id === 'reaction') assert(positions.symbolY >= positions.bodyBottom - 1, 'Reaction arrow must remain below its catalyst annotation.');
      else assert(positions.symbolBottom <= positions.bodyY + 1, 'Top grouping character must remain above the expression.');
    }
    const accent = await page.locator('#accent .math-accent').evaluate(element => {
      const mark = element.querySelector('.math-accent-mark').getBoundingClientRect();
      const base = element.querySelector('.math-accent-body').getBoundingClientRect();
      return { markBottom: mark.bottom, baseY: base.y, markX: mark.x + mark.width / 2, baseX: base.x + base.width / 2 };
    });
    assert(accent.markBottom <= accent.baseY + 1 && Math.abs(accent.markX - accent.baseX) < 1, 'Accent was detached from its base.');
    const overline = await page.locator('#overline .math-accent-mark').evaluate(element => ({ border: getComputedStyle(element).borderTopWidth, width: element.getBoundingClientRect().width, baseWidth: element.nextElementSibling.getBoundingClientRect().width }));
    assert(parseFloat(overline.border) > 0 && overline.width >= overline.baseWidth, 'Overline did not span the whole expression.');
    for (const id of ['limLow', 'limUpp']) {
      const limit = await page.locator(`#${id} .math-limit`).evaluate(element => {
        const base = element.querySelector('.math-limit-body').getBoundingClientRect();
        const script = element.querySelector('.math-limit-script').getBoundingClientRect();
        return { baseY: base.y, baseBottom: base.bottom, scriptY: script.y, scriptBottom: script.bottom };
      });
      if (id === 'limLow') assert(limit.scriptY >= limit.baseBottom - 1);
      else assert(limit.scriptBottom <= limit.baseY + 1);
    }
    const prescript = await page.locator('#prescript .math-prescript').evaluate(element => {
      const base = element.querySelector('.math-prescript-body').getBoundingClientRect();
      const lower = element.querySelector('.math-prescript-lower').getBoundingClientRect();
      const upper = element.querySelector('.math-prescript-upper').getBoundingClientRect();
      return { baseX: base.x, lowerRight: lower.right, upperRight: upper.right, upperBottom: upper.bottom, lowerY: lower.y };
    });
    assert(prescript.lowerRight <= prescript.baseX + 1 && prescript.upperRight <= prescript.baseX + 1 && prescript.upperBottom <= prescript.lowerY + 1, 'Left scripts changed position.');
    const cells = await page.locator('#matrix .math-matrix-cell').evaluateAll(elements => elements.map(element => { const r = element.getBoundingClientRect(); return { x: r.x, y: r.y, bottom: r.bottom }; }));
    assert.equal(cells.length, 4);
    assert(cells[0].x < cells[1].x && cells[2].x < cells[3].x && cells[2].y >= cells[0].bottom - 1, 'Matrix rows or columns collapsed.');
    const rows = await page.locator('#eqArray .math-equation-row').evaluateAll(elements => elements.map(element => { const r = element.getBoundingClientRect(); return { y: r.y, bottom: r.bottom }; }));
    assert(rows[1].y >= rows[0].bottom - 1, 'Equation array rows collapsed.');
    assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), 'Equation fixtures overflowed the mobile viewport.');
    await page.close();
  }
  console.log('Desktop/mobile math layout passed: accents, matrices, limits, prescripts, equation arrays, n-ary operators and reaction annotations.');
} finally {
  if (browser) await browser.close();
  assert.equal(dirname(resolve(fixture)), resolve(tmpdir()));
  assert(resolve(fixture).startsWith(join(resolve(tmpdir()), 'iut-math-browser-')));
  await rm(fixture, { recursive: true, force: true });
}
