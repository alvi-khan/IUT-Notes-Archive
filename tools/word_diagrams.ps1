function New-WordDiagramDocument($picture, $zip) {
    $xml = Read-WordXmlPart $zip 'word/document.xml'
    $wordNs = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main'
    $body = $xml.SelectSingleNode('/*/*[local-name()="body"]')
    # Use the modern representation when present: the VML fallback can itself
    # contain reduced versions of equations. Word understands the whole pair.
    $representation = $picture.SelectSingleNode('ancestor::*[local-name()="AlternateContent"][1]')
    if (-not $representation) { $representation = $picture }
    $copy = $xml.ImportNode($representation, $true)
    if ($representation.LocalName -eq 'object') {
        # Render only the existing cached VML preview. Strip the OLE object
        # before Word opens this private copy, so no embedded server is used.
        $preview = $xml.CreateElement('w', 'pict', $wordNs)
        foreach ($child in @($copy.ChildNodes)) {
            if ($child.LocalName -ne 'OLEObject') { $null = $preview.AppendChild($child.CloneNode($true)) }
        }
        foreach ($shape in $preview.SelectNodes('.//*[local-name()="shape"]')) { $shape.RemoveAttribute('ole', 'urn:schemas-microsoft-com:office:office') }
        $copy = $preview
    }
    while ($body.FirstChild) { $null = $body.RemoveChild($body.FirstChild) }
    $paragraph = $xml.CreateElement('w', 'p', $wordNs)
    $run = $xml.CreateElement('w', 'r', $wordNs)
    $null = $run.AppendChild($copy)
    $null = $paragraph.AppendChild($run)
    $null = $body.AppendChild($paragraph)
    return $xml
}

