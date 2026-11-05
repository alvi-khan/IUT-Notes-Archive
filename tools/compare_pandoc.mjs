import { readFile, writeFile, mkdir, stat } from 'node:fs/promises';
import { resolve, dirname, join, relative, isAbsolute } from 'node:path';
import { spawn } from 'node:child_process';
import { createHash } from 'node:crypto';
import { chromium } from 'playwright';
import { inspectDocuments } from './pandoc_dom.mjs';

const planPath = resolve(process.argv[2]);
const plan = JSON.parse((await readFile(planPath, 'utf8')).replace(/^\uFEFF/, ''));
const output = dirname(planPath);
function run(executable, args, cwd) {
  return new Promise((accept, reject) => {
    const process = spawn(executable, args, { cwd, windowsHide: true });
    let stdout = '', stderr = '';
    process.stdout.on('data', chunk => stdout += chunk);
    process.stderr.on('data', chunk => stderr += chunk);
    process.on('error', reject);
    process.on('close', code => accept({ code, stdout, stderr }));
  });
}
const version = (await run(plan.pandoc, ['--version'], output)).stdout.split(/\r?\n/)[0];
const escape = text => String(text).replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const url = path => path.split(/[\\/]/).map(encodeURIComponent).join('/');
const local = (from, to) => url(relative(from, to));
function difference(a, b) {
  let i = 0;
  while (i < Math.min(a.length,b.length) && a[i] === b[i]) i++;
  if (i === a.length && i === b.length) return null;
  return { offset:i, current:a.slice(Math.max(0,i-100),i+220), pandoc:b.slice(Math.max(0,i-100),i+220), currentLength:a.length, pandocLength:b.length };
}
async function imageHashes(images, base) {
  return Promise.all(images.map(async image => {
    const src = image.src;
    if (!src || /^[a-z]+:/i.test(src) && !isAbsolute(src)) return { ...image, status:'external-or-embedded' };
    const path = resolve(base, decodeURIComponent(src));
    try {
      const bytes = await readFile(path);
      return { ...image, hash:createHash('sha256').update(bytes).digest('hex'), bytes:bytes.length };
    } catch (error) { return { ...image, status:'unavailable', error:error.code }; }
  }));
}
// Fixed concurrency keeps Pandoc CPU/memory use bounded on large math documents.
let next = 0, converted = 0;
const conversions = new Map();
await Promise.all(Array.from({length:4}, async () => {
  while (next < plan.records.length) {
    const record = plan.records[next++];
    const fingerprint = JSON.stringify({ version, hash:record.sourceHash, format:'docx+styles/html5/mathml/v1' });
    const fingerprintPath = join(record.directory,'reference-fingerprint.json');
    let cached = false;
    if (plan.reuse) try { cached = (await readFile(fingerprintPath,'utf8')) === fingerprint && (await stat(join(record.directory,'reference.html'))).isFile(); } catch {}
    let result;
    if (cached) result = { code:0, stderr:await readFile(join(record.directory,'pandoc-warnings.txt'),'utf8'), cached:true };
    else {
      result = await run(plan.pandoc, [record.source,'--from=docx+styles','--to=html5','--standalone','--math-method=mathml','--wrap=none','--preserve-tabs','--extract-media=media','--metadata=title:Pandoc reference','--metadata=lang:en','--output=reference.html'], record.directory);
      await writeFile(join(record.directory,'pandoc-warnings.txt'),result.stderr);
      if (result.code === 0) await writeFile(fingerprintPath,fingerprint);
    }
    conversions.set(record.directory,result);
    if (++converted % 50 === 0 || converted === plan.records.length) console.log(`Pandoc references: ${converted}/${plan.records.length}`);
  }
}));

