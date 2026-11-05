<# Focused regression checks for conversion fidelity, downloads, and verification. #>
$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path $PSScriptRoot -Parent
$docsDir = Join-Path $repoRoot 'docs'
. (Join-Path $PSScriptRoot 'docx_converter.ps1')

function Assert-True($condition, [string]$message) {
    if (-not $condition) { throw $message }
}

# Independent source-derived geometry fixture. Values are absolute column
# offsets in Word twips, including the inherited BodyText indent of 100 twips.
$starHtml = Get-Content -LiteralPath (Join-Path $docsDir 'courses/cse-4107/notes/note-17-star-patterns.html') -Raw
Assert-True ($starHtml.Contains('<h1 class="note-title">Star Patterns</h1>')) 'A sample-output row was mistaken for the title.'
$starRows = [regex]::Matches($starHtml, '<code class="word-mono-line" style="margin-left:([\d.]+)pt">(.*?)</code>')
$expectedColumns = @(
    '100,820,1540', '100,820,1540', '100,820,1540',
    '100,820,1540', '820,1540', '1540',
    '100', '100,820', '100,820,1540',
    '1540', '820,1540', '100,820,1540',
    '100,820,1540', '100,820', '100',
    '100', '100,820', '100,820,1540', '100,820', '100',
    '1440', '719,1440,2160', '0,720,1440,2160,2880',
    '1540', '820,1540', '100,820,1540', '820,1540', '1540',
    '0,720,1440,2160,2880', '719,1440,2160', '1440',
    '1440', '719,1440,2160', '0,719,1439,2160,2880', '719,1440,2160', '1440'
)
Assert-True ($starRows.Count -eq $expectedColumns.Count) 'Star pattern rows were lost.'
for ($i = 0; $i -lt $starRows.Count; $i++) {
    $row = $starRows[$i]
    $position = [decimal]$row.Groups[1].Value * 20
    $columns = @()
    $fields = [regex]::Matches($row.Groups[2].Value, '<span class="word-tab-field" style="min-width:([\d.]+)pt">(.*?)<span class="word-tab-separator">&#9;</span></span>')
    foreach ($field in $fields) {
        if ($field.Groups[2].Value -eq '*') { $columns += [int]$position }
        $position += [decimal]$field.Groups[1].Value * 20
    }
    $tail = if ($fields.Count) { $row.Groups[2].Value.Substring($fields[-1].Index + $fields[-1].Length) } else { $row.Groups[2].Value }
    if ($tail -eq '*') { $columns += [int]$position }
    Assert-True (($columns -join ',') -eq $expectedColumns[$i]) "Star pattern row $($i + 1) no longer matches Word's columns."
}

# These examples use literal leading spaces rather than Word paragraph indents.
# The prose audit intentionally normalizes whitespace, so compare these exactly.
$spacingExamples = @{
    'cse-4303/notes/note-02-binary-search-trees-and-avl-trees.html' = @('    inorder(4)', '        inorder(2)', '            inorder(NULL)')
    'cse-4305/notes/note-10-chapter-10-computer-arithmetic.html' = @('    1011', '   x1101', '    1011', '   0000', '  1011', ' 1011  _', '10001111')
}
foreach ($file in $spacingExamples.Keys) {
    $html = Get-Content -LiteralPath (Join-Path $docsDir "courses/$file") -Raw
    $expected = $spacingExamples[$file]
    $lines = @([regex]::Matches($html, '<p><code>((?:(?!</code>).)*)</code></p>') | ForEach-Object {
        $line = [Net.WebUtility]::HtmlDecode(($_.Groups[1].Value -replace '<[^>]+>', ''))
        # The recursion table interleaves the trace with a second stack diagram.
        if ($line.Trim() -cin $expected.Trim()) { $line }
    })
    Assert-True (($lines -join "`n").Contains(($expected -join "`n"))) "Significant spaces lost in $file"
}

