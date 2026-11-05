<# Integration tests use tiny synthetic DOCX archives; original lecture sources are never edited. #>
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'site_build.ps1')
. (Join-Path $PSScriptRoot 'docx_converter.ps1')

function Assert($condition, [string]$message) { if (-not $condition) { throw $message } }
function Assert-Throws([scriptblock]$action, [string]$diagnostic) {
    $caught = $null
    try { & $action } catch { $caught = $_.Exception.Message }
    Assert ($caught -and $caught.Contains($diagnostic)) "Expected '$diagnostic', got '$caught'."
}
function Write-Document([string]$path, [string]$body, [switch]$withImage, [string]$numbering = '') {
    [System.IO.Directory]::CreateDirectory((Split-Path $path -Parent)) | Out-Null
    if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path }
    $zip = [System.IO.Compression.ZipFile]::Open($path, [System.IO.Compression.ZipArchiveMode]::Create)
    try {
        $parts = @{
            'word/document.xml' = '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:m="http://schemas.openxmlformats.org/officeDocument/2006/math" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><w:body>' + $body + '</w:body></w:document>'
            'word/_rels/document.xml.rels' = '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="link" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink" Target="https://example.test/?q=&quot;hello&quot;&amp;n=2" TargetMode="External"/><Relationship Id="image" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="media/image1.svg"/></Relationships>'
        }
        if ($withImage) { $parts['word/media/image1.svg'] = '<svg xmlns="http://www.w3.org/2000/svg" width="20" height="10"><text>Fixture</text></svg>' }
        if ($numbering) { $parts['word/numbering.xml'] = $numbering }
        foreach ($name in $parts.Keys) {
            $writer = [System.IO.StreamWriter]::new($zip.CreateEntry($name).Open())
            try { $writer.Write($parts[$name]) } finally { $writer.Dispose() }
        }
    } finally { $zip.Dispose() }
}
function Get-PublicationHashes([string]$directory) {
    return (@(Get-ChildItem -LiteralPath $directory -Recurse -File | Sort-Object FullName | ForEach-Object {
        ([System.IO.Path]::GetRelativePath($directory, $_.FullName)) + ':' + (Get-FileHash -LiteralPath $_.FullName).Hash
    }) -join "`n")
}

