import assert from 'node:assert/strict';
import { readFile, readdir } from 'node:fs/promises';
import { join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { chromium } from 'playwright';

const docs = fileURLToPath(new URL('../docs/', import.meta.url));
const css = await readFile(join(docs, 'assets/css/style.css'), 'utf8');
const prism = await readFile(join(docs, 'assets/js/prism.js'), 'utf8');
const browser = await chromium.launch({ headless: true, ...(process.env.PLAYWRIGHT_CHANNEL ? { channel: process.env.PLAYWRIGHT_CHANNEL } : {}) });
try {
  for (const viewport of [{ width: 1280, height: 900 }, { width: 375, height: 812 }]) {
    const page = await browser.newPage({ viewport });
    await page.route('**/*', route => route.abort());
    async function article(path) {
      const html = await readFile(resolve(docs, path), 'utf8');
      const body = html.match(/<article class="note-body">([\s\S]*?)<\/article>/)[1];
      await page.setContent(`<style>${css}</style><article class="note-body">${body}</article>`);
    }
    await article('courses/cse-4303/notes/note-02-binary-search-trees-and-avl-trees.html');
    const trace = await page.locator('td p > code').evaluateAll(nodes =>
      nodes.filter(n => /^ +inorder\(/.test(n.textContent)).slice(0, 3).map(n => n.innerText));
    assert.deepEqual(trace, ['    inorder(4)', '        inorder(2)', '            inorder(NULL)'],
      'Tree recursion lost its visible indentation.');
    await article('courses/cse-4305/notes/note-10-chapter-10-computer-arithmetic.html');
    const multiplication = await page.locator('p > code').evaluateAll(nodes => {
      const start = nodes.findIndex(n => n.textContent === '    1011');
      return nodes.slice(start, start + 7).map(n => n.innerText);
    });
    assert.deepEqual(multiplication, ['    1011', '   x1101', '    1011', '   0000', '  1011', ' 1011  _', '10001111']);
    await article('courses/hum-4441/notes/note-10-technological-hazards-and-risk-assessments.html');
    const risk = page.locator('.word-light-cell > .math-block').first();
    const riskColors = await risk.evaluate(n => [getComputedStyle(n).backgroundColor, getComputedStyle(n.parentElement).backgroundColor]);
    assert.deepEqual(riskColors, ['rgba(0, 0, 0, 0)', 'rgb(255, 214, 112)'], 'An equation hid the risk category.');
    await article('courses/cse-4549/notes/note-02-single-server-queuing-system.html');
    const formula = page.locator('.math-block').filter({hasText: 'arrival occurs'}).first();
    assert(await formula.evaluate(n => n.scrollWidth <= n.clientWidth || getComputedStyle(n).overflowX === 'auto'),
      'A wide formula cannot be scrolled into view.');
    await article('courses/cse-4107/notes/note-17-star-patterns.html');
    const starColumns = await page.locator('.word-mono-line').evaluateAll(rows => rows.map(row => {
      const walker = document.createTreeWalker(row, NodeFilter.SHOW_TEXT);
      const columns = [];
      while (walker.nextNode()) {
        const node = walker.currentNode;
        for (let i = 0; i < node.length; i++) {
          if (node.data[i] !== '*') continue;
          const range = document.createRange();
          range.setStart(node, i); range.setEnd(node, i + 1);
          columns.push(range.getBoundingClientRect().left);
        }
      }
      return columns;
    }));
    assert.equal(starColumns.length, 36, 'A pattern row was omitted.');
    const close = (a, b) => assert(Math.abs(a - b) < 1, `Star columns do not align: ${a} vs ${b}`);
    for (let i = 1; i < 4; i++) starColumns[i].forEach((x, j) => close(x, starColumns[0][j]));
    close(starColumns[4][0], starColumns[0][1]);
    close(starColumns[5][0], starColumns[0][2]);
    close(starColumns[20][0], starColumns[22][2]);
    starColumns[21].forEach((x, j) => close(x, starColumns[22][j + 1]));
    await article('courses/math-4241/notes/note-differential-equations-chapter-04-ed32f2c7056b.html');
    const script = page.locator('[data-math-script="script"]');
    assert((await script.allTextContents()).includes('𝒟'), 'Script differential operator became an ordinary D.');
    assert.equal(await script.first().evaluate(el => getComputedStyle(el).fontStyle), 'normal');
    await article('courses/math-4441/notes/note-05-multiple-random-variables-and-random-vectors.html');
    assert((await page.locator('[data-math-script="double-struck"]').allTextContents()).includes('𝕏'), 'Random-vector alphabet was lost.');
    assert.equal(await page.locator('.math-style-b').first().evaluate(el => getComputedStyle(el).fontWeight), '700', 'Bold vector notation became an ordinary scalar.');
    assert.equal(await page.locator('.math-style-p').first().evaluate(el => getComputedStyle(el).fontStyle), 'normal', 'An upright mathematical run was italicized.');
    await article('courses/math-4341/notes/note-05-determinants.html');
    const crossed = page.locator('.math-inline s');
    assert(await crossed.count() > 0, 'Invalid determinant identities lost their strikethrough.');
    assert((await crossed.first().evaluate(el => getComputedStyle(el).textDecorationLine)).includes('line-through'));
    await article('courses/cse-4621/notes/note-15-decision-trees.html');
    const annotated = page.locator('pre code.math-annotated-code');
    assert.equal(await annotated.count(), 1);
    assert((await annotated.locator('sub').allTextContents()).includes('i'), 'Typed pseudocode subscripts disappeared.');
    const before = await annotated.textContent();
    assert(before.includes('\n    If '), 'Pseudocode indentation disappeared.');
    assert.equal(await annotated.evaluate(el => el.innerText), before, 'The browser collapsed visible code whitespace.');
    assert.equal(await annotated.evaluate(el => getComputedStyle(el).whiteSpace), 'pre');
    await page.addScriptTag({ content: prism });
    await page.evaluate(() => window.Prism.highlightAll());
    assert.equal(await annotated.textContent(), before, 'Highlighting modified annotated code.');
    await article('courses/cse-4635/notes/note-06-request-dispatchers.html');
    const snippets = await page.locator('pre code').allTextContents();
    assert(snippets.some(code => code.includes('rd1.forward(request, response);')));
    assert(!snippets.some(code => code.trim() === 'JAVA'), 'A language label became executable example code.');
    const beforeHighlight = await page.locator('pre code').allTextContents();
    await page.addScriptTag({ content: prism });
    await page.evaluate(() => window.Prism.highlightAll());
    assert.deepEqual(await page.locator('pre code').allTextContents(), beforeHighlight);

    await article('courses/cse-4635/notes/note-18-web-services.html');
    const soap = page.locator('td pre code').filter({ hasText: 'SOAP-ENV:Envelope' });
    assert.equal(await soap.count(), 1, 'Table-contained XML was not converted as a code listing.');
    const soapText = await soap.textContent();
    assert(soapText.includes('\n    <soap:Body>') && soapText.includes('\n            <EmployeeID>int</EmployeeID>'));
    assert.equal(await soap.innerText(), soapText, 'The browser collapsed table code indentation.');
    assert.equal(await soap.evaluate(el => getComputedStyle(el).whiteSpace), 'pre');
    await page.addScriptTag({ content: prism });
    await page.evaluate(() => window.Prism.highlightAll());
    assert.equal(await soap.textContent(), soapText, 'Highlighting modified table code.');
    assert.equal(await soap.locator('a.doc-link').getAttribute('href'), 'http://www.w3.org/2001/12/soap-envelope', 'Highlighting removed a code link.');
    await article('courses/cse-4615/notes/note-01-chapter-01-computer-networks-and-the-internet.html');
    assert.equal(await page.locator('h2#what-is-the-internet .word-number').textContent(), '1.1');
    assert.equal(await page.locator('h3#a-nuts-and-bolts-description .word-number').textContent(), '1.1.1');
    await article('courses/cse-4621/notes/note-17-cluster-analysis.html');
    assert.deepEqual(await page.locator('li > .word-number').allTextContents(), ['2.1', '2.2', '2.1', '2.2', '2.3', '2.4']);

    // Open the extracted SVG itself: cropping must work without the website's CSS.
    const imageDir = join(docs, 'courses/cse-4205/images/note-05');
    const file = (await readdir(imageDir)).find(name => /^image10-view-.*\.svg$/.test(name));
    assert(file);
    const svg = await readFile(join(imageDir, file), 'utf8');
    await page.setContent(svg);
    const crop = await page.locator('svg').first().evaluate(el => ({
      x: el.viewBox.baseVal.x, y: el.viewBox.baseVal.y,
      width: el.viewBox.baseVal.width, height: el.viewBox.baseVal.height,
      overflow: getComputedStyle(el).overflow,
    }));
    assert(crop.x > 0 && crop.y > 0 && crop.width < 450 && crop.height < 250);
    assert.equal(crop.overflow, 'hidden');
    await page.close();
  }
  console.log('Content browser checks passed on desktop/mobile: mathematical alphabets, code whitespace/subscripts, highlighting, source labels and standalone cropped SVGs.');
} finally {
  await browser.close();
}