# These introductory paragraphs were previously mistaken for duplicate titles.
$restoredText = @{
    'note-02-software-development-life-cycle.html' = 'SDLC is used because:'
    'note-03-software-size-estimation.html' = 'There are several approaches to determining software size:'
    'note-09-solid.html' = 'SOLID consists of 5 principles:'
    'note-13-clean-coding.html' = 'The four main goals of coding are:'
    'note-15-version-control-system.html' = 'The primary goal is to increase productivity with minimal mistakes.'
}
foreach ($file in $restoredText.Keys) {
    $html = Get-Content -LiteralPath (Join-Path $docsDir "courses/cse-4513/notes/$file") -Raw
    $plain = [System.Net.WebUtility]::HtmlDecode(($html -replace '<[^>]+>', ''))
    Assert-True ($plain.Contains($restoredText[$file])) "Missing introductory text in $file"
}
$indexText = Get-Content -LiteralPath (Join-Path $docsDir 'courses/cse-4513/search-index.json') -Raw
$index = @($indexText | ConvertFrom-Json)
Assert-True ($indexText.Contains('elapsedTimeInDays')) 'Code symbols must be searchable.'
Assert-True (@($index | Where-Object { $_.c.Length -gt 900 }).Count -gt 0) 'Section search text must not be truncated.'

