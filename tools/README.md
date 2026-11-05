# Website tooling

The website is plain HTML/CSS/JavaScript in `docs/`. GitHub Pages can publish the
`docs` folder on the default branch; the root `index.html` also redirects there.
The generator requires PowerShell 7. Node.js 20+ is needed for the JavaScript tests.

```powershell
pwsh -NoProfile -File tools/generate_site.ps1
pwsh -NoProfile -File tools/test_all.ps1
```

Add a course to `site.config.json` to generate it. Each entry has a unique URL
`id`, a repository-relative `sourcePath`, a course `code`, and a `title`.
Only configured courses receive HTML pages; other course folders still appear in
the archive portal. The generator discovers DOCX files below every `Notes` folder
in each course, including subject/topic subdirectories. Existing direct-note URLs
stay filename-based; nested collections receive stable path-based namespaces for
pages and images so repeated titles/numbers cannot overwrite each other.
Course pages list all other supporting files recursively, including nested
resources, files directly inside `Assignments`, and nested solutions. General
templates/assets are listed on the portal. Course READMEs and `.gitkeep` files
remain archive metadata. All converted notes participate in the portal's search.
Configuration must include `sourceBaseUrl` and an explicit `courses` array; an
absent, null, or malformed course list stops the build before publication.
Use `courses: []` only when intentionally removing all generated courses.
Direct source documents within a course must have unique output slugs and note numbers.
Direct-note collisions stop the build rather than overwriting pages or images;
nested collections use their separate namespaces.

`site_templates.ps1` owns the shared page head, header, and footer.
`docx_converter.ps1` is the conversion entry point and owns paragraph/run/table
traversal and visible-text extraction. It loads these focused helper files:

- `word_package.ps1`: ZIP/XML reads and Word relationship paths.
- `word_lists.ps1` reads list definitions and renders lists in the body and table cells.
- `word_math.ps1`: equation structures and operators.
- `word_code.ps1`: plain/annotated code extraction, language labels and rendering.
- `word_images.ps1`: standalone SVG cropping and picture orientation.
- `word_diagrams.ps1`: isolated diagram documents/packages, Word automation and PNG export.

