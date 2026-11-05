# Compare discovery and visible-content counts against the source archive, not
# the generated manifest: a successful build can still omit source material.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'site_build.ps1')
. (Join-Path $PSScriptRoot 'docx_converter.ps1')
$repo = Split-Path $PSScriptRoot -Parent
$docs = Join-Path $repo 'docs'
$config = Read-SiteConfig (Join-Path $PSScriptRoot 'site.config.json')
$wordNs = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main'
$mathNs = 'http://schemas.openxmlformats.org/officeDocument/2006/math'
$failures = [Collections.Generic.List[string]]::new()
$notes = 0; $images = 0; $equations = 0; $files = 0

# Word stores the difference between a pro and a con in numbering.xml, outside
# the paragraph's text. Read the source labels independently of the renderer.
function Get-ExpectedChecklist($zip, $xml) {
    if (-not $zip.GetEntry('word/numbering.xml')) { return }
    $numbering = Read-WordXmlPart $zip 'word/numbering.xml'
    $ns = [Xml.XmlNamespaceManager]::new($xml.NameTable)
    $ns.AddNamespace('w', $wordNs)
    $symbols = @{ ([string][char]0xF0FC) = '✓'; ([string][char]0xF0FB) = '✗'; '☑' = '☑' }
    $definitions = @{}
    foreach ($num in $numbering.SelectNodes('/w:numbering/w:num', $ns)) {
        $abstract = $num.abstractNumId.val
        $levels = $numbering.SelectNodes("//w:abstractNum[@w:abstractNumId='$abstract']/w:lvl", $ns)
        foreach ($lvl in (@($levels) + @($num.SelectNodes('w:lvlOverride/w:lvl[w:lvlText]', $ns)))) {
            $definitions["$($num.numId):$($lvl.ilvl)"] = $lvl.lvlText.val
        }
    }
    foreach ($pr in $xml.SelectNodes('//w:p[not(ancestor::w:txbxContent)]/w:pPr/w:numPr', $ns)) {
        $label = $definitions["$($pr.numId.val):$([int]$pr.ilvl.val)"]
        if ($label -and $symbols.ContainsKey($label)) { $symbols[$label] }
    }
}
function Get-ExpectedSourceUrl([string]$path) {
    $relative = [IO.Path]::GetRelativePath($repo, $path) -replace '\\', '/'
    return $config.sourceBaseUrl.TrimEnd('/') + '/' + (($relative.Split('/') | ForEach-Object { [Uri]::EscapeDataString($_) }) -join '/')
}
function Get-VisibleWordObjects($node) {
    if ($node.LocalName -like '*Pr') { return }
    if ($node.NamespaceURI -eq $wordNs -and $node.LocalName -eq 'p') {
        $style = $node.SelectSingleNode('./*[local-name()="pPr"]/*[local-name()="pStyle"]')
        if ($style -and $style.GetAttribute('val', $wordNs) -like 'TOC*') { return }
    }
    if ($node.NamespaceURI -eq $wordNs -and $node.LocalName -in @('drawing', 'pict', 'object')) { 'image'; return }
    if ($node.NamespaceURI -eq $mathNs -and $node.LocalName -eq 'oMath') { 'math'; return }
    if ($node.LocalName -eq 'AlternateContent') {
        $branch = $node.SelectSingleNode('./*[local-name()="Fallback"]')
        if (-not $branch) { $branch = $node.SelectSingleNode('./*[local-name()="Choice"]') }
        if ($branch) { foreach ($child in $branch.ChildNodes) { Get-VisibleWordObjects $child } }
        return
    }
    foreach ($child in $node.ChildNodes) { Get-VisibleWordObjects $child }
}
foreach ($course in $config.courses) {
    $source = Join-Path $repo $course.sourcePath
    $courseDir = Join-Path $docs "courses/$($course.id)"
    $hub = [IO.File]::ReadAllText((Join-Path $courseDir 'index.html'))
    $plainHub = Get-HtmlText $hub
    $noteSection = [regex]::Match($hub, '<section\b[^>]*id="notes"[^>]*>([\s\S]*?)</section>').Groups[1].Value
    foreach ($file in Get-ChildItem -LiteralPath $source -Recurse -File | Where-Object { $_.Name -notin @('README.md', '.gitkeep') }) {
        $files++
        $url = Escape-Html (Get-ExpectedSourceUrl $file.FullName)
        $parentParts = ([IO.Path]::GetRelativePath($source, $file.DirectoryName)) -split '[/\\]'
        if ($file.Extension -ieq '.docx' -and 'Notes' -in $parentParts) {
            $item = @([regex]::Matches($noteSection, '<li\b[^>]*>([\s\S]*?)</li>') | Where-Object { $_.Value.Contains($url) })
            if ($item.Count -ne 1) { $failures.Add("Lecture has no unique HTML/download listing: $($file.FullName)"); continue }
            $href = [regex]::Match($item[0].Value, 'href="(notes/[^"#]+)"').Groups[1].Value
            if (-not $href) { $failures.Add("Lecture has no HTML page: $($file.FullName)"); continue }
            $page = Get-ContainedPath $courseDir ([Net.WebUtility]::HtmlDecode($href))
            $html = [IO.File]::ReadAllText($page)
            $article = [regex]::Match($html, '<article class="note-body">([\s\S]*?)</article>').Groups[1].Value
            $zip = [IO.Compression.ZipFile]::OpenRead($file.FullName)
            try {
                $xml = Read-WordXmlPart $zip 'word/document.xml'
                $expectedMarks = (Get-ExpectedChecklist $zip $xml) -join ''
                $actualMarks = ([regex]::Matches($article, '<span class="word-number">([✓✗☑])</span>') | ForEach-Object { $_.Groups[1].Value }) -join ''
                if ($actualMarks -cne $expectedMarks) { $failures.Add("Checklist markers changed in $page ($actualMarks vs $expectedMarks).") }
                $objects = @(Get-VisibleWordObjects ($xml.SelectSingleNode('/*/*[local-name()="body"]')))
                $expectedImages = @($objects | Where-Object { $_ -eq 'image' }).Count
                $expectedMath = @($objects | Where-Object { $_ -eq 'math' }).Count
                $actualImages = [regex]::Matches($article, '<img\b[^>]*class="note-img"').Count
                $actualMath = [regex]::Matches($article, '<span class="math-inline">').Count
                if ($actualImages -ne $expectedImages -or $actualMath -ne $expectedMath) { $failures.Add("Source content omitted in $page (images $actualImages/$expectedImages; equations $actualMath/$expectedMath).") }
                $images += $actualImages; $equations += $actualMath; $notes++
            } finally { $zip.Dispose() }
        } elseif (-not $hub.Contains($url)) {
            [string]$text = if ($file.Extension -ieq '.url' -or $file.Name -eq 'Tasks.txt') { Get-Content -LiteralPath $file.FullName -Raw } else { '' }
            $target = [regex]::Match($text, '(?m)^URL=(.+)\r?$').Groups[1].Value.Trim()
            $prompt = ($text -replace '\s+', ' ').Trim()
            if ($file.Extension -ieq '.url' -and $target -and $hub.Contains((Escape-Html $target))) { continue }
            if ($file.Name -eq 'Tasks.txt' -and (-not $prompt -or $plainHub.Contains($prompt))) { continue }
            $failures.Add("Source resource is not listed: $($file.FullName)")
        }
    }
}
$general = Join-Path $repo 'General'
if (Test-Path -LiteralPath $general) {
    $portal = [IO.File]::ReadAllText((Join-Path $docs 'index.html'))
    foreach ($file in Get-ChildItem -LiteralPath $general -Recurse -File | Where-Object Name -ne '.gitkeep') {
        if (-not $portal.Contains((Escape-Html (Get-ExpectedSourceUrl $file.FullName)))) { $failures.Add("General resource is not listed: $($file.FullName)") }
    }
}
if ($failures.Count) { $failures | Select-Object -First 25 | ForEach-Object { Write-Host $_ }; throw "Source coverage failed with $($failures.Count) discrepancy(s)." }
Write-Host "Source coverage passed: $notes lecture DOCX files, $images image placements, $equations equations, and $files course files."
