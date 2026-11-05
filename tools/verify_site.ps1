param(
    [string]$DocsDir = (Join-Path (Split-Path $PSScriptRoot -Parent) 'docs'),
    [string]$SourceRoot = (Split-Path $PSScriptRoot -Parent),
    [string]$ConfigPath = (Join-Path $PSScriptRoot 'site.config.json')
)

$ErrorActionPreference = 'Stop'
$repoRoot = [System.IO.Path]::GetFullPath($SourceRoot)
$docsDir = [System.IO.Path]::GetFullPath($DocsDir)
. (Join-Path $PSScriptRoot 'site_build.ps1')
$sourceBase = (Read-SiteConfig $ConfigPath).sourceBaseUrl.TrimEnd('/') + '/'
$failures = [System.Collections.Generic.List[string]]::new()
$totalLinksChecked = 0
$codeBlocksChecked = 0
$fragmentIds = @{}

function Test-HtmlFragment([string]$filePath, [string]$fragment) {
    if (-not $fragment -or [System.IO.Path]::GetExtension($filePath) -ne '.html') { return $true }
    if (-not $fragmentIds.ContainsKey($filePath)) {
        $ids = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        $html = Get-Content -LiteralPath $filePath -Raw -Encoding UTF8
        foreach ($match in [regex]::Matches($html, '\bid\s*=\s*(["''])(.*?)\1|<a\b[^>]*\bname\s*=\s*(["''])(.*?)\3')) {
            $value = if ($match.Groups[2].Success) { $match.Groups[2].Value } else { $match.Groups[4].Value }
            $null = $ids.Add([System.Net.WebUtility]::HtmlDecode($value))
        }
        $fragmentIds[$filePath] = $ids
    }
    return $fragmentIds[$filePath].Contains([System.Uri]::UnescapeDataString($fragment))
}

function Test-ContainedFile([string]$baseDir, [string]$relativePath) {
    $resolved = [System.IO.Path]::GetFullPath((Join-Path $baseDir $relativePath))
    $relative = [System.IO.Path]::GetRelativePath($baseDir, $resolved)
    return ($relative -ne '..' -and $relative -notmatch '^\.\.[/\\]' -and
        -not [System.IO.Path]::IsPathRooted($relative) -and (Test-Path -LiteralPath $resolved -PathType Leaf))
}

Write-Host '=== IUT Notes Archive Link & Asset Verifier ===' -ForegroundColor Cyan
$htmlFiles = @(Get-ChildItem -LiteralPath $docsDir -Filter '*.html' -Recurse -File)
if ($htmlFiles.Count -eq 0) { $failures.Add('No HTML files found in the publication directory.') }
Write-Host "Found $($htmlFiles.Count) HTML files to verify."

foreach ($htmlFile in $htmlFiles) {
    $content = Get-Content -LiteralPath $htmlFile.FullName -Raw -Encoding UTF8
    $sourceFile = [System.IO.Path]::GetRelativePath($docsDir, $htmlFile.FullName)
    $links = [regex]::Matches($content, '\b(href|src)\s*=\s*(["''])(.*?)\2')
    foreach ($link in $links) {
        $target = [System.Net.WebUtility]::HtmlDecode($link.Groups[3].Value)
        if (-not $target) { continue }
        # Validate our generated source URLs against the checkout without network access.
        if ($target.StartsWith($sourceBase, [System.StringComparison]::Ordinal)) {
            $totalLinksChecked++
            $sourcePath = [System.Uri]::UnescapeDataString(($target.Substring($sourceBase.Length) -split '[?#]', 2)[0])
            if (-not (Test-ContainedFile $repoRoot $sourcePath)) {
                $failures.Add("${sourceFile}: Source download does not exist in the repository: $target")
            }
            continue
        }
        if ($target -match '^(?:[a-z][a-z0-9+.-]*:|//)') { continue }
        $totalLinksChecked++
        $localPath = [System.Uri]::UnescapeDataString(($target -split '[?#]', 2)[0])
        if (-not $localPath) {
            $resolved = $htmlFile.FullName
        } elseif ($localPath.StartsWith('/')) {
            $resolved = [System.IO.Path]::GetFullPath((Join-Path $docsDir $localPath.TrimStart('/')))
        } else {
            $resolved = [System.IO.Path]::GetFullPath((Join-Path $htmlFile.DirectoryName $localPath))
        }
        if (Test-Path -LiteralPath $resolved -PathType Container) { $resolved = Join-Path $resolved 'index.html' }
        $publishedPath = [System.IO.Path]::GetRelativePath($docsDir, $resolved)
        if (-not (Test-ContainedFile $docsDir $publishedPath)) {
            $failures.Add("${sourceFile}: Link is missing or outside the published directory: $target")
        } elseif ($target.Contains('#') -and -not (Test-HtmlFragment $resolved ($target -split '#', 2)[1])) {
            $failures.Add("${sourceFile}: Missing HTML fragment target: $target")
        }
    }

    if ($content -match '<p\b[^>]*>(?:(?!</p>)[\s\S])*?<(?:figure|div|table|pre)\b') {
        $failures.Add("${sourceFile}: Block content is incorrectly nested inside a paragraph.")
    }

    # Include malformed blocks with empty language classes or bodies.
    $codeBlocks = [regex]::Matches($content, '<pre\b[^>]*>\s*<code\b([^>]*)>([\s\S]*?)</code>\s*</pre>')
    $containers = [regex]::Matches($content, '<div\b[^>]*class="code-container"').Count
    $labels = [regex]::Matches($content, '<span class="code-lang">\s*[^<\s][^<]*</span>').Count
    if ($containers -ne $codeBlocks.Count -or $labels -ne $codeBlocks.Count) {
        $failures.Add("${sourceFile}: Code containers, language labels, and code blocks do not match.")
    }
    foreach ($code in $codeBlocks) {
        $codeBlocksChecked++
        # Rich code comments contain structured math and must bypass text-only
        # syntax highlighting. Plain listings still require a language class.
        $annotated = $code.Groups[1].Value -match '\bclass="math-annotated-code"' -and $code.Groups[2].Value -match 'class="math-inline"|<(?:sub|sup|s)>'
        if (($code.Groups[1].Value -notmatch '\bclass="language-[a-z0-9+-]+"' -and -not $annotated) -or
            -not [System.Net.WebUtility]::HtmlDecode($code.Groups[2].Value).Trim()) {
            $failures.Add("${sourceFile}: Code block has a missing language or empty body.")
        }
    }
}