Load the entry point when using helpers directly; the individual files share its
escaping and strict-content checks. Diagram preparation and export inspection are
tested without Office; Word automation remains isolated in `Export-WordDiagram`.
Rendered image filenames retain the existing `legacy-` prefix for URL stability.
Unsupported equation structures deliberately stop the build instead of silently
publishing an incorrect formula. Add a faithful conversion and a regression
fixture before enabling another structure.
Content controls and nested tables retain their content in source order. No-bar
equation stacks keep their stacked notation without adding a division bar;
unsupported fraction types fail the build instead of being reinterpreted.
N-ary equations retain their operator (including Word's implicit integral), visible
upper/lower limits, and nested operands. Hidden limits remain hidden. Equation
groups and group characters also retain reaction arrows and their annotations.
`test_math.ps1` checks these cases and every equation in Chemical Kinetics; the
optional browser suite checks limit and annotation placement on desktop/mobile.
Equation-only headings and image-only paragraphs count as content, even when
Word XML `InnerText` is empty. Inline monospace retains superscripts, subscripts,
underlines and strikethrough; special hyphens and code separator newlines survive.
`test_source_coverage.ps1` independently checks every source lecture/resource is
listed, and compares visible equation/image counts with the generated articles.
Accents, over/underbars, matrices, limits, left scripts, equation arrays, and linear
slash fractions also preserve their mathematical structure. Word bookmark markers
inside equations are ignored as metadata. `test_math_archive.ps1` preflights every
equation in archived `Notes/*.docx` files without publishing pages or invoking Word,
and is included in the regression suite. Run it directly to find unsupported
equation structures before a full build:

```powershell
pwsh -NoProfile -File tools/test_math_archive.ps1
```
Code extraction preserves compatibility Unicode characters and literal tabs,
and stops on unsupported visible content. Language labels require a separate
right-aligned paragraph (the archive's existing convention) or the dedicated
`CodeLanguage` style. A final line such as `C` is otherwise retained as code.
Missing image relationships, unavailable media, and unsupported drawings stop
conversion before incomplete pages can be published.
Code listings inside table cells, including nested tables, use the same exact-text
and annotation-preserving conversion as top-level listings. The fidelity audit
recurses into cells and compares their code whitespace and language labels too.
Numbered headings retain their heading semantics, stable text-based anchors, and
Word numbering labels, including compound section numbers and parent/child resets.
Bulleted headings keep their anchors and nested children. Body and table lists
share Word's numbering counters. A paragraph using the ListParagraph style alone
does not acquire a bullet. Literal prefixes, Roman numerals followed by a closing
parenthesis, checkboxes and Wingdings checks and crosses retain their labels.
Unknown private-use bullet glyphs stop the build. The source coverage check
reads numbering.xml separately to verify the sequence of checks and crosses.

Title scripts, double underlines, shaded table cells, diagonal cell borders and
trailing grid columns survive conversion. Equations keep explicit colours and
underlines, and simultaneous upper and lower scripts share a column. The fidelity
check compares cell fills, table list counts, paired scripts and link destinations
directly against the source XML. Word links retain external URL fragments and
internal bookmark targets. Code listings with hyperlinks keep the link, copy
button and line numbers. They skip syntax highlighting to preserve the anchor.
Radical degrees respect Word's explicit hide flag even when hidden degree text is
still stored in the document. Literal expected-output fixtures cover these cases
independently of the archive's converter-against-output equation comparison.
Code listings containing Word equations (for example, complexity annotations in
comments) retain their literal whitespace and render equations inline. These
listings deliberately omit syntax highlighting and the plain-text copy button:
both would flatten meaningful subscripts, fractions, and other math structures.
Ordinary source-code listings retain highlighting and exact-text copying.
Mathematical script, Fraktur and double-struck alphabets retain their distinct
Unicode symbols; upright, italic and bold mathematical runs retain their meaning.
Crossed-out equations retain strikethrough on text and generated operators, so
invalid identities cannot be mistaken for valid formulas.
Shaded monospace listings are recognized across editor themes. Typed subscripts,
superscripts and strikethrough in code use the annotation-preserving path too.
Source language markers retain their original spelling in the code header.

Word picture crops are baked into each extracted SVG's own viewBox and dimensions,
with clipping in the SVG itself. Rotations and reflections are baked into standalone
SVGs as well. Transformed placements receive stable geometry-based filenames, so
different crops of the same source media cannot overwrite one another. Transformed
bitmap pictures are embedded losslessly in an SVG viewport; vector sources remain
vector. No webpage CSS crop is required.

`test_content_fidelity.ps1` compares source-order prose and meaningful scripts,
exact code whitespace and source language labels, complete equation DOMs, embedded
image bytes/vector content, and source crop/orientation geometry across all notes.
It also tests mathematical alphabets against literal Unicode reference alphabets.
Ordinary prose whitespace and Word's static TOC page numbers are excluded from
content parity; code whitespace is compared exactly, apart from blank framing
lines around a listing. The full equation DOM comparison uses the converter;
independent mathematical structure fixtures and alphabet references guard its
semantics. Native Word diagrams are regenerated by Word and checked for placement,
not subjected to OCR or an independent pixel-content comparison.

Single-line monospace sample output (such as star patterns) preserves the
effective left/first-line indent and left tab stops, including style inheritance,
explicit zero indents and document default tab spacing. Tab fields retain the
original tab characters in the DOM; their widths use Word's point measurements.
This path is separate from shaded source-code listings and ordinary prose.
`test_site.ps1` checks all 36 star-pattern rows against independent source column
coordinates; `test_content_browser.mjs` also checks actual desktop/mobile alignment.
Legacy Wingdings left/right arrows used in the archive are explicitly mapped to
standard Unicode directional arrows in both prose and code; unknown symbol-font
characters still stop conversion instead of becoming unrelated letters.

Legacy Word canvases/text boxes (`w:pict`), editable shapes and charts require Microsoft Word on Windows
at build time. The generator opens isolated temporary copies with macros disabled
and uses Word's native PNG export to preserve whole diagrams, including labels,
connectors, and equations. Original documents remain untouched. Word is not needed
to host or browse the generated site, or to convert documents without legacy shapes.
The normal suite tests this routing without Office; to exercise the real renderer
against every legacy picture in the archive, run:

```powershell
pwsh -NoProfile -File tools/test_word_diagrams.ps1 -Word
```

Embedded OLE objects use their existing cached picture previews. Their active OLE
elements are removed from isolated temporary copies before opening Word; the
embedded applications are never activated. Missing preview images stop the build.

Generation happens in a temporary staging directory. After every course converts
successfully, `site_build.ps1` publishes the output and removes obsolete files
listed in `docs/generated-files.json`. Keep that manifest with generated output.
Shared assets and files outside the manifest are preserved. On the first build
without a manifest, only legacy generated page/image naming patterns are adopted.
Do not replace this with recursive deletion of `docs` or course directories.
Publication backs up affected files, the manifest, and the root redirect before
writing. Detected I/O failures roll back overwritten/deleted files and remove
new output. If the operating system blocks restoration, the error reports a
retained directory containing the originals and a `recovery.json` map.

The build integration suite uses synthetic documents in a temporary directory;
it never edits lecture sources. It checks multi-course routing/search, zero/one
record indexes, escaping, formatting, code tabs, valid block HTML, renamed notes,
removed images, failed-build preservation, and output path containment.
`test_publication.ps1` separately exercises real sharing violations on pages,
the manifest, and the root redirect, including restoration of obsolete files.

The optional real-browser suite uses the pinned Playwright development dependency
in the root `package.json` and `pnpm-lock.yaml`. From a fresh checkout, install
Node.js 20+ and pnpm, then run:

```powershell
pnpm install --frozen-lockfile
pnpm exec playwright install chromium
pnpm test:browser
```

An installed Edge can be used without downloading Chromium:

```powershell
$env:PLAYWRIGHT_CHANNEL = 'msedge'
pnpm test:browser
```

`pnpm build` and `pnpm test` run the same generator and full regression suite as
the PowerShell commands above. Search matches course codes combined with topics,
and all matching sections remain reachable by scrolling or the arrow keys.

Browser tests use a local HTTP server under a GitHub Pages-style repository
prefix, block external requests, and capture code-copy payloads without changing
the system clipboard. The missing donation QR image remains an explicit known
exception; the tests do not require that asset.
Donation buttons and the bKash modal are disabled site-wide by default. Set
`DONATIONS_ENABLED` to `true` in `docs/assets/js/main.js` to restore them without
regenerating the HTML. The GitHub links are unaffected.
Clipboard tests cover the normal API, denied/unavailable API fallbacks, and
fallback failure. They verify exact copied text, keyboard focus, scroll position,
temporary-element cleanup, and accessible success/failure announcements.

## Independent Pandoc audit

Install Pandoc separately or supply a portable executable. With an installed Edge:

```powershell
$env:PLAYWRIGHT_CHANNEL = 'msedge'
pwsh -NoProfile -File tools/test_pandoc_fidelity.ps1 -PandocPath 'C:\path\to\pandoc.exe'
```

The audit writes reference HTML, extracted media, original document XML, full
per-document comparisons, and a browsable `index.html` into `.pandoc-review/`.
That directory is ignored by Git and stays outside the published site. Original
lecture documents and generated site pages are read-only inputs. The source
inventory is checked independently so a missing HTML listing cannot disappear
from the audit. Use `-CourseId cse-4635` or `-Limit 5` for a smaller run.
`-ReuseReferences` reuses Pandoc output only when the source SHA-256 and Pandoc
version match; comparisons always run again against the current site.

Pandoc runs with `docx+styles`, MathML, preserved tabs, and extracted media. The
DOM comparator does not call the production Word converter. It checks ordered
prose, meaningful typed scripts/strikes, equation signatures, table grids and
list inventories; image counts and ordered byte hashes are reported separately.
Known static TOCs, the duplicate document title, and site controls are excluded.
Comparison normalization also coalesces adjacent identical prose scripts, moves
framing whitespace outside scripts, and equates the known Wingdings directional
arrow glyphs. Math signatures equate prime glyph variants, empty limits, degree
notation, and styled versus Unicode bold glyphs while retaining boldness and
distinct script/Fraktur/double-struck alphabets. Named limit operators also allow
side versus underneath placement. A superscript immediately before a literal
radical is flagged as ambiguous, rather than guessing whether it is a root degree
or an exponent of the preceding expression. Raw HTML remains available.
Exact code characters and whitespace are independently checked against Word XML
because Pandoc does not recognize all of this archive's listing conventions.

Run `node tools/test_pandoc_dom.mjs` to exercise independent mutation fixtures.
They detect dropped prose, altered tabs, changed exponents, missing division
structure, and unsupported mathematical structures. This optional suite requires
the same browser setup as the other Playwright tests.

The audit is a review queue: exit code 0 means it completed, not that every
document agrees. Consult `summary.json` and the linked per-document reports.
Equation signatures cover supported operands and fraction/script/root/matrix
structures, but do not prove complete mathematical equivalence, all base scopes,
or typography-dependent meaning. Unsupported structures remain explicit; no
mismatch is automatically waived. Pandoc can select different image previews or
lose Word-native diagrams, so media differences require source inspection too.