function Write-WordDiagramPackage($zip, [xml]$document, [string]$path) {
    $outputZip = [IO.Compression.ZipFile]::Open($path, [IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($entry in $zip.Entries) {
            $destination = $outputZip.CreateEntry($entry.FullName).Open()
            try {
                if ($entry.FullName -eq 'word/document.xml') {
                    $bytes = [Text.Encoding]::UTF8.GetBytes($document.OuterXml)
                    $destination.Write($bytes, 0, $bytes.Length)
                } else {
                    $source = $entry.Open()
                    try { $source.CopyTo($destination) } finally { $source.Dispose() }
                }
            } finally { $destination.Dispose() }
        }
    } finally { $outputZip.Dispose() }
}

function Get-WordDiagramExport([string]$htmlPath, [string]$work) {
    $html = [IO.File]::ReadAllText($htmlPath)
    $images = @([regex]::Matches($html, '<img\b[^>]*\bsrc="([^"]+)"[^>]*>', 'IgnoreCase'))
    if ($images.Count -ne 1) { throw "Word diagram export must contain one complete image; found $($images.Count)." }
    $relative = [Uri]::UnescapeDataString([Net.WebUtility]::HtmlDecode($images[0].Groups[1].Value))
    $pngPath = [IO.Path]::GetFullPath((Join-Path $work $relative))
    $check = [IO.Path]::GetRelativePath($work, $pngPath)
    if ([IO.Path]::IsPathRooted($relative) -or $check -eq '..' -or $check -match '^\.\.[/\\]') { throw 'Word image export escapes its temporary directory.' }
    if ([IO.Path]::GetExtension($pngPath) -ine '.png' -or -not (Test-Path -LiteralPath $pngPath -PathType Leaf)) { throw 'Word did not export a usable PNG for the diagram.' }
    $displayWidth = [regex]::Match($images[0].Value, '\bwidth\s*=\s*["'']?(\d+)', 'IgnoreCase')
    return @{ Path = $pngPath; DisplayWidth = if ($displayWidth.Success) { [int]$displayWidth.Groups[1].Value } else { $null } }
}

# VML canvases, native shapes and charts can contain editable connectors, labels
# and equations rather than image media. Let Word render an isolated copy;
# flattening XML or publishing a nested picture would lose instructional content.
function Export-WordDiagram($picture, $zip, [string]$target) {
    if (-not $IsWindows) { throw 'Word diagrams require Microsoft Word on Windows to render faithfully.' }
    Add-Type -AssemblyName System.Drawing.Common
    $tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\', '/')
    $work = Join-Path $tempRoot ('iut-diagram-' + [guid]::NewGuid().ToString('N'))
    [IO.Directory]::CreateDirectory($work) | Out-Null
    $word = $null; $document = $null; $image = $null
    try {
        $xml = New-WordDiagramDocument $picture $zip
        $package = Join-Path $work 'diagram.docx'
        Write-WordDiagramPackage $zip $xml $package
        try { $word = New-Object -ComObject Word.Application }
        catch { throw "Word diagrams require Microsoft Word on Windows. $($_.Exception.Message)" }
        $word.Visible = $false
        $word.DisplayAlerts = 0
        $word.AutomationSecurity = 3 # Disable document macros in this private instance.
        $document = $word.Documents.Open($package, $false, $true, $false)
        # Word's own web exporter renders the complete canvas/text box. Rendering
        # a text Range as EMF clips labels on some floating shapes, so do not use
        # Range.EnhMetaFileBits or rebuild diagrams from their child objects.
        $document.WebOptions.AllowPNG = $true
        $document.WebOptions.PixelsPerInch = 192
        $htmlPath = Join-Path $work 'diagram.html'
        $document.SaveAs2($htmlPath, 10) # wdFormatFilteredHTML
        # SaveAs leaves Word holding the exported HTML open with a write lock.
        # Close the private document before reading either HTML or image files.
        $document.Close(0)
        $null = [Runtime.InteropServices.Marshal]::FinalReleaseComObject($document)
        $document = $null
        $export = Get-WordDiagramExport $htmlPath $work
        $pngPath = $export.Path
        $image = [Drawing.Image]::FromFile($pngPath)
        # Word may choose a raster resolution different from PixelsPerInch for
        # individual shapes. Use its HTML display width rather than guessing DPI.
        $size = @{ Width = $image.Width; Height = $image.Height; DisplayWidth = if ($export.DisplayWidth) { $export.DisplayWidth } else { $image.Width } }
        [IO.File]::Copy($pngPath, $target, $true)
        return $size
    } finally {
        if ($image) { $image.Dispose() }
        try {
            if ($document) { try { $document.Close(0) } finally { $null = [Runtime.InteropServices.Marshal]::FinalReleaseComObject($document) } }
        } finally {
            try {
                if ($word) { try { $word.Quit() } finally { $null = [Runtime.InteropServices.Marshal]::FinalReleaseComObject($word) } }
            } finally {
                $resolved = [IO.Path]::GetFullPath($work)
                if ((Split-Path $resolved -Parent) -ne $tempRoot -or (Split-Path $resolved -Leaf) -notmatch '^iut-diagram-[a-f0-9]{32}$') { throw 'Unsafe diagram cleanup path.' }
                Remove-Item -LiteralPath $resolved -Recurse -Force
            }
        }
    }
}

function Convert-WordDiagram($picture, $zip, [string]$relativeDir, [string]$diskDir) {
    $hash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($picture.OuterXml))).ToLowerInvariant()
    # Keep the established prefix even for charts: generated image URLs must not
    # change when internal helper names or responsibilities are refactored.
    $fileName = "legacy-$hash.png"
    $diskPath = Join-Path $diskDir $fileName
    $size = Export-WordDiagram $picture $zip $diskPath
    $alt = ($picture.SelectNodes('.//*[local-name()="t"]') | ForEach-Object InnerText) -join ' '
    if (-not $alt.Trim()) { $alt = 'Lecture diagram' }
    $displayWidth = [Math]::Min(560, $(if ($size.DisplayWidth) { $size.DisplayWidth } else { $size.Width }))
    return "<figure class=`"note-figure`"><img src=`"$(Escape-Html "$relativeDir/$fileName")`" alt=`"$(Escape-Html $alt)`" loading=`"lazy`" class=`"note-img`" width=`"$($size.Width)`" height=`"$($size.Height)`" style=`"width: min(100%, ${displayWidth}px); aspect-ratio: $($size.Width) / $($size.Height);`" /></figure>"
}
