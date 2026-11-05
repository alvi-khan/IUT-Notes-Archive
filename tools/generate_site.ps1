<#
.SYNOPSIS
    Full Static Website Generator for IUT Notes Archive
    Builds configured courses, extracted diagrams, resources, and the archive portal.
#>

param(
    [string]$SourceRoot = (Split-Path $PSScriptRoot -Parent),
    [string]$OutputDir = (Join-Path (Split-Path $PSScriptRoot -Parent) 'docs'),
    [string]$ConfigPath = (Join-Path $PSScriptRoot 'site.config.json')
)

$ErrorActionPreference = 'Stop'
$repoRoot = [System.IO.Path]::GetFullPath($SourceRoot)
$outputRoot = [System.IO.Path]::GetFullPath($OutputDir)
. (Join-Path $PSScriptRoot 'docx_converter.ps1')
. (Join-Path $PSScriptRoot 'site_templates.ps1')
. (Join-Path $PSScriptRoot 'site_build.ps1')
. (Join-Path $PSScriptRoot 'site_sources.ps1')
$config = Read-SiteConfig $ConfigPath

function Get-SourceUrl([string]$fullPath) {
    $relativePath = [System.IO.Path]::GetRelativePath($repoRoot, $fullPath) -replace '\\', '/'
    $encodedPath = ($relativePath.Split('/') | ForEach-Object { [System.Uri]::EscapeDataString($_) }) -join '/'
    return $config.sourceBaseUrl.TrimEnd('/') + '/' + $encodedPath
}

$buildRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('iut-build-' + [guid]::NewGuid().ToString('N'))
$docsDir = Join-Path $buildRoot 'docs'
[System.IO.Directory]::CreateDirectory($docsDir) | Out-Null
$globalSearchRecords = @()
$courseRoutes = @{}

try {
foreach ($course in $config.courses) {
    $sourceCourseDir = Get-ContainedPath $repoRoot $course.sourcePath
    if (-not (Test-Path -LiteralPath $sourceCourseDir -PathType Container)) { throw "Missing course source: $sourceCourseDir" }
    $courseCode = $course.code
    $courseTitle = $course.title
    $courseLabel = Escape-Html "$courseCode`: $courseTitle"
    $courseDir = Join-Path $docsDir "courses/$($course.id)"
    $notesOutDir = Join-Path $courseDir 'notes'
    $imagesBaseDir = Join-Path $courseDir 'images'
    foreach ($directory in @($courseDir, $notesOutDir, $imagesBaseDir)) { [System.IO.Directory]::CreateDirectory($directory) | Out-Null }
    $courseRoutes[$sourceCourseDir] = "courses/$($course.id)/index.html"

$notesSourceDir = Join-Path $sourceCourseDir 'Notes'
Write-Host ">>> Scanning notes in: $notesSourceDir" -ForegroundColor Cyan
# Resource-only courses legitimately have no Notes directory. Treat that like
# an empty directory, while still surfacing errors reading an existing one.
$docxFiles = @(Get-CourseNoteFiles $sourceCourseDir)

# Collect notes metadata
$notesMeta = @()
$noteIndex = 1

foreach ($docFile in $docxFiles) {
    $fileName = $docFile.Name
    $rawNum = ""
    if ($fileName -match '^(\d+)\.') {
        $rawNum = $matches[1]
    } else {
        $rawNum = "{0:D2}" -f $noteIndex
    }
    
    $cleanTitle = $fileName -replace '^\d+\.\s*', '' -replace '\.docx$', ''
    $slug = ("note-" + $rawNum + "-" + (Get-Slug $cleanTitle))
    $imageFolder = "note-$rawNum"
    $group = ''
    if ($docFile.DirectoryName -ne $notesSourceDir) {
        $relative = [IO.Path]::GetRelativePath($sourceCourseDir, $docFile.FullName) -replace '\\', '/'
        $group = (([IO.Path]::GetDirectoryName($relative) -split '[/\\]' | Where-Object { $_ -ne 'Notes' }) -join ' / ')
        $hash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($relative))).Substring(0, 12).ToLowerInvariant()
        # Collections often restart numbering at 01 and repeat titles. Namespace
        # only new nested notes; preserve all established direct-note URLs.
        $slug = 'note-' + (Get-Slug $group) + '-' + (Get-Slug $cleanTitle) + '-' + $hash
        $imageFolder = 'note-' + (Get-Slug $group) + '-' + $hash
    }
    
    $notesMeta += [PSCustomObject]@{
        Index = $noteIndex
        NumberStr = $rawNum
        FileName = $fileName
        Group = $group
        ImageFolder = $imageFolder
        # Keep filename-based URLs stable while using the title inside the document.
        Title = Get-DocxTitle $docFile.FullName $cleanTitle
        Slug = $slug
        SourcePath = $docFile.FullName
        RawDocxRel = Get-SourceUrl $docFile.FullName
        RawDocxRelFromCourse = Get-SourceUrl $docFile.FullName
        HtmlFileName = "$slug.html"
        HtmlRelFromCourse = "notes/$slug.html"
        HtmlRelFromNote = "$slug.html"
    }
    $noteIndex++
}