# Table cells must be searchable as well as prose and code paragraphs.
Add-Type -AssemblyName System.IO.Compression.FileSystem
$tableCount = 0
$romanItemCount = 0
$imageCount = 0
$tocLabelCount = 0
$searchText = $index.c -join ' '
$sourceNotes = Join-Path $repoRoot 'Semester 05/CSE 4513 (Software Engineering and Object-Oriented Design)/Notes'
foreach ($document in Get-ChildItem -LiteralPath $sourceNotes -Filter '*.docx') {
    $zip = [System.IO.Compression.ZipFile]::OpenRead($document.FullName)
    try {
        $reader = [System.IO.StreamReader]::new($zip.GetEntry('word/document.xml').Open())
        try { [xml]$xml = $reader.ReadToEnd() } finally { $reader.Dispose() }
        $ns = [System.Xml.XmlNamespaceManager]::new($xml.NameTable)
        $ns.AddNamespace('w', 'http://schemas.openxmlformats.org/wordprocessingml/2006/main')
        $ns.AddNamespace('m', 'http://schemas.openxmlformats.org/officeDocument/2006/math')
        $number = $document.Name.Substring(0, 2)
        $page = Get-ChildItem -LiteralPath (Join-Path $docsDir 'courses/cse-4513/notes') -Filter "note-$number-*.html" | Select-Object -First 1
        $html = Get-Content -LiteralPath $page.FullName -Raw
        $sourceTitle = ($xml.SelectNodes('/w:document/w:body/w:p[1]//w:t', $ns) | ForEach-Object InnerText) -join ''
        $renderedTitle = [System.Net.WebUtility]::HtmlDecode([regex]::Match($html, '<h1 class="note-title">(.*?)</h1>').Groups[1].Value)
        Assert-True ($renderedTitle -ceq $sourceTitle.Trim()) "Main title differs from the document: $($document.Name)"
        $body = [regex]::Match($html, '<article class="note-body">([\s\S]*?)</article>').Groups[1].Value
        Assert-True ($body -notmatch '<figcaption>') "Image metadata became a visible caption in $($document.Name)"
        $imageCount += [regex]::Matches($body, '<img\b[^>]*alt="[^"]+"').Count
        foreach ($image in [regex]::Matches($body, '<img\b[^>]*class="note-img"[^>]*>')) {
            Assert-True ($image.Value -match '\bwidth="[1-9]\d*"' -and $image.Value -match '\bheight="[1-9]\d*"' -and $image.Value -match 'aspect-ratio:') "Lazy-loaded diagram has no reserved space in $($document.Name)."
        }
        $toc = [regex]::Match($html, '<details class="toc-box"[^>]*>([\s\S]*?)</details>').Groups[1].Value
        foreach ($link in [regex]::Matches($toc, '<a href="#([^"]+)">([\s\S]*?)</a>')) {
            $id = [regex]::Escape($link.Groups[1].Value)
            $heading = [regex]::Match($body, "<h[234] id=`"$id`"[^>]*>([\s\S]*?)</h[234]>").Groups[1].Value
            $heading = $heading -replace '<a\b[^>]*class="heading-anchor"[^>]*>[\s\S]*?</a>', ''
            $headingText = [System.Net.WebUtility]::HtmlDecode(($heading -replace '<[^>]+>', '')).Trim()
            $linkText = [System.Net.WebUtility]::HtmlDecode(($link.Groups[2].Value -replace '<[^>]+>', '')).Trim()
            Assert-True ($headingText -ceq $linkText) "TOC label differs from its heading in $($document.Name): '$linkText' versus '$headingText'."
            $tocLabelCount++
        }
        if ($number -in @('06', '16')) {
            Assert-True (-not $body.Contains("<p>$sourceTitle</p>")) "Document title duplicated in the body: $($document.Name)"
        }

        # Compare every source Roman-numbered item with the HTML list enclosing it.
        $numEntry = $zip.GetEntry('word/numbering.xml')
        if ($numEntry) {
            $numReader = [System.IO.StreamReader]::new($numEntry.Open())
            try { [xml]$numbering = $numReader.ReadToEnd() } finally { $numReader.Dispose() }
            $numNs = [System.Xml.XmlNamespaceManager]::new($numbering.NameTable)
            $numNs.AddNamespace('w', $ns.LookupNamespace('w'))
            $romanPositions = @{}
            foreach ($paragraph in $xml.SelectNodes('//w:p[w:pPr/w:numPr]', $ns)) {
                $numId = $paragraph.SelectSingleNode('./w:pPr/w:numPr/w:numId/@w:val', $ns).Value
                $level = $paragraph.SelectSingleNode('./w:pPr/w:numPr/w:ilvl/@w:val', $ns).Value
                if (-not $level) { $level = '0' }
                $abstractId = $numbering.SelectSingleNode("//w:num[@w:numId='$numId']/w:abstractNumId/@w:val", $numNs).Value
                $format = $numbering.SelectSingleNode("//w:abstractNum[@w:abstractNumId='$abstractId']/w:lvl[@w:ilvl='$level']/w:numFmt/@w:val", $numNs).Value
                if ($format -ne 'lowerRoman') { continue }
                $pattern = $numbering.SelectSingleNode("//w:abstractNum[@w:abstractNumId='$abstractId']/w:lvl[@w:ilvl='$level']/w:lvlText/@w:val", $numNs).Value
                $text = ($paragraph.SelectNodes('.//w:t', $ns) | ForEach-Object InnerText) -join ''
                $lists = [System.Collections.Generic.List[string]]::new()
                $found = $false
                foreach ($token in [regex]::Matches($body, '<(?:ol|ul)\b[^>]*>|</(?:ol|ul)>|<li>([\s\S]*?)(?=</li>|<(?:ol|ul)\b)')) {
                    if ($token.Value -match '^<(ol|ul)\b') { $lists.Add($token.Value) }
                    elseif ($token.Value -match '^</(ol|ul)>') { $lists.RemoveAt($lists.Count - 1) }
                    else {
                        $inner = $token.Groups[1].Value -replace '^<span class="word-number">[^<]*</span>', ''
                        $itemText = [System.Net.WebUtility]::HtmlDecode(($inner -replace '<[^>]+>', '')).Trim()
                        if ($itemText -eq $text.Trim()) {
                            if ($pattern -eq '%1)') {
                                $position = [int]$romanPositions[$numId]
                                $expected = @('i)', 'ii)', 'iii)')[$position]
                                $romanPositions[$numId] = $position + 1
                                Assert-True ($lists[-1] -match '^<ol .*list-style-type: none;' -and $token.Groups[1].Value.StartsWith('<span class="word-number">' + $expected + '</span>')) "Roman label lost for '$text'."
                            } else {
                                Assert-True ($lists.Count -gt 0 -and $lists[$lists.Count - 1] -match 'list-style-type: lower-roman;') "Roman numbering lost for '$text'."
                            }
                            $found = $true
                            break
                        }
                    }
                }
                Assert-True $found "Source Roman-numbered item missing from HTML: $text"
                $romanItemCount++
            }
        }
        foreach ($table in $xml.SelectNodes('//w:body/w:tbl', $ns)) {
            $tableCount++
            foreach ($paragraph in $table.SelectNodes('.//w:p', $ns)) {
                # Word runs are not word boundaries; actual breaks and tabs are.
                $text = ($paragraph.SelectNodes('.//w:t | .//m:oMath | .//w:br | .//w:tab', $ns) | ForEach-Object {
                    if ($_.LocalName -eq 't') { $_.InnerText }
                    elseif ($_.LocalName -eq 'oMath') { Get-HtmlText (Convert-MathNode $_ $ns) }
                    else { ' ' }
                }) -join ''
                $text = ($text -replace '\s+', ' ').Trim()
                if ($text) { Assert-True ($searchText.Contains($text)) "Table paragraph missing from search in $($document.Name): $text" }
            }
        }
    } finally { $zip.Dispose() }
}
Assert-True ($tableCount -gt 0) 'No source tables checked.'
Assert-True ($romanItemCount -eq 9) 'Expected to check all nine source Roman-numbered items.'
Assert-True ($imageCount -eq 108) 'Expected all 108 drawing placements to retain alternative text.'
Assert-True ($tocLabelCount -gt 0) 'No table-of-contents labels checked.'
$courseHtml = Get-Content -LiteralPath (Join-Path $docsDir 'courses/cse-4513/index.html') -Raw
$notesSection = [regex]::Match($courseHtml, '<section class="study-section" id="notes">([\s\S]*?)</section>').Groups[1].Value
Assert-True ($notesSection -notmatch '>Read</a>') 'Redundant Read links remain in the note list.'
$wordLinks = [regex]::Matches($notesSection, '<a\b[^>]*class="word-download"[^>]*>([\s\S]*?)</a>')
Assert-True ($wordLinks.Count -eq 19) 'Expected one Word download icon for each lecture note.'
foreach ($link in $wordLinks) {
    Assert-True ($link.Value -match 'aria-label="Download [^"]+ as a Word document"' -and $link.Value.Contains('assets/icons/word-download.svg')) 'Word download icon is missing its accessible name or artwork.'
}
$sdlcHtml = Get-Content -LiteralPath (Join-Path $docsDir 'courses/cse-4513/notes/note-04-sdlc-models.html') -Raw
$sdlcText = [System.Net.WebUtility]::HtmlDecode(($sdlcHtml -replace '<[^>]+>', ''))
Assert-True ($sdlcText.Contains('SDLC model in the world. 😀')) 'The SDLC Models emoji was dropped.'

# Check the numbers a browser displays after each interruption, rather than just
# looking for start attributes (the wrong list could otherwise satisfy a check).
$continuations = @{
    'note-04-sdlc-models.html' = ,@('Collective Ownership', 8)
    'note-11-object-oriented-design-with-uml.html' = @(@('Asynchronous', 2), @('Return', 3), @('Participant Creation', 4), @('Participant Destruction', 5), @('Reflexive', 6))
    'note-13-clean-coding.html' = @(@('Avoid duplicate code.', 6), @('Keep the number of arguments low', 10))
    'note-16-sofware-testing.html' = ,@('Amax+, Bnom', 10)
}
$continuationCount = 0
foreach ($entry in $continuations.GetEnumerator()) {
    $html = Get-Content -LiteralPath (Join-Path $docsDir "courses/cse-4513/notes/$($entry.Key)") -Raw
    $body = [regex]::Match($html, '<article class="note-body">([\s\S]*?)</article>').Groups[1].Value
    foreach ($expected in $entry.Value) {
        $stack = [System.Collections.Generic.List[object]]::new()
        $found = $false
        foreach ($token in [regex]::Matches($body, '<(?:ol|ul)\b[^>]*>|</(?:ol|ul)>|<li>([\s\S]*?)(?=</li>|<(?:ol|ul)\b)')) {
            if ($token.Value -match '^<(ol|ul)\b') {
                $tag = $Matches[1]
                $startMatch = [regex]::Match($token.Value, '\bstart="(\d+)"')
                $start = if ($startMatch.Success) { [int]$startMatch.Groups[1].Value } else { 1 }
                $stack.Add([PSCustomObject]@{ Tag = $tag; Counter = $start - 1 })
            } elseif ($token.Value -match '^</(ol|ul)>') { $stack.RemoveAt($stack.Count - 1) }
            else {
                $current = $stack[$stack.Count - 1]
                $current.Counter++
                $plain = [System.Net.WebUtility]::HtmlDecode(($token.Groups[1].Value -replace '<[^>]+>', '')).Trim()
                if ($plain.StartsWith($expected[0])) {
                    Assert-True ($current.Tag -eq 'ol' -and $current.Counter -eq $expected[1]) "Wrong continuation number for '$($expected[0])': expected $($expected[1]), got $($current.Counter)."
                    $found = $true
                    $continuationCount++
                    break
                }
            }
        }
        Assert-True $found "Could not find continued list item '$($expected[0])'."
    }
}
Assert-True ($continuationCount -eq 9) 'Not all nine list continuations were checked, including diagram interruptions.'

$downloadCount = 0
foreach ($page in Get-ChildItem -LiteralPath $docsDir -Filter '*.html' -Recurse) {
    $html = Get-Content -LiteralPath $page.FullName -Raw
    foreach ($match in [regex]::Matches($html, '<a\b[^>]*href=["'']([^"'']+)["''][^>]*\bdownload\b')) {
        $downloadCount++
        Assert-True ($match.Groups[1].Value.StartsWith('https://raw.githubusercontent.com/alvi-khan/IUT-Notes-Archive/main/')) "Non-portable download in $($page.Name)"
    }
}
Assert-True ($downloadCount -gt 0) 'No download links checked.'

$tempBase = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath())
$fixtureRoot = Join-Path $tempBase ('iut-site-tests-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $fixtureRoot | Out-Null
try {
    # Minimal publication fixture, including a valid synchronized search index.
    $site = Join-Path $fixtureRoot 'site'
    $noteDir = Join-Path $site 'courses/cse-4513/notes'
    New-Item -ItemType Directory -Path $noteDir, (Join-Path $site 'assets/js') -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $noteDir 'note.html') -Value '<h1>Note</h1>'
    $fixtureIndex = '[{"n":"01","t":"Test","u":"note.html","h":"Overview","s":"","c":"Fixture text","p":"courses/cse-4513/notes/note.html","course":"CSE 4513"}]'
    Set-Content -LiteralPath (Join-Path $site 'courses/cse-4513/search-index.json') -Value $fixtureIndex
    foreach ($script in @('assets/js/search-data.js','courses/cse-4513/search-data.js')) {
        Set-Content -LiteralPath (Join-Path $site $script) -Value "window.COURSE_SEARCH_DATA = $fixtureIndex;"
    }
    $validHtml = '<a href="courses/cse-4513/notes/note.html">Note</a><div class="code-container"><div><span class="code-lang">Java</span></div><pre><code class="language-java">int x;</code></pre></div>'
    $verifier = Join-Path $PSScriptRoot 'verify_site.ps1'
    function Assert-Verification([string]$html, [bool]$shouldPass, [string]$scenario, [string]$expectedError = '') {
        Set-Content -LiteralPath (Join-Path $site 'index.html') -Value $html
        $output = & pwsh -NoProfile -File $verifier -DocsDir $site 2>&1 | Out-String
        Assert-True (($LASTEXITCODE -eq 0) -eq $shouldPass) "Unexpected verifier result for ${scenario}: $output"
        if ($expectedError) { Assert-True ($output.Contains($expectedError)) "Missing diagnostic for ${scenario}: $output" }
    }
    Assert-Verification $validHtml $true 'valid publication'
    $annotatedFixture = '<div class="code-container"><span class="code-lang">C · Math annotations</span><pre><code class="math-annotated-code">x // <span class="math-inline">c<sub>1</sub></span></code></pre></div>'
    Assert-Verification ($validHtml + $annotatedFixture) $true 'structured code annotations'
    Assert-Verification ($annotatedFixture.Replace('<span class="math-inline">c<sub>1</sub></span>', 'x<sub>i</sub>')) $true 'typed code annotations'
    Assert-Verification ($annotatedFixture.Replace('<span class="math-inline">c<sub>1</sub></span>', 'plain')) $false 'unmarked plain code cannot bypass language verification' 'missing language'
    Assert-Verification ($validHtml + '<h2 id="local-section">Local</h2><a href="#local-section">Jump</a>') $true 'valid local fragment'
    Assert-Verification ($validHtml + '<a href="#missing-section">Jump</a>') $false 'missing local fragment' 'Missing HTML fragment target'
    Assert-Verification ($validHtml + '<a href="courses/cse-4513/notes/note.html#missing-section">Jump</a>') $false 'missing linked-page fragment' 'Missing HTML fragment target'
    Assert-Verification ($validHtml + '<img src="missing.svg">') $false 'missing asset' 'missing.svg'
    Assert-Verification ($validHtml + '<p><figure>Diagram</figure></p>') $false 'invalid paragraph nesting' 'Block content'
    Set-Content -LiteralPath (Join-Path $fixtureRoot 'outside.txt') -Value 'Exists outside publication'
    Assert-Verification ($validHtml + "<a href='../outside.txt'>Outside</a>") $false 'unpublished file' 'outside the published directory'
    Assert-Verification ($validHtml -replace 'language-java', 'language-') $false 'missing code language' 'missing language'
    Assert-Verification ($validHtml -replace 'int x;', '') $false 'empty code body' 'empty body'
    Assert-Verification ($validHtml + '<a href="https://raw.githubusercontent.com/alvi-khan/IUT-Notes-Archive/main/missing-source.docx">Source</a>') $false 'missing source download' 'Source download does not exist'
    Remove-Item -LiteralPath (Join-Path $site 'assets/js/search-data.js')
    Assert-Verification $validHtml $false 'missing search data' 'Search index validation failed'
    Set-Content -LiteralPath (Join-Path $site 'assets/js/search-data.js') -Value 'window.COURSE_SEARCH_DATA = [];'
    Assert-Verification $validHtml $false 'stale search data' 'out of sync'

    # Exercise the drawing converter twice with an already-existing output file.
    # Use a tiny archive so original lecture documents never need modification.
    $helperWorkingDir = Join-Path $fixtureRoot 'helpers-only'
    New-Item -ItemType Directory -Path $helperWorkingDir | Out-Null
    Push-Location $helperWorkingDir
    try {
        . (Join-Path $PSScriptRoot 'docx_converter.ps1')
        Assert-True (@(Get-ChildItem -LiteralPath $helperWorkingDir -Force).Count -eq 0) 'Loading helpers created files or directories.'
    } finally { Pop-Location }

    $counters = @{}
    $starts = @{ 'first:0' = 3 }
    $restarts = @{}
    Assert-True ((Get-NextListOrdinal $counters $starts $restarts 'first' 0) -eq 3) 'Source list start value ignored.'
    Assert-True ((Get-NextListOrdinal $counters $starts $restarts 'first' 0) -eq 4) 'List did not increment.'
    Assert-True ((Get-NextListOrdinal $counters $starts $restarts 'second' 0) -eq 1) 'A different list inherited a counter.'
    Assert-True ((Get-NextListOrdinal $counters $starts $restarts 'first' 0) -eq 5) 'An interrupted list lost its counter.'
    Assert-True ((Get-NextListOrdinal $counters $starts $restarts 'first' 1) -eq 1) 'Nested list start incorrect.'
    Assert-True ((Get-NextListOrdinal $counters $starts $restarts 'first' 1) -eq 2) 'Nested list did not increment.'
    $null = Get-NextListOrdinal $counters $starts $restarts 'first' 0
    Assert-True ((Get-NextListOrdinal $counters $starts $restarts 'first' 1) -eq 1) 'Nested list did not restart under a new parent item.'
    $restarts['first:1'] = 0
    $null = Get-NextListOrdinal $counters $starts $restarts 'first' 0
    Assert-True ((Get-NextListOrdinal $counters $starts $restarts 'first' 1) -eq 2) 'Explicit never-restart numbering ignored.'

    # A fallback and its modern representation must produce one character, not two.
    [xml]$emojiParagraph = '<w:p xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006" xmlns:w16se="http://schemas.microsoft.com/office/word/2015/wordml/symex"><w:r><mc:AlternateContent><mc:Choice Requires="w16se"><w16se:symEx w16se:char="1F600"/></mc:Choice><mc:Fallback><w:t>😀</w:t></mc:Fallback></mc:AlternateContent></w:r></w:p>'
    $emojiNs = [System.Xml.XmlNamespaceManager]::new($emojiParagraph.NameTable)
    $emojiNs.AddNamespace('w', 'http://schemas.openxmlformats.org/wordprocessingml/2006/main')
    $emojiHtml = Convert-ParagraphRuns $emojiParagraph.DocumentElement $emojiNs @{} '' $null ''
    Assert-True ([System.Net.WebUtility]::HtmlDecode($emojiHtml) -ceq '😀') 'Alternate content was lost or duplicated.'
    Assert-True ((Get-CodeBlockText $emojiParagraph.DocumentElement $emojiNs) -ceq '😀') 'Code extraction dropped the fallback Unicode character.'
    $fallback = $emojiParagraph.GetElementsByTagName('Fallback', 'http://schemas.openxmlformats.org/markup-compatibility/2006')[0]
    $null = $fallback.ParentNode.RemoveChild($fallback)
    $emojiHtml = Convert-ParagraphRuns $emojiParagraph.DocumentElement $emojiNs @{} '' $null ''
    Assert-True ([System.Net.WebUtility]::HtmlDecode($emojiHtml) -ceq '😀') 'Modern emoji without fallback was lost.'
    Assert-True ((Get-CodeBlockText $emojiParagraph.DocumentElement $emojiNs) -ceq '😀') 'Code extraction dropped the modern Unicode character.'

    function Assert-Math([string]$xmlContent, [string]$expected) {
        [xml]$math = '<m:oMath xmlns:m="http://schemas.openxmlformats.org/officeDocument/2006/math">' + $xmlContent + '</m:oMath>'
        $mathNs = [System.Xml.XmlNamespaceManager]::new($math.NameTable)
        $mathNs.AddNamespace('m', 'http://schemas.openxmlformats.org/officeDocument/2006/math')
        $html = Convert-MathNode $math.DocumentElement $mathNs
        $plain = [System.Net.WebUtility]::HtmlDecode(($html -replace '<[^>]+>', ''))
        Assert-True ($plain -ceq $expected) "Math conversion changed notation: expected '$expected', got '$plain'."
        return $html
    }
    $null = Assert-Math '<m:r><m:t>V</m:t></m:r><m:d><m:e><m:r><m:t>G</m:t></m:r></m:e></m:d>' 'V(G)'
    $null = Assert-Math '<m:d><m:dPr><m:begChr m:val="〈"/><m:endChr m:val="〉"/></m:dPr><m:e><m:r><m:t>1, 2, 5</m:t></m:r></m:e></m:d>' '〈1, 2, 5〉'
    $null = Assert-Math '<m:d><m:dPr><m:begChr m:val="["/><m:endChr m:val="]"/><m:sepChr m:val=","/></m:dPr><m:e><m:r><m:t>x</m:t></m:r></m:e><m:e><m:r><m:t>y</m:t></m:r></m:e></m:d>' '[x,y]'
    $null = Assert-Math '<m:d><m:dPr><m:begChr/><m:endChr m:val=""/></m:dPr><m:e><m:r><m:t>x</m:t></m:r></m:e><m:e><m:r><m:t>y</m:t></m:r></m:e></m:d>' 'x│y'
    $null = Assert-Math '<m:d><m:dPr><m:sepChr/></m:dPr><m:e><m:r><m:t>x</m:t></m:r></m:e><m:e><m:r><m:t>y</m:t></m:r></m:e></m:d>' '(xy)'
    $escapedMath = Assert-Math '<m:d><m:dPr><m:begChr m:val="&lt;"/><m:endChr m:val="&gt;"/></m:dPr><m:e><m:r><m:t>x&amp;y</m:t></m:r></m:e></m:d>' '<x&y>'
    Assert-True ($escapedMath.Contains('&lt;') -and $escapedMath.Contains('&amp;') -and $escapedMath.Contains('&gt;')) 'Math delimiters were not HTML-escaped.'
    $nestedMath = Assert-Math '<m:d><m:e><m:d><m:dPr><m:begChr m:val="["/><m:endChr m:val="]"/></m:dPr><m:e><m:sSup><m:e><m:r><m:t>x</m:t></m:r></m:e><m:sup><m:r><m:t>2</m:t></m:r></m:sup></m:sSup></m:e></m:d></m:e></m:d>' '([x2])'
    Assert-True ($nestedMath.Contains('<sup>2</sup>')) 'Delimiters flattened nested superscript formatting.'
    foreach ($formula in @{
        'note-03-software-size-estimation.html' = @('(TDI×0.01)', '(50×10)')
        'note-16-sofware-testing.html' = @('V(G)', '〈1, 2, 5〉', '(A, 1)')
    }.GetEnumerator()) {
        $html = Get-Content -LiteralPath (Join-Path $docsDir "courses/cse-4513/notes/$($formula.Key)") -Raw
        $plain = [System.Net.WebUtility]::HtmlDecode(($html -replace '<[^>]+>', ''))
        foreach ($expected in $formula.Value) {
            Assert-True ($plain.Contains($expected)) "Generated formula '$expected' missing from $($formula.Key)."
        }
    }

    function Convert-TestTable([string]$cells) {
        [xml]$table = '<w:tbl xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">' + $cells + '</w:tbl>'
        $tableNs = [System.Xml.XmlNamespaceManager]::new($table.NameTable)
        $tableNs.AddNamespace('w', 'http://schemas.openxmlformats.org/wordprocessingml/2006/main')
        return [xml](Convert-TableNode $table.DocumentElement $tableNs @{} '' $null '')
    }
    # Merges consume grid columns, not extra cells in continuation rows.
    $merged = Convert-TestTable '<w:tr><w:tc><w:tcPr><w:gridSpan w:val="2"/><w:vMerge w:val="restart"/></w:tcPr><w:p><w:r><w:t>Group</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>Side</w:t></w:r></w:p></w:tc></w:tr><w:tr><w:tc><w:tcPr><w:gridSpan w:val="2"/><w:vMerge/></w:tcPr><w:p/></w:tc><w:tc><w:p><w:r><w:t>Value</w:t></w:r></w:p></w:tc></w:tr><w:tr><w:tc><w:p><w:r><w:t>New cell</w:t></w:r></w:p></w:tc><w:tc><w:p/></w:tc><w:tc><w:p/></w:tc></w:tr>'
    $origin = $merged.SelectSingleNode('//th[@colspan="2" and @rowspan="2"]')
    Assert-True ($null -ne $origin -and $origin.InnerText -eq 'Group') 'Combined horizontal/vertical merge lost.'
    Assert-True ($merged.SelectNodes('//tr[2]/td').Count -eq 1) 'Vertical continuation created an extra cell.'
    Assert-True ($merged.SelectNodes('//tr[3]/td').Count -eq 3) 'A finished merge swallowed later cells.'
    Assert-True ($merged.SelectNodes('//thead').Count -eq 0) 'Rowspan crosses the header/body boundary.'
    $horizontal = Convert-TestTable '<w:tr><w:tc><w:tcPr><w:gridSpan w:val="2"/></w:tcPr><w:p><w:r><w:t>Heading</w:t></w:r></w:p></w:tc></w:tr><w:tr><w:tc><w:p/></w:tc><w:tc><w:p/></w:tc></w:tr>'
    Assert-True ($horizontal.SelectSingleNode('//thead/tr/th').GetAttribute('colspan') -eq '2') 'Horizontal header merge lost.'
    $vertical = Convert-TestTable '<w:tr><w:tc><w:p><w:r><w:t>Heading</w:t></w:r></w:p></w:tc></w:tr><w:tr><w:tc><w:tcPr><w:vMerge w:val="restart"/></w:tcPr><w:p><w:r><w:t>Body group</w:t></w:r></w:p></w:tc></w:tr><w:tr><w:tc><w:tcPr><w:vMerge/></w:tcPr><w:p/></w:tc></w:tr><w:tr><w:tc><w:tcPr><w:vMerge w:val="continue"/></w:tcPr><w:p/></w:tc></w:tr>'
    Assert-True ($vertical.SelectSingleNode('//tbody/tr/td').GetAttribute('rowspan') -eq '3') 'Three-row body merge lost.'

    $archive = Join-Path $fixtureRoot 'drawing.docx'
    $zip = [System.IO.Compression.ZipFile]::Open($archive, [System.IO.Compression.ZipArchiveMode]::Create)
    $entry = $zip.CreateEntry('word/media/test.svg')
    $writer = [System.IO.StreamWriter]::new($entry.Open())
    $writer.Write('<svg xmlns="http://www.w3.org/2000/svg" width="40" height="20"><text>Updated diagram</text></svg>')
    $writer.Dispose()
    $zip.Dispose()
    $imageDir = Join-Path $fixtureRoot 'images'
    New-Item -ItemType Directory -Path $imageDir | Out-Null
    Set-Content -LiteralPath (Join-Path $imageDir 'test.svg') -Value 'Stale diagram'
    [xml]$drawing = '<w:drawing xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><a:blip r:embed="image" /></w:drawing>'
    $ns = [System.Xml.XmlNamespaceManager]::new($drawing.NameTable)
    $ns.AddNamespace('a', 'http://schemas.openxmlformats.org/drawingml/2006/main')
    $ns.AddNamespace('asvg', 'http://schemas.microsoft.com/office/drawing/2016/SVG/main')
    $ns.AddNamespace('r', 'http://schemas.openxmlformats.org/officeDocument/2006/relationships')
    $ns.AddNamespace('wp', 'http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing')
    $zip = [System.IO.Compression.ZipFile]::OpenRead($archive)
    try {
        $null = Convert-DrawingNode $drawing.DocumentElement $ns @{ image = 'media/test.svg' } '../images' $zip $imageDir
    } finally { $zip.Dispose() }
    $image = Get-Content -LiteralPath (Join-Path $imageDir 'test.svg') -Raw
    Assert-True ($image.Contains('Updated diagram') -and $image.Contains('viewBox="0 0 40 20"')) 'Existing diagram was not refreshed or lost its viewBox.'
} finally {
    # Only remove the unique test directory inside the system temp directory.
    $resolvedFixture = [System.IO.Path]::GetFullPath($fixtureRoot)
    Assert-True ($resolvedFixture.StartsWith($tempBase, [System.StringComparison]::OrdinalIgnoreCase) -and
        (Split-Path $resolvedFixture -Leaf) -match '^iut-site-tests-[a-f0-9]{32}$') 'Unsafe test cleanup path.'
    Remove-Item -LiteralPath $resolvedFixture -Recurse -Force
}
Write-Host "Regression checks passed; $downloadCount downloads, $tableCount tables, $romanItemCount Roman-numbered items, $imageCount images, $tocLabelCount TOC labels, and all 19 document titles checked." -ForegroundColor Green