function Assert-SearchScript([string]$scriptPath, [object[]]$expected) {
    $script = Get-Content -LiteralPath $scriptPath -Raw -Encoding utf8
    if ($script -notmatch '^\s*window\.COURSE_SEARCH_DATA\s*=\s*(\[[\s\S]*\])\s*;\s*$') { throw "Search data must be an array: $scriptPath" }
    $scriptData = @($Matches[1] | ConvertFrom-Json)
    if ((ConvertTo-SearchJson $scriptData) -cne (ConvertTo-SearchJson $expected)) { throw "Search data is out of sync: $scriptPath" }
}

try {
    $globalRecords = @()
    $courseIndexes = @()
    if (Test-Path -LiteralPath (Join-Path $docsDir 'courses')) {
        $courseIndexes = @(Get-ChildItem -LiteralPath (Join-Path $docsDir 'courses') -Filter 'search-index.json' -Recurse -File | Sort-Object FullName)
    }
    foreach ($indexFile in $courseIndexes) {
        $indexText = Get-Content -LiteralPath $indexFile.FullName -Raw -Encoding utf8
        if ($indexText.Trim() -notmatch '^\[') { throw "Search index must be an array: $($indexFile.FullName)" }
        $indexData = @($indexText | ConvertFrom-Json)
        foreach ($record in $indexData) {
            $expectedPath = [System.IO.Path]::GetRelativePath($docsDir, (Join-Path $indexFile.DirectoryName ('notes/' + $record.u))) -replace '\\', '/'
            if (-not $record.u -or -not $record.h -or -not $record.c -or $record.p -cne $expectedPath -or -not (Test-ContainedFile $docsDir $record.p)) { throw 'Search record is incomplete or points to a missing note.' }
            if ($record.s -and -not (Test-HtmlFragment (Join-Path $docsDir $record.p) $record.s.TrimStart('#'))) { throw "Search record points to a missing fragment: $($record.p)$($record.s)" }
        }
        Assert-SearchScript (Join-Path $indexFile.DirectoryName 'search-data.js') $indexData
        $globalRecords += $indexData
    }
    # Sort by canonical path so configured course order does not affect verification.
    $globalScript = Get-Content -LiteralPath (Join-Path $docsDir 'assets/js/search-data.js') -Raw
    if ($globalScript -notmatch '^\s*window\.COURSE_SEARCH_DATA\s*=\s*(\[[\s\S]*\])\s*;\s*$') { throw 'Global search data must be an array.' }
    $actualGlobal = @($Matches[1] | ConvertFrom-Json)
    if ((ConvertTo-SearchJson @($actualGlobal | Sort-Object p,s)) -cne (ConvertTo-SearchJson @($globalRecords | Sort-Object p,s))) { throw 'Global search data is out of sync.' }
    Write-Host "Search indexes verified: $($globalRecords.Count) sections across $($courseIndexes.Count) courses."
} catch {
    $failures.Add("Search index validation failed: $($_.Exception.Message)")
}

Write-Host "Links / Assets Checked: $totalLinksChecked"
Write-Host "Code Blocks Checked: $codeBlocksChecked"
if ($failures.Count -gt 0) {
    foreach ($failure in $failures) { Write-Host "ERROR: $failure" -ForegroundColor Red }
    throw "Site verification failed with $($failures.Count) error(s)."
}
Write-Host 'All publication links, source downloads, code blocks, and search indexes passed.' -ForegroundColor Green