Assert-UniqueNoteOutputs @($notesMeta)
Write-Host "Found $($notesMeta.Count) lecture notes to convert." -ForegroundColor Green

# --------------------------------------------------------------------------
# Function to convert a single Note to complete HTML page
# --------------------------------------------------------------------------
function Convert-NoteToHtmlPage($meta, $allMeta) {
    Write-Host "Converting [$($meta.NumberStr)]: $($meta.Title)..." -ForegroundColor Yellow
    
    $noteImgFolder = $meta.ImageFolder
    $noteImgDiskDir = Join-Path $imagesBaseDir $noteImgFolder
    if (-not (Test-Path $noteImgDiskDir)) { New-Item -ItemType Directory -Path $noteImgDiskDir -Force | Out-Null }
    $noteImgRelDir = "../images/$noteImgFolder"
    
    $zip = [System.IO.Compression.ZipFile]::OpenRead($meta.SourcePath)
    try {
    
    # 1. Rels
    $rels = @{}
    $relsEntry = $zip.GetEntry("word/_rels/document.xml.rels")
    if ($relsEntry) {
        $relsDoc = Read-WordXmlPart $zip 'word/_rels/document.xml.rels'
        foreach ($r in $relsDoc.Relationships.Relationship) {
            $rels[$r.Id] = $r.Target
        }
    }
    
    $numbering = Read-WordNumbering $zip
    $titleHtml = Escape-Html $meta.Title

    # 3. Document Body
    $doc = Read-WordXmlPart $zip 'word/document.xml'
    
    $ns = New-Object System.Xml.XmlNamespaceManager($doc.NameTable)
    $ns.AddNamespace("w", "http://schemas.openxmlformats.org/wordprocessingml/2006/main")
    $ns.AddNamespace("a", "http://schemas.openxmlformats.org/drawingml/2006/main")
    $ns.AddNamespace("asvg", "http://schemas.microsoft.com/office/drawing/2016/SVG/main")
    $ns.AddNamespace("wp", "http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing")
    $ns.AddNamespace("r", "http://schemas.openxmlformats.org/officeDocument/2006/relationships")
    $ns.AddNamespace("m", "http://schemas.openxmlformats.org/officeDocument/2006/math")
    
    $body = $doc.SelectSingleNode("//w:body", $ns)
    $elements = @(Get-WordContentChildren $body)
    
    $bodyHtml = ""
    $listStack = [Collections.Generic.List[object]]::new()
    $inCodeBlock = $false
    $currentCodeParas = New-Object System.Collections.Generic.List[object]
    $tocItems = @()
    $tableCount = 0
    $noteSearchRecords = @()
    $currSectionTitle = "Overview"
    $currSectionSlug = ""
    $currSectionSnippet = ""
    
    # Helper to check if node is a code paragraph
    function Is-CodePara($node) {
        return Test-WordCodeParagraph $node $ns
    }

    # Helper to flush accumulated code block
    function Flush-CodeBlock() {
        $html = Convert-CodeParagraphsToHtml @($currentCodeParas.ToArray())
        $currentCodeParas.Clear()
        return $html
    }
    
    for ($i = 0; $i -lt $elements.Count; $i++) {
        $el = $elements[$i]
        $localName = $el.LocalName
        
        if ($localName -eq "tbl") {
            $bodyHtml += Close-WordLists $listStack
            if ($inCodeBlock) {
                $bodyHtml += Flush-CodeBlock
                $inCodeBlock = $false
            }
            
            $tableCount++
            $tableHtml = Convert-TableNode $el $ns $rels $noteImgRelDir $zip $noteImgDiskDir $numbering
            $bodyHtml += $tableHtml
            $currSectionSnippet += ' ' + (Get-HtmlText $tableHtml)
        } elseif ($localName -eq "p") {
            $pStyle = $el.SelectSingleNode("./w:pPr/w:pStyle/@w:val", $ns).Value
            $isCode = Is-CodePara $el
            $listItem = Get-WordListItem $el $ns $numbering
            
            # Skip Word static TOC entries (they contain baked-in page numbers)
            if ($pStyle -like "TOC*") {
                continue
            }
            
            # Check for empty paragraph between code paragraphs
            if (-not $isCode -and $inCodeBlock -and (Test-WordParagraphEmpty $el $ns)) {
                $nextIsCode = $false
                if ($i + 1 -lt $elements.Count) {
                    $nextIsCode = Is-CodePara $elements[$i + 1]
                }
                if ($nextIsCode) {
                    # Retain literal breaks/tabs in separator paragraphs too.
                    $currentCodeParas.Add([pscustomobject]@{ Text = Get-CodeBlockText $el $ns; Marker = '' })
                    continue
                }
            }
            
            # Check for empty paragraph between list items
            if (-not $listItem -and $listStack.Count -gt 0 -and (Test-WordParagraphEmpty $el $ns)) {
                $nextIsList = $false
                if ($i + 1 -lt $elements.Count) {
                    $nextIsList = Get-WordListItem $elements[$i + 1] $ns $numbering
                }
                if ($nextIsList) {
                    continue
                }
            }
            
            # Code block handling
            if ($isCode) {
                $bodyHtml += Close-WordLists $listStack
                $inCodeBlock = $true
                $record = Get-WordCodeRecord $el $ns $rels
                $currentCodeParas.Add($record)
                $currSectionSnippet += " " + $record.Text
                continue
            } else {
                if ($inCodeBlock) {
                    $bodyHtml += Flush-CodeBlock
                    $inCodeBlock = $false
                }
            }
            
            # List paragraph handling with hierarchical nesting
            if ($listItem -and $pStyle -notlike 'Heading*') {
                $itemContent = Convert-ParagraphRuns $el $ns $rels $noteImgRelDir $zip $noteImgDiskDir
                if (-not $itemContent.Trim()) { continue }
                $itemHtml = Add-WordListItem $listStack $numbering $listItem $itemContent
                $bodyHtml += $itemHtml
                $rawItemText = Get-HtmlText $itemHtml
                if ($rawItemText.Trim()) {
                    $currSectionSnippet += " " + $rawItemText.Trim()
                }
                continue
            }
            $bulletHeading = $listItem -and $listItem.Format -eq 'bullet'
            if (-not $bulletHeading) { $bodyHtml += Close-WordLists $listStack }
            
            # Headings
            if ($pStyle -like "Heading*") {
                $lvl = $pStyle -replace '[^0-9]', ''
                if (-not $lvl) { $lvl = "2" }
                $tag = if ($lvl -eq "1" -or $lvl -eq "2") { "h2" } elseif ($lvl -eq "3") { "h3" } else { "h4" }
                
                $headingRuns = Convert-ParagraphRuns $el $ns $rels $noteImgRelDir $zip $noteImgDiskDir
                if ($listItem -and -not $bulletHeading) {
                    $null = Get-NextListOrdinal $numbering.Counters $numbering.Starts $numbering.Restarts $listItem.Id $listItem.Level
                    $label = Get-WordNumberLabel $numbering.Counters $numbering.Starts $numbering.Formats $numbering.Texts $listItem.Id $listItem.Level
                    $headingRuns = '<span class="word-number">' + (Escape-Html $label) + '</span> ' + $headingRuns
                }
                $headingText = Get-HtmlText $headingRuns
                if (-not $headingText.Trim()) {
                    if ($bulletHeading -and $headingRuns.Trim()) {
                        $bodyHtml += Add-WordListItem $listStack $numbering $listItem $headingRuns
                    } else { $bodyHtml += Format-ParagraphHtml $headingRuns }
                    continue
                }
                
                # Preserve existing bookmarks for mixed text/math headings;
                # use visible equation text only for previously omitted headings.
                $legacyHeadingText = ($el.SelectNodes('.//w:t', $ns) | ForEach-Object InnerText) -join ''
                $slug = Get-Slug $(if ($legacyHeadingText.Trim()) { $legacyHeadingText } else { $headingText })
                # Ensure unique slug
                $uniqueSlug = $slug
                $slugCounter = 1
                while ($tocItems | Where-Object { $_.Slug -eq $uniqueSlug }) {
                    $uniqueSlug = "$slug-$slugCounter"
                    $slugCounter++
                }
                
                $tocItems += [PSCustomObject]@{
                    Title = $headingText.Trim()
                    Level = [int]$lvl
                    Slug = $uniqueSlug
                }
                
                # Flush previous search section
                if ($currSectionSnippet.Trim()) {
                    $noteSearchRecords += [PSCustomObject]@{
                        n = $meta.NumberStr
                        t = $meta.Title
                        u = $meta.HtmlFileName
                        h = $currSectionTitle
                        s = if ($currSectionSlug) { "#$currSectionSlug" } else { "" }
                        c = $currSectionSnippet.Trim()
                    }
                }
                $currSectionTitle = $headingText.Trim()
                $currSectionSlug = $uniqueSlug
                $currSectionSnippet = ""
                
                # Word equation paragraphs are block-level normally, but headings
                # require phrasing content. Keep the complete formula inside h2–h4.
                $headingRuns = $headingRuns -replace '<div class="math-block">([\s\S]*?)</div>', '<span class="math-heading">$1</span>'
                $headingHtml = "<$tag id=`"$uniqueSlug`" class=`"note-heading`">$headingRuns <a href=`"#$uniqueSlug`" class=`"heading-anchor`" aria-label=`"Anchor`">#</a></$tag>"
                # Keep the heading's link and TOC entry while nesting its children.
                if ($bulletHeading) {
                    $bodyHtml += Add-WordListItem $listStack $numbering $listItem $headingHtml
                } else { $bodyHtml += "`n$headingHtml`n" }
                continue
            }
            
            $pHtml = Convert-ParagraphRuns $el $ns $rels $noteImgRelDir $zip $noteImgDiskDir
            # A plain title string cannot represent equations, links or scripts.
            # Promote the rendered runs, keeping block content in the article.
            if ($i -eq 0 -and $pHtml -notmatch '<(?:figure|div)\b|class="math-inline"' -and
                (Get-HtmlText $pHtml) -ceq $meta.Title.Trim()) {
                if ($pHtml -match '<(?:sup|sub|s|u|a|br|em|code)\b|id="word-') {
                    $titleHtml = $pHtml
                }
                continue
            }
            if ($pHtml.Trim()) {
                $bodyHtml += (Format-ParagraphHtml $pHtml) + "`n"
            }
            $rawParaText = Get-HtmlText $pHtml
            if ($rawParaText.Trim()) {
                $currSectionSnippet += " " + $rawParaText.Trim()
            }
        } else {
            Assert-NoUnsupportedWordContent $el
        }
    }
    
    $bodyHtml += Close-WordLists $listStack
    if ($inCodeBlock) {
        $bodyHtml += Flush-CodeBlock
        $inCodeBlock = $false
    }
    
    # Flush final section snippet to search records
    if ($currSectionSnippet.Trim()) {
        $noteSearchRecords += [PSCustomObject]@{
            n = $meta.NumberStr
            t = $meta.Title
            u = $meta.HtmlFileName
            h = $currSectionTitle
            s = if ($currSectionSlug) { "#$currSectionSlug" } else { "" }
            c = $currSectionSnippet.Trim()
        }
    }
    
    } finally { $zip.Dispose() }
    
    $actualDiagramCount = (Get-ChildItem -Path $noteImgDiskDir -File).Count
    
    # Build On-page Table of Contents
    $tocHtml = ""
    if ($tocItems.Count -gt 0) {
        $tocListItems = ""
        foreach ($ti in $tocItems) {
            $indent = if ($ti.Level -ge 3) { "style=`"padding-left: 1rem;`"" } else { "" }
            $tocListItems += "<li $indent><a href=`"#$($ti.Slug)`">$(Escape-Html $ti.Title)</a></li>`n"
        }
        $tocHtml = @"
<details class="toc-box" open>
  <summary>Table of Contents ($($tocItems.Count) sections)</summary>
  <ul>
    $tocListItems
  </ul>
</details>
"@
    }
    
    # Build Previous / Next navigation
    $currIndex = $meta.Index
    $prevMeta = if ($currIndex -gt 1) { $allMeta[$currIndex - 2] } else { $null }
    $nextMeta = if ($currIndex -lt $allMeta.Count) { $allMeta[$currIndex] } else { $null }
    
    $prevLink = if ($prevMeta) { "<a href=`"$($prevMeta.HtmlFileName)`" class=`"prev`">&larr; $($prevMeta.NumberStr). $(Escape-Html $prevMeta.Title)</a>" } else { "<span></span>" }
    $nextLink = if ($nextMeta) { "<a href=`"$($nextMeta.HtmlFileName)`" class=`"next`">$($nextMeta.NumberStr). $(Escape-Html $nextMeta.Title) &rarr;</a>" } else { "<span></span>" }
    
    $paginationHtml = @"
<nav class="study-pagination">
  $prevLink
  $nextLink
</nav>
"@
    
    # Build Sidebar links
    $sidebarNavItems = ""
    foreach ($m in $allMeta) {
        $activeClass = if ($m.Index -eq $currIndex) { "active" } else { "" }
        $sidebarNavItems += @"
<li class="nav-item">
  <a href="$($m.HtmlFileName)" class="nav-link $activeClass">
    <span class="nav-num">$($m.NumberStr).</span>
    <span class="nav-text">$(Escape-Html $(if ($m.Group) { "$($m.Group) / $($m.Title)" } else { $m.Title }))</span>
  </a>
</li>
"@
    }
    
    $noteBreadcrumbs = '<a href="../../../index.html">Semesters</a><span>/</span><a href="../index.html">' + (Escape-Html $courseCode) + '</a><span>/</span><span class="current">' + (Escape-Html "$($meta.NumberStr). $($meta.Title)") + '</span>'
    # Assemble Full Note HTML Page
    $notePageHtml = @"
<!DOCTYPE html>
<html lang="en">
<head>
$(Get-SiteHead "$($meta.NumberStr). $($meta.Title) - $courseCode | IUT Notes Archive" "../../../")
</head>
<body data-site-root="../../../">
$(Get-SiteHeader "../../../" $noteBreadcrumbs -withSidebar)

  <!-- Container -->
  <div class="app-container">
    <!-- Sidebar -->
    <aside class="app-sidebar" id="app-sidebar">
      <div class="sidebar-header">
        <div class="sidebar-course-title">$courseLabel</div>
        <div class="sidebar-course-links">
          <a href="../index.html">Course Hub</a>
          <span>&bull;</span>
          <a href="../index.html#resources">Resources</a>
          <span>&bull;</span>
          <a href="../index.html#assignments">Assignments</a>
        </div>
      </div>
      <div class="sidebar-label">Lecture Notes</div>
      <ul class="nav-list">
        $sidebarNavItems
      </ul>
    </aside>

    <!-- Main Content -->
    <main class="app-content">
      <div class="content-inner">
        <!-- Note Header -->
        <div class="study-note-header">
          <div class="study-note-meta">
            <span>Lecture $($meta.NumberStr)</span>
            <span class="sep">&bull;</span>
            <span>$(Escape-Html $courseCode)</span>
            <span class="sep">&bull;</span>
            <a href="$($meta.RawDocxRel)" download>Download .docx</a>
          </div>
          <h1 class="note-title">$titleHtml</h1>
        </div>

        <!-- Table of Contents -->
        $tocHtml

        <!-- Note Body -->
        <article class="note-body">
          $bodyHtml
        </article>

        <!-- Pagination -->
        $paginationHtml

  $(Get-SiteFooter)
      </div>
    </main>
  </div>

  <script src="../search-data.js"></script>
  <script src="../../../assets/js/prism.js"></script>
  <script src="../../../assets/js/main.js"></script>
</body>
</html>
"@
    
    $outFilePath = Join-Path $notesOutDir $meta.HtmlFileName
    Set-Content -Path $outFilePath -Value $notePageHtml -Encoding UTF8
    
    # Store stats back in meta for course hub
    $meta | Add-Member -NotePropertyName DiagramCount -NotePropertyValue $actualDiagramCount -Force
    $meta | Add-Member -NotePropertyName TableCount -NotePropertyValue $tableCount -Force
    $meta | Add-Member -NotePropertyName SectionsCount -NotePropertyValue $tocItems.Count -Force
    
    return $noteSearchRecords
}

# Run conversion for the configured course's notes.
$allSearchRecords = @()
foreach ($m in $notesMeta) {
    $records = Convert-NoteToHtmlPage $m $notesMeta
    if ($records) {
        foreach ($record in @($records)) {
            $record | Add-Member -NotePropertyName p -NotePropertyValue "courses/$($course.id)/notes/$($record.u)"
            $record | Add-Member -NotePropertyName course -NotePropertyValue $courseCode
        }
        $allSearchRecords += $records
    }
}

Write-Host "All $($notesMeta.Count) lecture notes converted successfully!" -ForegroundColor Green

# Generate Search Index Data
Write-Host ">>> Generating Course Search Index ($($allSearchRecords.Count) sections)..." -ForegroundColor Cyan
$searchJson = ConvertTo-SearchJson @($allSearchRecords)
$searchJsContent = "window.COURSE_SEARCH_DATA = $searchJson;"
Set-Content -Path (Join-Path $courseDir "search-data.js") -Value $searchJsContent -Encoding UTF8
Set-Content -Path (Join-Path $courseDir "search-index.json") -Value $searchJson -Encoding UTF8

$globalSearchRecords += $allSearchRecords

# --------------------------------------------------------------------------
# Process Additional Resources
# --------------------------------------------------------------------------
Write-Host ">>> Processing Additional Resources..." -ForegroundColor Cyan
# Expose every supporting file, regardless of how a course organizes it. Notes
# already converted to HTML and assignments rendered below are not duplicated.
$notePaths = @{}
foreach ($note in $notesMeta) { $notePaths[$note.SourcePath] = $true }
$resourceFiles = @(Get-ChildItem -LiteralPath $sourceCourseDir -Recurse -File | Where-Object {
    $relative = [IO.Path]::GetRelativePath($sourceCourseDir, $_.FullName)
    $first = ($relative -split '[/\\]')[0]
    $_.Name -notin @('README.md', '.gitkeep') -and $first -ne 'Assignments' -and -not $notePaths.ContainsKey($_.FullName)
} | Sort-Object FullName)
$resources = @(Get-SiteResourceEntries $resourceFiles $sourceCourseDir)

# --------------------------------------------------------------------------
# Process Assignments
# --------------------------------------------------------------------------
Write-Host ">>> Processing Assignments..." -ForegroundColor Cyan
$assignmentsSourceDir = Join-Path $sourceCourseDir "Assignments"
$assignmentsData = @()

if (Test-Path $assignmentsSourceDir) {
    $assignDirs = @((Get-Item -LiteralPath $assignmentsSourceDir)) + @(Get-ChildItem -LiteralPath $assignmentsSourceDir -Directory -Recurse | Sort-Object FullName)
    foreach ($ad in $assignDirs) {
        $taskFile = Join-Path $ad.FullName "Tasks.txt"
        $taskPrompt = ""
        if (Test-Path $taskFile) {
            $taskPrompt = ([string](Get-Content -LiteralPath $taskFile -Raw)).Trim()
        }
        
        $filesList = @()
        $subFiles = Get-ChildItem -LiteralPath $ad.FullName -File | Sort-Object Name
        foreach ($sf in $subFiles) {
            if ($sf.Name -notin @('Tasks.txt', '.gitkeep')) {
                $filesList += [PSCustomObject]@{
                    Name = $sf.Name
                    Size = Format-FileSize $sf.Length
                    Extension = $sf.Extension.TrimStart('.').ToUpper()
                    RelPath = Get-SourceUrl $sf.FullName
                }
            }
        }
        
        if (-not $taskPrompt -and $filesList.Count -eq 0) { continue }
        $assignmentsData += [PSCustomObject]@{
            Title = if ($ad.FullName -eq $assignmentsSourceDir) { 'Assignments' } else { ([IO.Path]::GetRelativePath($assignmentsSourceDir, $ad.FullName) -replace '[/\\]', ' / ') }
            TaskPrompt = $taskPrompt
            Files = $filesList
        }
    }
}

# --------------------------------------------------------------------------
# Generate Course Hub
# --------------------------------------------------------------------------
Write-Host ">>> Generating Course Hub: courses/$($course.id)/index.html..." -ForegroundColor Cyan

# Lecture Notes List HTML
$notesListHtml = ""
foreach ($m in $notesMeta) {
    $groupHtml = if ($m.Group) { '<span class="resource-meta">' + (Escape-Html $m.Group) + '</span>' } else { '' }
    $notesListHtml += @"
<li class="clean-list-item">
  <div class="clean-list-left">
    <span class="clean-list-num">$($m.NumberStr).</span>
    <a href="notes/$($m.HtmlFileName)" class="clean-list-title">$(Escape-Html $m.Title)</a>$groupHtml
  </div>
  <div class="clean-list-right">
    <a href="$($m.RawDocxRelFromCourse)" class="word-download" download aria-label="Download $(Escape-Html $m.Title) as a Word document" title="Download Word document">
      <img src="../../assets/icons/word-download.svg" width="28" height="28" alt="" aria-hidden="true">
    </a>
  </div>
</li>
"@
}

# Omit the whole section for courses without convertible lecture notes, including
# courses whose Notes folder contains only PDFs or other source formats.
$notesSectionHtml = if ($notesMeta.Count -gt 0) {
    @"
      <!-- Section: Lecture Notes -->
      <section class="study-section" id="notes">
        <h2 class="study-section-title">Lecture Notes ($($notesMeta.Count))</h2>
        <ul class="clean-list">
          $notesListHtml
        </ul>
      </section>
"@
} else { '' }

# Additional Resources List HTML
$resourcesListHtml = Get-SiteResourcesHtml $resources '../../'

# Assignments List HTML
$assignmentsListHtml = ""
foreach ($asgn in $assignmentsData) {
    $filesDownloadHtml = @()
    foreach ($af in $asgn.Files) {
        $filesDownloadHtml += "<a href=`"$(Escape-Html $af.RelPath)`" download>Download $(Escape-Html $af.Name) ($($af.Size))</a>"
    }
    $filesDownloadHtml = $filesDownloadHtml -join ' &nbsp;&bull;&nbsp; '
    
    $promptHtml = ""
    if ($asgn.TaskPrompt) {
        $promptHtml = "<div class='task-brief-box'><strong>Task:</strong> $(Escape-Html $asgn.TaskPrompt)</div>"
    }
    
    $assignmentsListHtml += @"
<div style="padding: 1rem 1.25rem; background: var(--bg-surface); border: 1px solid var(--border); border-radius: 12px; margin-bottom: 1rem;">
  <h3 style="font-size: 1.05rem; font-weight: 600; color: var(--text-main); margin-bottom: 0.35rem;">$(Escape-Html $asgn.Title)</h3>$promptHtml
  <div style="font-size: 0.85rem; color: var(--text-muted); margin-top: 0.4rem;">
    $filesDownloadHtml
  </div>
</div>
"@
}

$courseBreadcrumbs = '<a href="../../index.html">Semesters</a><span>/</span><span class="current">' + (Escape-Html $courseCode) + '</span>'
$courseHubHtml = @"
<!DOCTYPE html>
<html lang="en">
<head>
$(Get-SiteHead "$courseCode`: $courseTitle - IUT Notes Archive" "../../")
</head>
<body data-site-root="../../">
$(Get-SiteHeader "../../" $courseBreadcrumbs)

  <!-- Content -->
  <main class="app-content">
    <div class="content-inner">
      <!-- Course Header -->
      <div style="margin-bottom: 2.25rem; padding-bottom: 1.25rem; border-bottom: 1px solid var(--border);">
        <h1 style="font-size: 1.85rem; font-weight: 700; color: var(--text-main); margin: 0;">
          $courseLabel
        </h1>
      </div>

      $notesSectionHtml

      <!-- Section: Additional Resources -->
      <section class="study-section" id="resources">
        <h2 class="study-section-title">Additional Resources</h2>
        <ul class="clean-list">
          $resourcesListHtml
        </ul>
      </section>

      <!-- Section: Assignments -->
      <section class="study-section" id="assignments">
        <h2 class="study-section-title">Assignments &amp; Solutions</h2>
        <div>
          $assignmentsListHtml
        </div>
      </section>

$(Get-SiteFooter)
    </div>
  </main>

  <script src="search-data.js"></script>
  <script src="../../assets/js/main.js"></script>
</body>
</html>
"@

Set-Content -Path (Join-Path $courseDir "index.html") -Value $courseHubHtml -Encoding UTF8
Write-Host "Course Hub generated at courses/$($course.id)/index.html" -ForegroundColor Green

}

# The portal searches every configured course. Records carry their own root-relative
# note paths so routing never depends on a hardcoded course or directory heuristic.
$assetsJsDir = Join-Path $docsDir 'assets/js'
[System.IO.Directory]::CreateDirectory($assetsJsDir) | Out-Null
$globalJson = ConvertTo-SearchJson @($globalSearchRecords)
Set-Content -LiteralPath (Join-Path $assetsJsDir 'search-data.js') -Value "window.COURSE_SEARCH_DATA = $globalJson;" -Encoding utf8

# --------------------------------------------------------------------------
# Generate Main Portal Landing Page (docs/index.html)
# --------------------------------------------------------------------------
Write-Host ">>> Generating Main Portal: docs/index.html..." -ForegroundColor Cyan

# Scan all semesters for portal listing
$semestersList = Get-ChildItem -Directory -Path $repoRoot -Filter "Semester *" | Sort-Object Name
$semesterSectionsHtml = ""

foreach ($sem in $semestersList) {
    $courseFolders = Get-ChildItem -Directory -Path $sem.FullName | Sort-Object Name
    $courseListHtml = ""
    
    foreach ($cf in $courseFolders) {
        $cName = $cf.Name
        if ($courseRoutes.ContainsKey($cf.FullName)) {
            $courseListHtml += @"
<li style="padding: 0.35rem 0; display: flex; justify-content: space-between; align-items: baseline;">
  <a href="$($courseRoutes[$cf.FullName])" style="font-weight: 600; color: var(--accent-cyan);">$(Escape-Html $cName)</a>
</li>
"@
        } else {
            $courseListHtml += @"
<li style="padding: 0.25rem 0; color: var(--text-muted); font-size: 0.88rem;">
  <span>$(Escape-Html $cName)</span>
</li>
"@
        }
    }
    
    $semesterSectionsHtml += @"
<div style="background: var(--bg-surface); border: 1px solid var(--border); border-radius: 12px; padding: 1.15rem 1.35rem; margin-bottom: 1.15rem; box-shadow: 0 2px 8px rgba(0,0,0,0.2);">
  <h3 style="font-size: 1rem; font-weight: 700; color: var(--text-main); margin-bottom: 0.6rem; padding-bottom: 0.35rem; border-bottom: 1px solid var(--border-subtle);">$(Escape-Html $sem.Name)</h3>
  <ul style="list-style: none;">
    $courseListHtml
  </ul>
</div>
"@
}

$generalDir = Join-Path $repoRoot 'General'
$generalResourcesHtml = ''
if (Test-Path -LiteralPath $generalDir -PathType Container) {
    $generalFiles = @(Get-ChildItem -LiteralPath $generalDir -Recurse -File | Where-Object { $_.Name -ne '.gitkeep' } | Sort-Object FullName)
    $generalEntries = @(Get-SiteResourceEntries $generalFiles $generalDir)
    $generalList = Get-SiteResourcesHtml $generalEntries './'
    if ($generalList) {
        $generalResourcesHtml = @"
      <section class="study-section" id="general-resources">
        <h2 class="study-section-title">General Resources</h2>
        <ul class="clean-list">$generalList</ul>
      </section>
"@
    }
}

$portalHtml = @"
<!DOCTYPE html>
<html lang="en">
<head>
$(Get-SiteHead "IUT Lecture Notes Archive" "./")
</head>
<body class="portal-page" data-site-root="./">
  <!-- Main Content -->
  <main class="app-content">
    <div class="content-inner">
      <!-- Google-Style Front & Center Hero -->
      <section class="home-hero">
        <div class="home-hero-brand">
          <h1 class="home-hero-title">IUT Notes <span class="accent">Archive</span></h1>
          <p class="home-hero-subtitle">
            Search across lecture notes, diagrams, code snippets, and study materials
          </p>
        </div>

        <div class="search-container hero-search">
          <div class="hero-search-wrapper">
            <span class="hero-search-icon" aria-hidden="true">
              <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round">
                <circle cx="11" cy="11" r="8"></circle>
                <line x1="21" y1="21" x2="16.65" y2="16.65"></line>
              </svg>
            </span>
            <input type="text" id="search-input" class="search-input hero-search-input" aria-label="Search lecture notes" placeholder="Search notes, topics, code snippets... (/ to focus)" autocomplete="off" autofocus>
            <kbd class="hero-search-kbd" title="Press / to search">/</kbd>
          </div>
          <div id="search-results-panel" class="search-results-panel hero-search-panel" role="listbox" style="display: none;"></div>
        </div>
      </section>

      <!-- Semesters Overview -->
      <section>
        <h2 class="study-section-title" style="margin-bottom: 1.25rem;">All Semesters</h2>
        <div class="semester-grid">
          $semesterSectionsHtml
        </div>
      </section>

$generalResourcesHtml

$(Get-SiteFooter)
    </div>
  </main>

  <script src="assets/js/search-data.js"></script>
  <script src="assets/js/main.js"></script>
</body>
</html>
"@

Set-Content -Path (Join-Path $docsDir "index.html") -Value $portalHtml -Encoding UTF8
Write-Host "Portal generated at docs/index.html" -ForegroundColor Green

# --------------------------------------------------------------------------
# Generate Root index.html for Seamless GitHub Pages Source Compatibility
# --------------------------------------------------------------------------
$redirectUrl = './' + [System.Uri]::EscapeDataString((Split-Path $outputRoot -Leaf)) + '/index.html'
$rootRedirectHtml = @"
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <meta http-equiv="refresh" content="0; url=$redirectUrl">
  <title>IUT Notes Archive</title>
  <script>window.location.replace("$redirectUrl");</script>
</head>
<body style="background: #16161f; color: #e4e6f0; font-family: sans-serif; display: flex; align-items: center; justify-content: center; height: 100vh; margin: 0;">
  <p>Redirecting to <a href="$redirectUrl" style="color: #b3a4de;">IUT Notes Archive</a>...</p>
</body>
</html>
"@
# Conversion is complete. Publish only generator-owned files and prune their obsolete versions.
Publish-GeneratedSite $docsDir $outputRoot -RootRedirectHtml $rootRedirectHtml
Write-Host "Root redirect generated at index.html" -ForegroundColor Green

Write-Host "=== All tasks completed successfully! ===" -ForegroundColor Cyan

} finally {
    $resolvedBuild = [System.IO.Path]::GetFullPath($buildRoot)
    $tempRoot = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath())
    if ([System.IO.Path]::GetDirectoryName($resolvedBuild) -eq $tempRoot.TrimEnd('\', '/') -and (Split-Path $resolvedBuild -Leaf) -match '^iut-build-[a-f0-9]{32}$') {
        Remove-Item -LiteralPath $resolvedBuild -Recurse -Force
    } else { throw "Refusing unsafe build cleanup: $resolvedBuild" }
}