const browser = await chromium.launch({ headless:true, ...(process.env.PLAYWRIGHT_CHANNEL ? {channel:process.env.PLAYWRIGHT_CHANNEL} : {}) });
const summaries = [];
try {
  const page = await browser.newPage();
  await page.route('**/*', route => route.abort());
  for (const [index, record] of plan.records.entries()) {
    const conversion = conversions.get(record.directory);
    if (conversion.code !== 0) {
      summaries.push({ source:record.sourceRelative, directory:relative(output,record.directory), error:`Pandoc exited ${conversion.code}`, warnings:conversion.stderr });
      continue;
    }
    const [currentHtml,referenceHtml,sourceXml] = await Promise.all([
      readFile(record.current,'utf8'), readFile(join(record.directory,'reference.html'),'utf8'), readFile(join(record.directory,'source.xml'),'utf8')
    ]);
    let comparison;
    try { comparison = await page.evaluate(inspectDocuments,{currentHtml,referenceHtml,sourceXml}); }
    catch (error) { summaries.push({source:record.sourceRelative,directory:relative(output,record.directory),error:error.message}); continue; }
    const proseDifference = difference(comparison.prose.current,comparison.prose.pandoc);
    await writeFile(join(record.directory,'current-text.txt'),comparison.prose.current);
    await writeFile(join(record.directory,'pandoc-text.txt'),comparison.prose.pandoc);
    const images = {
      current:await imageHashes(comparison.images.current,dirname(record.current)),
      pandoc:await imageHashes(comparison.images.pandoc,record.directory)
    };
    const sameImageBytes = images.current.length === images.pandoc.length && images.current.every((im,i)=>im.hash && im.hash===images.pandoc[i].hash);
    const tableDifference = JSON.stringify(comparison.tables.current) !== JSON.stringify(comparison.tables.pandoc);
    const listDifference = JSON.stringify(comparison.lists.current) !== JSON.stringify(comparison.lists.pandoc);
    const summary = {
      source:record.sourceRelative,directory:relative(output,record.directory),
      proseDifference,codeBlocks:comparison.code.currentCount,sourceCodeBlocks:comparison.code.sourceCount,
      exactCodeDifferences:comparison.code.differences.length,pandocPreformattedBlocks:comparison.code.pandocPreformattedCount,
      equations:comparison.math.currentCount,pandocEquations:comparison.math.pandocCount,matchingEquationSignatures:comparison.math.matching,
      equationDifferences:comparison.math.differences.length,unsupportedEquationComparisons:comparison.math.unsupported,
      images:images.current.length,pandocImages:images.pandoc.length,sameImageBytes,
      tableDifference,listDifference,warnings:conversion.stderr
    };
    // Full formula differences live per document; the top-level index stays small.
    delete comparison.prose;
    await writeFile(join(record.directory,'comparison.json'),JSON.stringify({...summary,...comparison,images},null,2));
    const notes = [
      proseDifference ? 'Prose/order differs: inspect the first difference below.' : 'Normalized prose and reading order agree.',
      `${summary.exactCodeDifferences} exact source-to-current code discrepancies across ${summary.sourceCodeBlocks} listings. Pandoc exposes ${summary.pandocPreformattedBlocks} preformatted blocks.`,
      `${summary.matchingEquationSignatures}/${summary.equations} equation signatures agree; ${summary.equationDifferences} need review, including ${summary.unsupportedEquationComparisons} unsupported comparisons.`,
      `${summary.images} current images / ${summary.pandocImages} Pandoc images; ${sameImageBytes?'identical ordered bytes':'media representations differ or require review'}.`,
      `Table grids ${tableDifference?'differ':'agree'}; list inventories ${listDifference?'differ':'agree'}.`
    ];
    const examples = comparison.math.differences.slice(0,20).map(d=>`<details><summary>Equation ${d.index}</summary><p>Current: <code>${escape(d.current?.signature??'missing')}</code></p><p>Pandoc: <code>${escape(d.pandoc?.signature??'missing')}</code></p><p>Unsupported: ${escape([...(d.current?.unsupported??[]),...(d.pandoc?.unsupported??[])].join(', '))}</p></details>`).join('');
    await writeFile(join(record.directory,'review.html'),`<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Pandoc comparison</title><style>body{font:16px system-ui;margin:24px;line-height:1.5}a{color:#185abc}.pair{display:grid;grid-template-columns:1fr 1fr;gap:12px}iframe{width:100%;height:75vh;border:1px solid #aaa}pre,code{white-space:pre-wrap;overflow-wrap:anywhere}details{margin:12px 0}@media(max-width:800px){.pair{grid-template-columns:1fr}}</style><h1>${escape(record.sourceRelative)}</h1><p><a href="${local(record.directory,join(output,'index.html'))}">Report index</a> · <a href="${local(record.directory,record.source)}">Original Word document</a> · <a href="comparison.json">Full machine-readable comparison</a> · <a href="pandoc-warnings.txt">Pandoc warnings</a></p><ul>${notes.map(n=>`<li>${escape(n)}</li>`).join('')}</ul>${proseDifference?`<h2>First prose difference at character ${proseDifference.offset}</h2><pre>Current: ${escape(proseDifference.current)}\nPandoc: ${escape(proseDifference.pandoc)}</pre>`:''}<h2>Equation differences (first 20; all are in comparison.json)</h2>${examples}<h2>Full HTML</h2><div class="pair"><section><h3>Current site</h3><iframe loading="lazy" title="Current site" src="${local(record.directory,record.current)}"></iframe></section><section><h3>Pandoc reference</h3><iframe loading="lazy" title="Pandoc reference" src="reference.html"></iframe></section></div></html>`);
    summaries.push(summary);
    if ((index+1)%50===0 || index+1===plan.records.length) console.log(`Compared: ${index+1}/${plan.records.length}`);
  }
} finally { await browser.close(); }

