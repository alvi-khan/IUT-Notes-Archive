// Runs inside a browser's isolated DOMParser. It never calls the site converter.
export function inspectDocuments({ currentHtml, referenceHtml, sourceXml }) {
  const html = text => new DOMParser().parseFromString(text, 'text/html');
  const current = html(currentHtml), reference = html(referenceHtml);
  const source = new DOMParser().parseFromString(sourceXml, 'application/xml');
  if (source.querySelector('parsererror')) throw new Error('Invalid source Word XML');
  const w = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main';
  const m = 'http://schemas.openxmlformats.org/officeDocument/2006/math';
  const children = n => [...n.childNodes];
  const elements = n => [...n.children];
  const cls = (n, name) => n.nodeType === 1 && n.classList.contains(name);
  const named = (n, name) => elements(n).find(c => c.localName === name);
  const val = n => n?.getAttributeNS(w, 'val') ?? '';
  const pprop = (p, name) => named(named(p, 'pPr') ?? p.ownerDocument.createElement('empty'), name);
  const unwrap = n => n ? elements(n).flatMap(c => c.namespaceURI === w && c.localName === 'sdt' ? unwrap(named(c, 'sdtContent')) : [c]) : [];
  const norm = s => s.replace(/🡨/gu,'←').replace(/🡪/gu,'→').replace(/⟧⟦(sub|sup|strike):/g, (whole, type, offset, text) => {
    const opening = text.lastIndexOf('⟦', offset);
    return text.slice(opening).startsWith(`⟦${type}:`) ? '' : whole;
  }).replace(/\s+/gu, ' ').trim();
  const enabled = n => !!n && !['0','false','off','none'].includes(val(n));
  const markers = new Set(['C#','CSHARP','JAVA','JAV','C','C++','CPP','PYTHON','PY','SQL','BASH','SH','PSEUDOCODE','XML','HTML','JAVASCRIPT','JS','JSON']);
  function isCode(p) {
    if (p.namespaceURI !== w || p.localName !== 'p') return false;
    const style = val(pprop(p, 'pStyle')), fill = pprop(p, 'shd')?.getAttributeNS(w, 'fill');
    return ['HTMLPreformatted','CodeLanguage'].includes(style) || fill === '0F0F0F' ||
      (fill && !['auto','FFFFFF','none'].includes(fill) && [...p.getElementsByTagNameNS(w, 'rFonts')].some(n => /Mono|Consolas|Courier/.test(n.getAttributeNS(w, 'ascii') ?? '')));
  }
  function sourceText(n) {
    if (!n) return '';
    if (n.namespaceURI === m && n.localName === 'oMath') return '§MATH§';
    if (n.localName.endsWith('Pr')) return '';
    if (n.localName === 'AlternateContent') return sourceText(named(n, 'Fallback') ?? named(n, 'Choice'));
    if (n.namespaceURI === w) {
      if (n.localName === 't') return n.textContent;
      if (['br','cr'].includes(n.localName)) return '\n';
      if (n.localName === 'tab') return '\t';
      if (n.localName === 'noBreakHyphen') return '\u2011';
      if (n.localName === 'softHyphen') return '\u00ad';
      if (n.localName === 'sym') {
        const font = n.getAttributeNS(w, 'font'), code = n.getAttributeNS(w, 'char');
        if (font === 'Wingdings' && /(?:F0)?DF$/i.test(code)) return '←';
        if (font === 'Wingdings' && /(?:F0)?E0$/i.test(code)) return '→';
        return `§UNSUPPORTED-SYMBOL:${font}:${code}§`;
      }
    }
    if (n.localName === 'symEx') return String.fromCodePoint(parseInt(n.getAttributeNS(n.namespaceURI, 'char'), 16));
    let text = children(n).map(sourceText).join('');
    if (n.namespaceURI === w && n.localName === 'r') {
      const rp = named(n, 'rPr'), align = val(rp && named(rp, 'vertAlign'));
      if (align === 'subscript') text = `⟦sub:${text}⟧`;
      if (align === 'superscript') text = `⟦sup:${text}⟧`;
      if (enabled(rp && named(rp, 'strike'))) text = `⟦strike:${text}⟧`;
    }
    return text;
  }
  const code = [];
  function collect(n) {
    const items = unwrap(n);
    for (let i = 0; i < items.length; i++) {
      const p = items[i];
      if (!isCode(p)) { if (p.children.length && !['drawing','pict','object'].includes(p.localName)) collect(p); continue; }
      const records = [];
      while (i < items.length) {
        const next = items[i];
        if (isCode(next)) records.push({ node: next, text: sourceText(next) });
        else if (next.localName === 'p' && !sourceText(next).trim() && i + 1 < items.length && isCode(items[i + 1])) records.push({ node: next, text: sourceText(next) });
        else break;
        i++;
      }
      i--;
      let label = '';
      if (records.length > 1) {
        const last = records.at(-1);
        if ((val(pprop(last.node, 'pStyle')) === 'CodeLanguage' || val(pprop(last.node, 'jc')) === 'right') && markers.has(last.text.trim().toUpperCase())) label = records.pop().text.trim();
      }
      const text = records.map(r => r.text).join('\n').replace(/^[\r\n]+|[\r\n]+$/g, '');
      if (text.trim()) code.push({ text, label });
    }
  }
  collect(source.getElementsByTagNameNS(w, 'body')[0]);
  function exactCode(n) {
    if (n.nodeType === 3) return n.data;
    if (n.nodeType !== 1) return '';
    if (cls(n, 'math-inline') || n.localName === 'math') return '§MATH§';
    if (n.localName === 'br') return '\n';
    let text = children(n).map(exactCode).join('');
    if (['sub','sup'].includes(n.localName)) text = `⟦${n.localName}:${text}⟧`;
    if (['s','del'].includes(n.localName)) text = `⟦strike:${text}⟧`;
    return text;
  }
  const article = current.querySelector('article.note-body');
  if (!article) throw new Error('Current page has no note-body article');
  const actualCode = [...article.querySelectorAll('pre code')].map(exactCode);
  const codeDifferences = [];
  for (let i = 0; i < Math.max(code.length, actualCode.length); i++) if (code[i]?.text !== actualCode[i]) codeDifferences.push({ index: i + 1, source: code[i]?.text ?? null, current: actualCode[i] ?? null });

  // Discard only known site chrome/static TOCs. Retain paragraph boundaries,
  // meaningful typed scripts/strikes, and mathematical placeholders in order.
  for (const n of reference.querySelectorAll('head,header#title-block-header')) n.remove();
  for (const n of reference.querySelectorAll('[data-custom-style]')) if (/^toc(?:\s*\d+|\s+heading)?$/i.test(n.getAttribute('data-custom-style'))) n.remove();
  for (const n of reference.querySelectorAll('.TOC-Heading')) n.remove();
  const body = source.getElementsByTagNameNS(w, 'body')[0], first = unwrap(body)[0];
  const title = current.querySelector('h1.note-title')?.textContent ?? '';
  if (first?.localName === 'p' && !/^Heading/.test(val(pprop(first, 'pStyle'))) &&
      norm([...first.getElementsByTagNameNS(w, 't')].map(n => n.textContent).join('')) === norm(title)) {
    const firstBlock = reference.body.firstElementChild;
    if (firstBlock && norm(firstBlock.textContent) === norm(title)) firstBlock.remove();
  }
  // Our language header precedes the listing; source/Pandoc labels follow it.
  [...article.querySelectorAll('.code-container')].forEach((container, i) => {
    container.querySelector('.code-header')?.remove();
    if (code[i]?.label) { const label = current.createElement('p'); label.textContent = code[i].label; container.append(label); }
  });
  function prose(n) {
    if (n.nodeType === 3) return n.data;
    if (n.nodeType !== 1) return '';
    if (cls(n,'heading-anchor') || cls(n,'word-number') || cls(n,'header-section-number') || n.localName === 'img') return '';
    if (cls(n,'math-inline') || n.localName === 'math' || cls(n,'math')) return ' §MATH§ ';
    if (n.localName === 'br') return ' ';
    let text = children(n).map(prose).join('');
    if (['sub','sup'].includes(n.localName)) text = text.replace(/^(\s*)([\s\S]*?)(\s*)$/, (_,before,inside,after)=>`${before}⟦${n.localName}:${inside}⟧${after}`);
    if (['s','del'].includes(n.localName)) text = `⟦strike:${text}⟧`;
    if (/^(p|div|li|td|th|tr|h[1-6]|pre|figure)$/.test(n.localName)) text = ` ${text} `;
    return text;
  }

  const unsupported = new Set();
  const canonicalText = text => text.replace(/[\u2061\u2062\u200b]/g,'').replace(/\u2212/g,'-').replace(/[\u2502\u2223]/g,'|').replace(/′/g,"'").replace(/″/g,"''").replace(/‴/g,"'''").replace(/\s+/gu,'');
  const latin = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz';
  const alphabets = {
    script: '𝒜ℬ𝒞𝒟ℰℱ𝒢ℋℐ𝒥𝒦ℒℳ𝒩𝒪𝒫𝒬ℛ𝒮𝒯𝒰𝒱𝒲𝒳𝒴𝒵𝒶𝒷𝒸𝒹ℯ𝒻ℊ𝒽𝒾𝒿𝓀𝓁𝓂𝓃ℴ𝓅𝓆𝓇𝓈𝓉𝓊𝓋𝓌𝓍𝓎𝓏',
    fraktur: '𝔄𝔅ℭ𝔇𝔈𝔉𝔊ℌℑ𝔍𝔎𝔏𝔐𝔑𝔒𝔓𝔔ℜ𝔖𝔗𝔘𝔙𝔚𝔛𝔜ℨ𝔞𝔟𝔠𝔡𝔢𝔣𝔤𝔥𝔦𝔧𝔨𝔩𝔪𝔫𝔬𝔭𝔮𝔯𝔰𝔱𝔲𝔳𝔴𝔵𝔶𝔷',
    'double-struck': '𝔸𝔹ℂ𝔻𝔼𝔽𝔾ℍ𝕀𝕁𝕂𝕃𝕄ℕ𝕆ℙℚℝ𝕊𝕋𝕌𝕍𝕎𝕏𝕐ℤ𝕒𝕓𝕔𝕕𝕖𝕗𝕘𝕙𝕚𝕛𝕜𝕝𝕞𝕟𝕠𝕡𝕢𝕣𝕤𝕥𝕦𝕧𝕨𝕩𝕪𝕫'
  };
  function styled(text, variant) {
    if (alphabets[variant]) return [...text].map(c => latin.includes(c) ? [...alphabets[variant]][latin.indexOf(c)] : c).join('');
    if (variant?.includes('bold')) {
      const plain = [...text].map(c => {
        const cp=c.codePointAt(0);
        return (cp>=0x1d400&&cp<=0x1d49b || cp>=0x1d6a8&&cp<=0x1d6e1 || cp>=0x1d71c&&cp<=0x1d755 || cp>=0x1d7ce&&cp<=0x1d7d7) ? c.normalize('NFKC') : c;
      }).join('');
      return `bold{${plain}}`;
    }
    return text;
  }
  const tag = (name,...args) => ['sub','sup','under','over'].includes(name) && args.every(a=>!a) ? '' : `${name}{${args.join('}{')}}`;
  function canon(n, variant = '') {
    if (n.nodeType === 3) return canonicalText(n.data);
    if (n.nodeType !== 1) return '';
    const cs = elements(n), each = () => children(n).map(c => canon(c, variant)).join('');
    if (n.localName === 'annotation') return '';
    if (n.namespaceURI === 'http://www.w3.org/1998/Math/MathML') {
      const v = n.getAttribute('mathvariant') ?? variant;
      if (['mi','mn','mo','mtext'].includes(n.localName)) return styled(canonicalText(n.textContent), v);
      if (['math','mrow','semantics','mstyle','mpadded','mphantom'].includes(n.localName)) {
        if (n.localName === 'mphantom') unsupported.add('MathML phantom');
        return children(n).map(c => canon(c,v)).join('');
      }
      if (n.localName === 'mspace') return '';
      if (n.localName === 'mfrac') return tag(n.getAttribute('linethickness') === '0' ? 'stack':'frac', ...cs.map(c => canon(c,v)));
      if (n.localName === 'msqrt') return tag('root','',each());
      if (n.localName === 'mroot') return tag('root',canon(cs[1],v),canon(cs[0],v));
      if (n.localName === 'msup' && !cs[0]?.textContent && cs[1]?.textContent === '∘') return '°';
      if (['msub','msup','msubsup'].includes(n.localName)) return canon(cs[0],v) + (n.localName !== 'msup' ? tag('sub',canon(cs[1],v)):'') + (n.localName !== 'msub' ? tag('sup',canon(cs.at(-1),v)):'');
      if (['munder','mover','munderover'].includes(n.localName)) {
        const base = canon(cs[0],v), accent = cs[1]?.textContent;
        if (n.localName === 'mover' && ['¯','‾','̅','→','⃗','ˆ','̂','˜','̃','˙','̇','¨','̈'].includes(accent)) return tag('accent',canonicalText(accent).normalize('NFD').replace(/[¯‾]/g,'̅').replace('→','⃗').replace('ˆ','̂').replace('˜','̃').replace('˙','̇').replace('¨','̈'),base);
        const nary = /^[∫-∳∑∏⋃⋀⨁]$/.test(cs[0]?.textContent ?? '');
        return base + (n.localName !== 'mover' ? tag(nary?'sub':'under',canon(cs[1],v)):'') + (n.localName !== 'munder' ? tag(nary?'sup':'over',canon(cs.at(-1),v)):'');
      }
      if (n.localName === 'mtable') return tag('array',...cs.map(c => canon(c,v)));
      if (n.localName === 'mtr') return tag('row',...cs.map(c => canon(c,v)));
      if (n.localName === 'mtd') return each();
      if (n.localName === 'menclose' && n.getAttribute('notation') === 'horizontalstrike') return tag('strike',each());
      unsupported.add(`MathML ${n.localName}`); return tag(`unsupported-${n.localName}`,each());
    }
    if (cls(n,'math-frac')) return tag('frac',...cs.map(c=>canon(c)));
    if (cls(n,'math-stack')) return tag('stack',...cs.map(c=>canon(c)));
    if (cls(n,'math-linear-frac')) { unsupported.add('linear fraction representation'); return tag('linear',canon(cs[0]),canon(cs.at(-1))); }
    if (cls(n,'math-accent')) return tag('accent',n.getAttribute('data-math-accent'),canon(n.querySelector('.math-accent-body')));
    if (cls(n,'math-bar')) return tag('accent',cls(n,'math-bar-top')?'̅':'_ ',each());
    if (cls(n,'math-limit')) return canon(n.querySelector('.math-limit-body'))+tag(cls(n,'math-limUpp')?'over':'under',canon(n.querySelector('.math-limit-script')));
    if (cls(n,'math-nary')) {
      const sub=n.querySelector('.math-nary-lower'),sup=n.querySelector('.math-nary-upper');
      return canon(n.querySelector('.math-nary-symbol'))+(sub?tag('sub',canon(sub)):'')+(sup?tag('sup',canon(sup)):'')+canon(n.querySelector('.math-nary-body'));
    }
    if (cls(n,'math-prescript')) { unsupported.add('prescript comparison'); return tag('pre',each()); }
    if (cls(n,'math-matrix') || cls(n,'math-equation-array')) return tag('array',...cs.map(c=>canon(c)));
    if (cls(n,'math-matrix-row')) return tag('row',...cs.map(c=>canon(c)));
    if (cls(n,'math-equation-row')) return tag('row',each());
    if (cls(n,'math-group')) { unsupported.add('group character representation'); return each(); }
    if (n.localName === 'sub' || n.localName === 'sup') return tag(n.localName,each());
    if (['s','del'].includes(n.localName)) return tag('strike',each());
    if (cls(n,'math-style-b') || cls(n,'math-style-bi')) return styled(each(),'bold');
    return each();
  }
  function equation(n) {
    unsupported.clear();
    let signature = canon(n);
    signature = signature.replace(/sup\{('+)\}/g, '$1');
    signature = signature.replace(/(liminf|limsup|lim|min|max|inf|sup)under\{/g, '$1sub{');
    let previous;
    do { previous=signature; signature=signature.replace(/bold\{([^{}]*)\}bold\{([^{}]*)\}/g,'bold{$1$2}'); } while(signature!==previous);
    // The site writes radicals as a literal glyph plus balanced parentheses.
    // Convert those delimiters to the same signature as MathML roots.
    for (let start; (start=signature.lastIndexOf('√(')) !== -1;) {
      let end=start+2, depth=1;
      for (;end<signature.length && depth;end++) { if(signature[end]==='(')depth++;if(signature[end]===')')depth--; }
      if(depth){unsupported.add('unbalanced radical');break;}
      // A preceding exponent can belong to tan, a polynomial, or an integral
      // bound. Never reinterpret it as a radical degree after flattening.
      signature=signature.slice(0,start)+tag('root','',signature.slice(start+2,end-1))+signature.slice(end);
    }
    if (n.namespaceURI !== 'http://www.w3.org/1998/Math/MathML' && [...n.querySelectorAll('sup')].some(s=>s.nextSibling?.nodeType===3 && /^√\(/.test(s.nextSibling.data))) unsupported.add('ambiguous radical degree versus preceding exponent');
    return { signature, unsupported:[...unsupported], html:n.outerHTML };
  }
  const ourEquations = [...article.querySelectorAll('.math-inline')].map(equation);
  const pandocEquations = [...reference.querySelectorAll('math,span.math')]
    .filter(n => n.localName !== 'math' || !n.closest('span.math'))
    .map(n => {
      if (n.localName === 'math' || n.querySelector('math')) return equation(n.localName === 'math' ? n : n.querySelector('math'));
      return {signature:`unconverted-tex{${n.textContent}}`,unsupported:['Pandoc TeX-to-MathML conversion failed'],html:n.outerHTML};
    });
  const equationDifferences=[];
  let matchingEquations=0, unsupportedEquations=0;
  for(let i=0;i<Math.max(ourEquations.length,pandocEquations.length);i++) {
    const a=ourEquations[i],b=pandocEquations[i];
    if(a?.unsupported.length || b?.unsupported.length)unsupportedEquations++;
    if(a && b && a.signature===b.signature && !a.unsupported.length && !b.unsupported.length) matchingEquations++;
    else equationDifferences.push({index:i+1,current:a??null,pandoc:b??null});
  }
  function tableGrid(root) { return [...root.querySelectorAll('table')].map(t => [...t.rows].map(r=>[...r.cells].map(c=>({rows:c.rowSpan,columns:c.colSpan,text:norm(prose(c))})))); }
  function images(root) { return [...root.querySelectorAll('img')].map(n=>({src:n.getAttribute('src'),alt:n.getAttribute('alt')??''})); }
  const lists = root => [...root.querySelectorAll('ol,ul')].map(n=>({type:n.localName,start:n.getAttribute('start')??'1',items:[...n.children].filter(c=>c.localName==='li').length}));
  return {
    prose:{current:norm(prose(article)),pandoc:norm(prose(reference.body))},
    code:{sourceCount:code.length,currentCount:actualCode.length,pandocPreformattedCount:reference.querySelectorAll('pre').length,differences:codeDifferences},
    math:{currentCount:ourEquations.length,pandocCount:pandocEquations.length,matching:matchingEquations,unsupported:unsupportedEquations,differences:equationDifferences},
    tables:{current:tableGrid(article),pandoc:tableGrid(reference.body)},
    lists:{current:lists(article),pandoc:lists(reference.body)},
    images:{current:images(article),pandoc:images(reference.body)}
  };
}