Assert ((ConvertTo-SearchJson @()) -ceq '[]') 'Empty search must serialize as [].'
Assert ((Format-WordOrdinal 27 'upperLetter') -ceq 'AA') 'Alphabetic parent numbering failed after Z.'
Assert ((Format-WordOrdinal 49 'lowerRoman') -ceq 'xlix') 'Roman parent numbering failed.'
Assert ((Format-WordOrdinal 3 'decimalZero') -ceq '03') 'Zero-padded parent numbering failed.'
Assert ((ConvertTo-SearchJson @([pscustomobject]@{ c = 'one' })).StartsWith('[')) 'Singleton search must stay an array.'
$tempRoot = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath())
$fixture = Join-Path $tempRoot ('iut-build-tests-' + [guid]::NewGuid().ToString('N'))
[System.IO.Directory]::CreateDirectory($fixture) | Out-Null
try {
    $source = Join-Path $fixture 'sources'
    $output = Join-Path $fixture 'publication/rendered'
    $configPath = Join-Path $fixture 'config.json'
    $courses = @(
        @{ id = 'alpha'; sourcePath = 'Semester 01/Alpha'; code = 'CSE A'; title = 'Intro <T> & "Basics"' },
        @{ id = 'beta'; sourcePath = 'Semester 02/Beta'; code = 'CSE B'; title = 'Second course' }
    )
    @{ sourceBaseUrl = 'https://example.test/archive/'; courses = $courses } | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $configPath
    $alphaDoc = Join-Path $source 'Semester 01/Alpha/Notes/01. Demo.docx'
    $betaDoc = Join-Path $source 'Semester 02/Beta/Notes/01. Demo.docx'
    $title = '<w:p><w:r><w:t>Title &lt;T&gt; &amp; "Quote"</w:t></w:r></w:p>'
    $controlledTitle = '<w:sdt><w:sdtContent>' + $title + '</w:sdtContent></w:sdt>'
    $text = '<w:p><w:r><w:rPr><w:b w:val="0"/><w:i w:val="false"/><w:u w:val="none"/><w:strike w:val="off"/></w:rPr><w:t>Com</w:t></w:r><w:r><w:t>patibility</w:t></w:r><w:r><w:br/><w:t>works</w:t></w:r></w:p>'
    $math = '<w:p><w:r><w:t>Before</w:t></w:r><m:oMathPara><m:oMath><m:sSup><m:e><m:r><m:t>x</m:t></m:r></m:e><m:sup><m:r><m:t>2</m:t></m:r></m:sup></m:sSup></m:oMath></m:oMathPara><w:r><w:t>After</w:t></w:r></w:p>'
    $code = '<w:p><w:pPr><w:pStyle w:val="HTMLPreformatted"/></w:pPr><w:r><w:t>if (a &lt; b)</w:t><w:br/><w:tab/><w:t>return;</w:t></w:r></w:p><w:p><w:pPr><w:pStyle w:val="HTMLPreformatted"/><w:jc w:val="right"/></w:pPr><w:r><w:t>JAVA</w:t></w:r></w:p>'
    $link = '<w:p><w:hyperlink r:id="link"><w:r><w:t>External reference</w:t></w:r></w:hyperlink></w:p>'
    # A drawing and text in the same formatted run must retain their order without
    # putting the block figure inside strong/code or dropping surrounding text.
    $image = '<w:p><w:r><w:rPr><w:b/></w:rPr><w:t>Left</w:t><w:drawing><wp:inline><wp:extent cx="190500" cy="95250"/><a:blip r:embed="image"/></wp:inline></w:drawing><w:t>Right</w:t></w:r></w:p>'
    $controls = '<w:sdt><w:sdtPr><w:alias w:val="Metadata only"/></w:sdtPr><w:sdtContent><w:p><w:r><w:t>Block control text</w:t></w:r></w:p><w:sdt><w:sdtContent><w:p><w:r><w:t>Nested control text</w:t></w:r></w:p></w:sdtContent></w:sdt></w:sdtContent></w:sdt><w:p><w:r><w:t xml:space="preserve">Before </w:t></w:r><w:sdt><w:sdtContent><w:r><w:t>inline control</w:t></w:r></w:sdtContent></w:sdt><w:r><w:t xml:space="preserve"> after</w:t></w:r></w:p>'
    $nestedTable = '<w:tbl><w:sdt><w:sdtContent><w:tr><w:sdt><w:sdtContent><w:tc><w:p><w:r><w:t>Before nested table</w:t></w:r></w:p><w:sdt><w:sdtContent><w:tbl><w:tr><w:tc><w:p><w:r><w:t>Critical nested cell</w:t></w:r></w:p></w:tc></w:tr></w:tbl></w:sdtContent></w:sdt><w:p><w:r><w:t>After nested table</w:t></w:r></w:p></w:tc></w:sdtContent></w:sdt></w:tr></w:sdtContent></w:sdt></w:tbl>'
    $stack = '<w:p><m:oMath><m:d><m:e><m:f><m:fPr><m:type m:val="noBar"/></m:fPr><m:num><m:r><m:t>n</m:t></m:r></m:num><m:den><m:r><m:t>k</m:t></m:r></m:den></m:f></m:e></m:d></m:oMath></w:p>'
    Write-Document $alphaDoc ($controlledTitle + $text + $math + $code + $link + $image + $controls + $nestedTable + $stack) -withImage
    $literalTail = '<w:p><w:pPr><w:pStyle w:val="HTMLPreformatted"/></w:pPr><w:r><w:t>C = 42</w:t></w:r></w:p><w:p><w:pPr><w:pStyle w:val="HTMLPreformatted"/></w:pPr><w:r><w:t>C</w:t></w:r></w:p>'
    $separator = '<w:p><w:r><w:t>Next example</w:t></w:r></w:p>'
    $unicodeCode = '<w:p><w:pPr><w:pStyle w:val="HTMLPreformatted"/></w:pPr><w:r><w:t>print("</w:t><mc:AlternateContent xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006"><mc:Fallback><w:t>😀</w:t></mc:Fallback></mc:AlternateContent><w:t>")</w:t></w:r></w:p>'
    $legacyLabelCode = $literalTail.Replace('<w:pPr><w:pStyle w:val="HTMLPreformatted"/></w:pPr><w:r><w:t>C</w:t>', '<w:pPr><w:pStyle w:val="HTMLPreformatted"/><w:jc w:val="right"/></w:pPr><w:r><w:t>C</w:t>')
    $styledLabelCode = '<w:p><w:pPr><w:pStyle w:val="HTMLPreformatted"/></w:pPr><w:r><w:t>print(42)</w:t></w:r></w:p><w:p><w:pPr><w:pStyle w:val="CodeLanguage"/></w:pPr><w:r><w:t>PYTHON</w:t></w:r></w:p>'
    $annotatedCode = '<w:p><w:pPr><w:pStyle w:val="HTMLPreformatted"/></w:pPr><w:r><w:t>for (i = 1; i &lt; n; i++)</w:t><w:br/><w:tab/><w:t xml:space="preserve">step(); // </w:t></w:r><m:oMath><m:r><m:t>n×</m:t></m:r><m:sSub><m:e><m:r><m:t>c</m:t></m:r></m:e><m:sub><m:r><m:t>1</m:t></m:r></m:sub></m:sSub></m:oMath><w:r><w:t xml:space="preserve"> end</w:t></w:r></w:p>'
    Write-Document $betaDoc ($title + '<w:p><w:r><w:t>Beta searchable</w:t></w:r></w:p>' + $literalTail + $separator + $unicodeCode + $separator + $legacyLabelCode + $separator + $styledLabelCode + $separator + $annotatedCode)

    $keep = Join-Path $output 'assets/keep.txt'
    $manual = Join-Path $output 'courses/alpha/manual.html'
    $oldPage = Join-Path $output 'courses/alpha/notes/note-99-obsolete.html'
    $oldImage = Join-Path $output 'courses/alpha/images/note-99/old.svg'
    foreach ($file in @($keep, $manual, $oldPage, $oldImage)) {
        [System.IO.Directory]::CreateDirectory((Split-Path $file -Parent)) | Out-Null
        Set-Content -LiteralPath $file -Value 'Existing file'
    }
    foreach ($asset in Get-ChildItem -LiteralPath (Join-Path (Split-Path $PSScriptRoot -Parent) 'docs/assets')) {
        Copy-Item -LiteralPath $asset.FullName -Destination (Join-Path $output 'assets') -Recurse -Force
    }
    $generator = Join-Path $PSScriptRoot 'generate_site.ps1'
    function Build-Fixture { & $generator -SourceRoot $source -OutputDir $output -ConfigPath $configPath }
    Build-Fixture
    & (Join-Path $PSScriptRoot 'verify_site.ps1') -DocsDir $output -SourceRoot $source -ConfigPath $configPath
    Assert ((Get-Content -LiteralPath (Join-Path $fixture 'publication/index.html') -Raw).Contains('./rendered/index.html')) 'Custom output directory broke the root redirect.'
    Assert ((Test-Path -LiteralPath $keep) -and (Test-Path -LiteralPath $manual)) 'Build removed hand-authored files.'
    Assert (-not (Test-Path -LiteralPath $oldPage) -and -not (Test-Path -LiteralPath $oldImage)) 'Legacy obsolete output survived the build.'
    $alphaPage = Join-Path $output 'courses/alpha/notes/note-01-demo.html'
    $html = Get-Content -LiteralPath $alphaPage -Raw
    $article = [regex]::Match($html, '<article class="note-body">([\s\S]*?)</article>').Groups[1].Value
    Assert ($html.Contains('Title &lt;T&gt; &amp; &quot;Quote&quot;')) 'Document title was not escaped.'
    Assert ($article.Contains('<p>Compatibility<br>works</p>')) 'Disabled Word formatting changed visible content.'
    Assert ($article.Contains('<p>Before</p><div class="math-block">')) 'Block math was placed inside a paragraph.'
    Assert ($article.Contains('</div><p>After</p>')) 'Text after a block equation was lost.'
    Assert ($article.Contains('<p><strong>Left</strong></p><figure') -and $article.Contains('</figure><p><strong>Right</strong></p>')) 'Mixed drawing/text order or block nesting changed.'
    Assert ([System.Net.WebUtility]::HtmlDecode($html).Contains("if (a < b)`n`treturn;")) 'Code characters or tab indentation changed.'
    Assert ($html.Contains('href="https://example.test/?q=&quot;hello&quot;&amp;n=2"')) 'Word hyperlink attribute was not escaped.'
    Assert ($article.Contains('<p>Block control text</p>') -and $article.Contains('<p>Nested control text</p>') -and $article.Contains('<p>Before inline control after</p>')) 'Content controls dropped text or changed its order.'
    Assert ([regex]::Matches($article, '<table class="note-table">').Count -eq 2) 'Nested table was omitted.'
    Assert ($article.IndexOf('Before nested table') -lt $article.IndexOf('Critical nested cell') -and $article.IndexOf('Critical nested cell') -lt $article.IndexOf('After nested table')) 'Nested table content order changed.'
    Assert ($article.Contains('<span class="math-stack">') -and -not $article.Contains('class="math-frac"')) 'A no-bar stack was converted into division.'
    $hub = Get-Content -LiteralPath (Join-Path $output 'courses/alpha/index.html') -Raw
    Assert ($hub.Contains('Intro &lt;T&gt; &amp; &quot;Basics&quot;')) 'Course title was not escaped.'
    Assert ($hub.Contains('id="notes"') -and $hub.Contains('Lecture Notes (1)')) 'A course with notes lost its lecture-notes section.'
    $portal = Get-Content -LiteralPath (Join-Path $output 'index.html') -Raw
    Assert ($portal.Contains('courses/alpha/index.html') -and $portal.Contains('courses/beta/index.html')) 'Portal routes were not generated from configuration.'
    $index = @(Get-Content -LiteralPath (Join-Path $output 'courses/alpha/search-index.json') -Raw | ConvertFrom-Json)
    Assert ($index.Count -eq 1 -and $index[0].c.Contains('Compatibility works')) 'Singleton index or run concatenation failed.'
    Assert ($index[0].c.Contains('Block control text') -and $index[0].c.Contains('Critical nested cell') -and -not $index[0].c.Contains('n/k')) 'Wrapped/nested content was omitted or misrepresented in search.'
    $globalScript = Get-Content -LiteralPath (Join-Path $output 'assets/js/search-data.js') -Raw
    Assert ($globalScript.Contains('courses/alpha/notes/') -and $globalScript.Contains('courses/beta/notes/')) 'Global index omitted a configured course.'
    $betaHtml = Get-Content -LiteralPath (Join-Path $output 'courses/beta/notes/note-01-demo.html') -Raw
    $betaCode = @([regex]::Matches($betaHtml, '<pre\b[^>]*><code\b[^>]*>([\s\S]*?)</code></pre>') | ForEach-Object { [System.Net.WebUtility]::HtmlDecode($_.Groups[1].Value) })
    Assert ($betaCode.Count -eq 5) 'Code examples were merged or omitted.'
    Assert ($betaCode[0] -ceq "C = 42`nC") 'An unformatted final C expression was mistaken for a language label.'
    Assert ($betaCode[1] -ceq 'print("😀")') 'Compatibility characters disappeared from code.'
    Assert ($betaCode[2] -ceq 'C = 42' -and $betaCode[3] -ceq 'print(42)') 'Explicit language labels were not separated from code.'
    Assert ($betaCode[4].Contains("for (i = 1; i < n; i++)`n`tstep(); // ") -and $betaCode[4].Contains('n×c<sub>1</sub>') -and $betaCode[4].EndsWith(' end')) 'Annotated code lost whitespace, text order, or equation structure.'
    $annotatedBlock = [regex]::Match($betaHtml, '<div class="code-container">\s*<div class="code-header"><span class="code-lang">[^<]*Math annotations[\s\S]*?</pre>')
    Assert ($annotatedBlock.Success -and -not $annotatedBlock.Value.Contains('btn-copy') -and -not $annotatedBlock.Value.Contains('language-')) 'Annotated code enabled destructive highlighting or misleading plain-text copying.'

    $published = Get-PublicationHashes $output
    $validConfig = Get-Content -LiteralPath $configPath -Raw
    foreach ($invalidConfig in @('{}', '{"sourceBaseUrl":"https://example.test/","courses":null}', '{"sourceBaseUrl":"https://example.test/","courses":{}}', '{"courses":[]}', '{"sourceBaseUrl":"file:///tmp/","courses":[]}', '{"sourceBaseUrl":"https://example.test/","courses":[{"id":"alpha"}]}')) {
        Set-Content -LiteralPath $configPath -Value $invalidConfig
        Assert-Throws { Build-Fixture } 'Invalid site configuration'
        Assert ((Get-PublicationHashes $output) -ceq $published) 'Invalid configuration removed or changed published files.'
    }
    Set-Content -LiteralPath $configPath -Value $validConfig
    $collisionDoc = Join-Path (Split-Path $alphaDoc -Parent) '01. Demo!.docx'
    Write-Document $collisionDoc ($title + $text)
    Assert-Throws { Build-Fixture } 'Duplicate note HTML filename'
    Assert ((Get-PublicationHashes $output) -ceq $published) 'Slug collision overwrote a published note.'
    Remove-Item -LiteralPath $collisionDoc
    $collisionDoc = Join-Path (Split-Path $alphaDoc -Parent) '01. Other.docx'
    Write-Document $collisionDoc ($title + $image) -withImage
    Assert-Throws { Build-Fixture } 'Duplicate note number'
    Assert ((Get-PublicationHashes $output) -ceq $published) 'Duplicate numbering overwrote published diagrams.'
    Remove-Item -LiteralPath $collisionDoc

    $renamedDoc = Join-Path (Split-Path $alphaDoc -Parent) '01. Renamed.docx'
    Move-Item -LiteralPath $alphaDoc -Destination $renamedDoc
    Write-Document $renamedDoc ($title + $text + $math + $code + $link)
    Build-Fixture
    Assert (-not (Test-Path -LiteralPath $alphaPage)) 'Renamed note left its obsolete HTML online.'
    Assert (-not (Test-Path -LiteralPath (Join-Path $output 'courses/alpha/images/note-01/image1.svg'))) 'Removed drawing survived the rebuild.'
    Assert (Test-Path -LiteralPath (Join-Path $output 'courses/alpha/notes/note-01-renamed.html')) 'Renamed note was not published.'
    $before = Get-PublicationHashes $output
    $unsupportedMath = '<w:p><m:oMath><m:phant><m:e><m:r><m:t>x</m:t></m:r></m:e></m:phant></m:oMath></w:p>'
    Write-Document $renamedDoc ($title + $unsupportedMath)
    Assert-Throws { Build-Fixture } 'Unsupported equation element'
    Assert ((Get-PublicationHashes $output) -ceq $before) 'Failed conversion modified the published website.'
    foreach ($brokenCode in @(
        '<w:p><w:pPr><w:pStyle w:val="HTMLPreformatted"/></w:pPr><w:r><w:drawing/></w:r></w:p>',
        '<w:p><w:pPr><w:pStyle w:val="HTMLPreformatted"/></w:pPr><w:r><w:sym w:font="Symbol" w:char="2264"/></w:r></w:p>'
    )) {
        Write-Document $renamedDoc ($title + $brokenCode)
        $diagnostic = if ($brokenCode.Contains('w:sym')) { 'Unsupported Word symbol' } else { 'Unsupported Word content' }
        Assert-Throws { Build-Fixture } $diagnostic
        Assert ((Get-PublicationHashes $output) -ceq $before) 'Unsupported code content was silently published.'
    }
    foreach ($brokenImage in @($image, $image.Replace('r:embed="image"', 'r:embed="absent"'))) {
        # Relations exist in this fixture, but media is deliberately absent.
        Write-Document $renamedDoc ($title + $brokenImage)
        $diagnostic = if ($brokenImage -ceq $image) { 'Missing drawing media' } else { 'missing embedded image relationship' }
        Assert-Throws { Build-Fixture } $diagnostic
        Assert ((Get-PublicationHashes $output) -ceq $before) 'A missing diagram was published without stopping the build.'
    }
    foreach ($type in @('skw', 'unknown')) {
        Write-Document $renamedDoc ($title + $stack.Replace('noBar', $type))
        Assert-Throws { Build-Fixture } 'Unsupported equation fraction type'
        Assert ((Get-PublicationHashes $output) -ceq $before) 'Unsupported math properties changed published output.'
    }
    foreach ($unknownWrapper in @(
        '<w:customXml><w:p><w:r><w:t>Unsupported wrapper content</w:t></w:r></w:p></w:customXml>',
        '<w:tbl><w:customXml><w:tr><w:tc><w:p><w:r><w:t>Wrapped row</w:t></w:r></w:p></w:tc></w:tr></w:customXml></w:tbl>',
        '<w:tbl><w:tr><w:customXml><w:tc><w:p><w:r><w:t>Wrapped cell</w:t></w:r></w:p></w:tc></w:customXml></w:tr></w:tbl>'
    )) {
        Write-Document $renamedDoc ($title + $unknownWrapper)
        Assert-Throws { Build-Fixture } 'Unsupported Word content'
        Assert ((Get-PublicationHashes $output) -ceq $before) 'Unknown Word structure was silently published.'
    }

    # The failed build must also release the DOCX archive handle.
    Remove-Item -LiteralPath $renamedDoc, $betaDoc
    # Cover both a missing Notes folder and an existing folder with no DOCX files.
    # Resource/assignment content must survive even when the notes section goes away.
    [System.IO.Directory]::Delete((Split-Path $alphaDoc -Parent))
    Set-Content -LiteralPath (Join-Path (Split-Path $betaDoc -Parent) 'reference.pdf') -Value 'Non-DOCX fixture'
    $resourceDir = Join-Path $source 'Semester 01/Alpha/Additional Resources'
    $assignmentDir = Join-Path $source 'Semester 01/Alpha/Assignments/Task 1'
    [System.IO.Directory]::CreateDirectory($resourceDir) | Out-Null
    [System.IO.Directory]::CreateDirectory($assignmentDir) | Out-Null
    Set-Content -LiteralPath (Join-Path $resourceDir 'Handout.pdf') -Value 'Resource fixture'
    Set-Content -LiteralPath (Join-Path $assignmentDir 'Tasks.txt') -Value 'Retain this assignment prompt'
    Set-Content -LiteralPath (Join-Path $assignmentDir 'Solution.docx') -Value 'Assignment fixture'
    Build-Fixture
    foreach ($course in $courses) {
        $emptyIndex = Get-Content -LiteralPath (Join-Path $output "courses/$($course.id)/search-index.json") -Raw
        Assert ($emptyIndex.Trim() -ceq '[]') 'An empty course emitted invalid search JSON.'
        $emptyHub = Get-Content -LiteralPath (Join-Path $output "courses/$($course.id)/index.html") -Raw
        Assert (-not $emptyHub.Contains('id="notes"') -and -not $emptyHub.Contains('Lecture Notes (0)')) 'A course without DOCX notes retained an empty lecture-notes section.'
    }
    $resourceHub = Get-Content -LiteralPath (Join-Path $output 'courses/alpha/index.html') -Raw
    Assert ($resourceHub.Contains('Handout') -and $resourceHub.Contains('Retain this assignment prompt') -and $resourceHub.Contains('Solution.docx')) 'Skipping notes removed resources or assignments.'
    Assert (-not (Test-Path -LiteralPath (Join-Path $output 'courses/alpha/notes/note-01-renamed.html'))) 'Removing the Notes folder left a stale lecture page.'
    & (Join-Path $PSScriptRoot 'verify_site.ps1') -DocsDir $output -SourceRoot $source -ConfigPath $configPath
    Assert ((Get-Content -LiteralPath (Join-Path $output 'assets/js/search-data.js') -Raw).Trim() -ceq 'window.COURSE_SEARCH_DATA = [];') 'Empty global search emitted invalid JavaScript.'
    # Cover the fidelity/completeness failures with real generated pages: pictures
    # between lists, equation-only headings, notation in monospace, literal gaps,
    # and repeated note numbers/titles across nested subject collections.
    $listItem = '<w:p><w:pPr><w:pStyle w:val="ListParagraph"/></w:pPr><w:r><w:t>List item</w:t></w:r></w:p>'
    $onlyImage = '<w:p><w:r><w:drawing><wp:inline><wp:extent cx="190500" cy="95250"/><a:blip r:embed="image"/></wp:inline></w:drawing></w:r></w:p>'
    $onlyMathHeading = '<w:p><w:pPr><w:pStyle w:val="Heading3"/></w:pPr><m:oMathPara><m:oMath><m:sSub><m:e><m:r><m:t>SS</m:t></m:r></m:e><m:sub><m:r><m:t>R</m:t></m:r></m:sub></m:sSub></m:oMath></m:oMathPara></w:p>'
    $mixedMathHeading = '<w:p><w:pPr><w:pStyle w:val="Heading3"/></w:pPr><w:r><w:t xml:space="preserve">Before </w:t></w:r><m:oMath><m:r><m:t>x</m:t></m:r></m:oMath></w:p>'
    $pictureHeading = $onlyImage.Replace('<w:p>', '<w:p><w:pPr><w:pStyle w:val="Heading3"/></w:pPr>')
    $notation = '<w:p><w:r><w:rPr><w:rFonts w:ascii="Consolas"/></w:rPr><w:t>n</w:t></w:r><w:r><w:rPr><w:rFonts w:ascii="Consolas"/><w:vertAlign w:val="superscript"/></w:rPr><w:t>2</w:t></w:r><w:r><w:rPr><w:rFonts w:ascii="Consolas"/><w:vertAlign w:val="subscript"/></w:rPr><w:t>i</w:t></w:r><w:r><w:rPr><w:rFonts w:ascii="Consolas"/><w:strike/></w:rPr><w:t>wrong</w:t></w:r><w:r><w:t>non</w:t><w:noBreakHyphen/><w:t>linear</w:t><w:softHyphen/><w:t>word</w:t></w:r></w:p>'
    $gapCode = '<w:p><w:pPr><w:pStyle w:val="HTMLPreformatted"/></w:pPr><w:r><w:t>first();</w:t></w:r></w:p><w:p><w:r><w:br/></w:r></w:p><w:p><w:pPr><w:pStyle w:val="HTMLPreformatted"/></w:pPr><w:r><w:t>second();</w:t></w:r></w:p>'
    $tableCode = '<w:tbl><w:tr><w:tc><w:p><w:r><w:t>Before listing</w:t></w:r></w:p>' + $code + '<w:p><w:r><w:t>After listing</w:t></w:r></w:p><w:tbl><w:tr><w:tc>' + $annotatedCode + '</w:tc></w:tr></w:tbl></w:tc></w:tr></w:tbl>'
    $numbering = '<w:numbering xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:abstractNum w:abstractNumId="0"><w:lvl w:ilvl="0"><w:start w:val="2"/><w:numFmt w:val="decimal"/><w:lvlText w:val="%1."/></w:lvl><w:lvl w:ilvl="1"><w:start w:val="1"/><w:numFmt w:val="decimal"/><w:lvlText w:val="%1.%2"/></w:lvl><w:lvl w:ilvl="2"><w:start w:val="1"/><w:numFmt w:val="decimal"/><w:lvlText w:val="%1.%2.%3"/></w:lvl></w:abstractNum><w:num w:numId="1"><w:abstractNumId w:val="0"/></w:num></w:numbering>'
    $numbered = ''
    $numbering = $numbering.Replace('</w:numbering>', '<w:abstractNum w:abstractNumId="1"><w:lvl w:ilvl="0"><w:numFmt w:val="bullet"/><w:lvlText w:val="•"/></w:lvl><w:lvl w:ilvl="1"><w:numFmt w:val="bullet"/><w:lvlText w:val="•"/></w:lvl></w:abstractNum><w:num w:numId="2"><w:abstractNumId w:val="1"/></w:num></w:numbering>')
    foreach ($item in @(@(0,'Chapter'),@(1,'Section'),@(2,'Topic'),@(1,'Next section'),@(2,'Reset topic'))) {
        $numbered += '<w:p><w:pPr><w:pStyle w:val="Heading' + ($item[0] + 1) + '"/><w:numPr><w:ilvl w:val="' + $item[0] + '"/><w:numId w:val="1"/></w:numPr></w:pPr><w:r><w:t>' + $item[1] + '</w:t></w:r></w:p>'
    }
    $bulletHeading = '<w:p><w:pPr><w:pStyle w:val="Heading3"/><w:numPr><w:ilvl w:val="0"/><w:numId w:val="2"/></w:numPr></w:pPr><w:r><w:t>Bullet group</w:t></w:r></w:p><w:p><w:pPr><w:pStyle w:val="ListParagraph"/><w:numPr><w:ilvl w:val="1"/><w:numId w:val="2"/></w:numPr></w:pPr><w:r><w:t>Child bullet</w:t></w:r></w:p>'
    $richTitle = '<w:p><w:r><w:t>I</w:t></w:r><w:r><w:rPr><w:vertAlign w:val="superscript"/></w:rPr><w:t>2</w:t></w:r><w:r><w:t>C Bus</w:t></w:r></w:p>'
    $links = '<w:p><w:hyperlink w:anchor="diagram"><w:r><w:t>See diagram</w:t></w:r></w:hyperlink><w:hyperlink r:id="link" w:anchor="functions"><w:r><w:t>Read more</w:t></w:r></w:hyperlink></w:p>'
    $diagram = $onlyImage.Replace('<w:p>', '<w:p><w:bookmarkStart w:id="7" w:name="diagram"/>')
    $numbering = $numbering.Replace('</w:numbering>', @'
<w:abstractNum w:abstractNumId="3">
  <w:lvl w:ilvl="0"><w:numFmt w:val="lowerRoman"/><w:lvlText w:val="%1)"/></w:lvl>
  <w:lvl w:ilvl="1"><w:numFmt w:val="decimal"/><w:lvlText w:val="2.%2"/></w:lvl>
  <w:lvl w:ilvl="2"><w:numFmt w:val="bullet"/><w:lvlText w:val="&#xF0FC;"/><w:rPr><w:rFonts w:ascii="Wingdings"/></w:rPr></w:lvl>
</w:abstractNum>
<w:num w:numId="3"><w:abstractNumId w:val="3"/></w:num>
<w:num w:numId="4"><w:abstractNumId w:val="3"/><w:lvlOverride w:ilvl="2"><w:lvl w:ilvl="2"><w:lvlText w:val="&#xF0FB;"/></w:lvl></w:lvlOverride></w:num>
</w:numbering>
'@)
    function New-ItemParagraph($id, $level, $text) {
        return '<w:p><w:pPr><w:numPr><w:ilvl w:val="' + $level + '"/><w:numId w:val="' + $id + '"/></w:numPr></w:pPr><w:r><w:t>' + $text + '</w:t></w:r></w:p>'
    }
    $listTable = '<w:tbl><w:tr><w:trPr><w:gridAfter w:val="2"/></w:trPr><w:tc><w:tcPr><w:shd w:fill="FFD670"/><w:tcBorders><w:tl2br w:val="single"/></w:tcBorders></w:tcPr>' +
        (New-ItemParagraph 3 0 'Inside') + (New-ItemParagraph 3 1 'Step') + '</w:tc></w:tr></w:tbl>'
    $more = (New-ItemParagraph 3 0 'Before') + $listTable + (New-ItemParagraph 3 0 'After') +
        (New-ItemParagraph 0 0 'Cancelled') + (New-ItemParagraph 3 2 'Pro') + (New-ItemParagraph 4 2 'Con')
    $total = '<w:p><w:r><w:rPr><w:u w:val="double"/></w:rPr><w:t>1,800</w:t></w:r></w:p>'
    Write-Document $alphaDoc ($richTitle + $listItem + $diagram + $links + $listItem + $onlyMathHeading + $mixedMathHeading + $pictureHeading + $notation + $gapCode + $tableCode + $numbered + $bulletHeading + $more + $total) -withImage -numbering $numbering
    $nestedA = Join-Path $source 'Semester 01/Alpha/Module A/Notes/01. Same.docx'
    $nestedB = Join-Path $source 'Semester 01/Alpha/Notes/Topic B/01. Same.docx'
    Write-Document $nestedA ($title + '<w:p><w:r><w:t>Nested A content</w:t></w:r></w:p>' + $onlyImage) -withImage
    Write-Document $nestedB ($title + '<w:p><w:r><w:t>Nested B content</w:t></w:r></w:p>' + $onlyImage) -withImage
    $extraFiles = @{
        'Semester 01/Alpha/Additional Resources/Topic/lesson.url' = "[InternetShortcut]`nURL=https://example.test/nested-lesson"
        'Semester 01/Alpha/Additional Resources/Topic/broken.url' = '[InternetShortcut]'
        'Semester 01/Alpha/Lab Tasks/Handout.pdf' = 'Lab fixture'
        'Semester 01/Alpha/Assignments/Standalone.docx' = 'Standalone assignment fixture'
        'Semester 01/Alpha/Assignments/Task 1/Solutions/answer.c' = 'int answer = 42;'
        'General/Cover.docx' = 'Shared template fixture'
    }
    foreach ($relative in $extraFiles.Keys) {
        $path = Join-Path $source $relative
        [IO.Directory]::CreateDirectory((Split-Path $path -Parent)) | Out-Null
        Set-Content -LiteralPath $path -Value $extraFiles[$relative]
    }
    Build-Fixture
    $fixedHtml = Get-Content -LiteralPath $alphaPage -Raw
    Assert ($fixedHtml.Contains('<h1 class="note-title">I<sup>2</sup>C Bus</h1>')) 'Title notation was flattened.'
    Assert ($fixedHtml.Contains('href="#word-diagram"') -and $fixedHtml.Contains('id="word-diagram"') -and $fixedHtml.Contains('n=2#functions"')) 'Link fragment or diagram bookmark missing.'
    Assert ($fixedHtml.Contains('<p>List item</p>') -and $fixedHtml.Contains('<p>Cancelled</p>')) 'Indentation or cancelled numbering invented a bullet.'
    Assert ($fixedHtml.Contains('<u class="word-double">1,800</u>')) 'An accounting double underline became single.'
    Assert ($fixedHtml.Contains('background-color:#FFD670;') -and $fixedHtml.Contains('word-diagonal') -and $fixedHtml.Contains('<th colspan="2"></th>')) 'Table fill, diagonal or trailing grid columns disappeared.'
    foreach ($expected in @('i)</span> Before', 'ii)</span> Inside', '2.1</span> Step', 'iii)</span> After', '✓</span> Pro', '✗</span> Con')) {
        Assert ($fixedHtml.Contains('<span class="word-number">' + $expected)) "Lost list marker or counter across table: $expected"
    }
    Assert ($fixedHtml -notmatch '<[ou]l\b[^>]*>\s*<[ou]l\b') 'A list started at a deeper level generated invalid list nesting.'
    Assert ($fixedHtml.Contains('<h3 id="topic" class="note-heading"><span class="word-number">2.1.1</span> Topic')) 'Compound numbered headings lost their labels, heading semantics or stable anchors.'
    Assert ($fixedHtml.Contains('<span class="word-number">2.2.1</span> Reset topic')) 'A new parent heading did not restart its child numbering.'
    Assert ($fixedHtml -match '<li><h3 id="bullet-group"[^>]*>Bullet group .*?</h3>\s*<ul[^>]*>\s*<li>Child bullet') 'A bullet with a Heading style lost its anchor or nested list hierarchy.'
    $tableHtml = [regex]::Match($fixedHtml, 'Before listing([\s\S]*?)After listing').Value
    $tableListing = [regex]::Match($tableHtml, '<pre\b[^>]*><code\b[^>]*>([\s\S]*?)</code></pre>')
    Assert ($tableListing.Success -and [Net.WebUtility]::HtmlDecode($tableListing.Groups[1].Value) -ceq "if (a < b)`n`treturn;") 'Table code lost exact whitespace or its preformatted container.'
    Assert ($tableHtml.Contains('<span class="code-lang">JAVA</span>')) 'Table code lost its source language label.'
    Assert ($fixedHtml.Contains('<code class="math-annotated-code">for (i = 1; i &lt; n; i++)')) 'A nested table lost annotated code.'
    Assert ($fixedHtml.Contains('note-img') -and $fixedHtml.Contains('SS<sub>R</sub>') -and $fixedHtml.Contains('math-heading')) 'A list-gap picture or equation-only heading disappeared.'
    Assert ($fixedHtml.Contains('id="before"') -and -not $fixedHtml.Contains('id="before-x"')) 'A mixed text/math heading changed its existing bookmark.'
    Assert ([regex]::Matches($fixedHtml, '<figure class="note-figure">').Count -eq 2) 'A picture-only heading was discarded.'
    Assert ($fixedHtml -notmatch '<h[234]\b[^>]*>(?:(?!</h[234]>)[\s\S])*?<div\b') 'An equation heading contains invalid block markup.'
    Assert ($fixedHtml.Contains('<code>n<sup>2</sup><sub>i</sub><s>wrong</s></code>')) 'Monospace removed meaningful superscript/subscript/strikethrough formatting.'
    Assert ([Net.WebUtility]::HtmlDecode($fixedHtml).Contains("non$([char]0x2011)linear$([char]0x00AD)word")) 'Special Word hyphens disappeared from prose.'
    Assert ([Net.WebUtility]::HtmlDecode($fixedHtml).Contains("first();`n`n`nsecond();")) 'A code separator lost a literal newline.'
    $fixedHub = Get-Content -LiteralPath (Join-Path $output 'courses/alpha/index.html') -Raw
    Assert ($fixedHub.Contains('Lecture Notes (3)') -and $fixedHub.Contains('Module A') -and $fixedHub.Contains('Topic B')) 'Nested note collections were omitted or indistinguishable.'
    $nestedPages = @(Get-ChildItem -LiteralPath (Join-Path $output 'courses/alpha/notes') -Filter '*same*.html')
    Assert ($nestedPages.Count -eq 2 -and $nestedPages[0].Name -cne $nestedPages[1].Name) 'Nested notes with the same number/title collided.'
    $nestedImages = @(Get-ChildItem -LiteralPath (Join-Path $output 'courses/alpha/images') -Recurse -File -Filter 'image1.svg')
    Assert ($nestedImages.Count -eq 3 -and @($nestedImages.DirectoryName | Sort-Object -Unique).Count -eq 3) 'Nested notes shared an image directory.'
    Assert ($fixedHub.Contains('https://example.test/nested-lesson') -and $fixedHub.Contains('broken.url') -and $fixedHub.Contains('Lab%20Tasks/Handout.pdf') -and $fixedHub.Contains('Standalone.docx') -and $fixedHub.Contains('Solutions/answer.c')) 'A nested resource, direct assignment or nested solution was omitted.'
    Assert ((Get-Content -LiteralPath (Join-Path $output 'index.html') -Raw).Contains('General/Cover.docx')) 'General resources were omitted from the portal.'
    & (Join-Path $PSScriptRoot 'verify_site.ps1') -DocsDir $output -SourceRoot $source -ConfigPath $configPath
    # An explicitly empty array is valid, unlike an absent/null courses property.
    Set-Content -LiteralPath $configPath -Value '{"sourceBaseUrl":"https://example.test/","courses":[]}'
    Build-Fixture
    Assert (-not (Test-Path -LiteralPath (Join-Path $output 'courses/alpha/index.html'))) 'Explicitly removing a course did not prune its generated hub.'
    & (Join-Path $PSScriptRoot 'verify_site.ps1') -DocsDir $output -SourceRoot $source -ConfigPath $configPath

    $outside = Join-Path $fixture 'outside.txt'
    Set-Content -LiteralPath $outside -Value 'Preserve me'
    Set-Content -LiteralPath (Join-Path $output 'generated-files.json') -Value '["../outside.txt"]'
    $emptyStage = Join-Path $fixture 'empty-stage'
    [System.IO.Directory]::CreateDirectory($emptyStage) | Out-Null
    Assert-Throws { Publish-GeneratedSite $emptyStage $output } 'escapes its output directory'
    Assert ((Get-Content -LiteralPath $outside -Raw).Trim() -ceq 'Preserve me') 'Manifest traversal escaped publication root.'
} finally {
    $resolved = [System.IO.Path]::GetFullPath($fixture)
    Assert ((Split-Path $resolved -Parent) -eq $tempRoot.TrimEnd('\', '/') -and (Split-Path $resolved -Leaf) -match '^iut-build-tests-[a-f0-9]{32}$') 'Unsafe fixture cleanup path.'
    Remove-Item -LiteralPath $resolved -Recurse -Force
}
Write-Host 'Build integration checks passed: configuration validation, collision prevention, content controls, nested tables, equation properties, multi-course search, escaping, code tabs, obsolete output, failed-build preservation, empty indexes, and path containment.'