const total = key => summaries.reduce((n,s)=>n+(Number(s[key])||0),0);
const counts = {
  documents:summaries.length,failed:summaries.filter(s=>s.error).length,
  proseDifferences:summaries.filter(s=>s.proseDifference).length,
  codeBlocks:total('sourceCodeBlocks'),exactCodeDifferences:total('exactCodeDifferences'),
  equations:total('equations'),matchingEquationSignatures:total('matchingEquationSignatures'),
  equationDifferences:total('equationDifferences'),unsupportedEquationComparisons:total('unsupportedEquationComparisons'),
  imageCountDifferences:summaries.filter(s=>!s.error&&s.images!==s.pandocImages).length,
  tableDifferences:summaries.filter(s=>s.tableDifference).length,listDifferences:summaries.filter(s=>s.listDifference).length,
  documentsWithWarnings:summaries.filter(s=>s.warnings?.trim()).length
};
await writeFile(join(output,'summary.json'),JSON.stringify({version,created:new Date().toISOString(),counts,documents:summaries},null,2));
await writeFile(join(output,'index.html'),`<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Pandoc audit</title><style>body{font:16px system-ui;margin:24px;line-height:1.5}table{border-collapse:collapse;width:100%}td,th{padding:8px;border-bottom:1px solid #ddd;text-align:left}input{padding:10px;width:min(90%,600px)}.table{overflow:auto}a{color:#185abc}</style><h1>Pandoc differential audit</h1><p>${escape(version)} · ${counts.documents} documents · <a href="summary.json">JSON summary</a></p><p>This is a review queue, not a claim that either converter is infallible. Formula signatures preserve operands and supported fraction/script/root/matrix structures; they are not a proof of mathematical equivalence or complete base-scope/typographic parity. Unsupported structures and unmatched signatures remain explicit. Exact code is checked independently against Word XML because Pandoc does not retain every archive listing as preformatted code. Image bytes can differ because Word/Pandoc select different cached formats or apply crops. Native diagrams need source review.</p><pre>${escape(JSON.stringify(counts,null,2))}</pre><label>Filter documents <input id="filter" type="search"></label><div class="table"><table><thead><tr><th>Document</th><th>Prose</th><th>Exact code discrepancies</th><th>Equations needing review</th><th>Images current/Pandoc</th><th>Warnings</th></tr></thead><tbody>${summaries.map(s=>`<tr><td><a href="${url(s.directory)}/review.html">${escape(s.source)}</a>${s.error?`<p>${escape(s.error)}</p>`:''}</td><td>${s.error?'error':s.proseDifference?'review':'agree'}</td><td>${s.exactCodeDifferences??'—'}</td><td>${s.equationDifferences??'—'} / ${s.equations??'—'}</td><td>${s.images??'—'} / ${s.pandocImages??'—'}</td><td>${s.warnings?.trim()?'yes':'no'}</td></tr>`).join('')}</tbody></table></div><script>document.querySelector('#filter').addEventListener('input',e=>{for(const row of document.querySelectorAll('tbody tr'))row.hidden=!row.textContent.toLowerCase().includes(e.target.value.toLowerCase())})</script></html>`);
console.log(JSON.stringify({version,...counts,report:join(output,'index.html')},null,2));
if(counts.failed) process.exitCode=1;
