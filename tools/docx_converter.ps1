<#
.SYNOPSIS
    Conversion helper functions for IUT Notes Archive. Safe to dot-source from any directory.
#>

Add-Type -AssemblyName System.IO.Compression.FileSystem
Add-Type -AssemblyName System.Web
. (Join-Path $PSScriptRoot 'word_package.ps1')
. (Join-Path $PSScriptRoot 'word_lists.ps1')
. (Join-Path $PSScriptRoot 'word_diagrams.ps1')
. (Join-Path $PSScriptRoot 'word_math.ps1')
. (Join-Path $PSScriptRoot 'word_code.ps1')
. (Join-Path $PSScriptRoot 'word_images.ps1')

function Get-DocxTitle([string]$sourcePath, [string]$fallbackTitle) {
    $zip = [System.IO.Compression.ZipFile]::OpenRead($sourcePath)
    try {
        $document = Read-WordXmlPart $zip 'word/document.xml'
        $ns = [System.Xml.XmlNamespaceManager]::new($document.NameTable)
        $ns.AddNamespace('w', 'http://schemas.openxmlformats.org/wordprocessingml/2006/main')
        $body = $document.SelectSingleNode('/w:document/w:body', $ns)
        $firstParagraph = Get-WordContentChildren $body | Where-Object LocalName -eq 'p' | Select-Object -First 1
        if ($firstParagraph) {
            $title = ($firstParagraph.SelectNodes('.//w:t', $ns) | ForEach-Object InnerText) -join ''
            # A pattern or listing is body content, not a document title.
            if ($title -match '[\p{L}\p{N}]' -and -not (Test-WordCodeParagraph $firstParagraph $ns)) { return $title.Trim() }
        }
        return $fallbackTitle
    } finally { $zip.Dispose() }
}

# Helper to create URL slug from text/filename
function Get-Slug([string]$name) {
    $clean = $name -replace '^[0-9]+\.\s*', '' -replace '\.[a-zA-Z0-9]+$', ''
    $slug = $clean.ToLower() -replace '[^a-z0-9]+', '-'
    $slug = $slug.Trim('-')
    if (-not $slug) { $slug = "section" }
    return $slug
}

# Helper to format file size
function Format-FileSize([long]$bytes) {
    if ($bytes -ge 1MB) {
        return "$([Math]::Round($bytes / 1MB, 1)) MB"
    } elseif ($bytes -ge 1KB) {
        return "$([Math]::Round($bytes / 1KB, 1)) KB"
    } else {
        return "$bytes B"
    }
}

# Helper to encode HTML
function Escape-Html([string]$text) {
    if (-not $text) { return "" }
    return [System.Net.WebUtility]::HtmlEncode($text)
}

# Search must follow visible text, not Word run boundaries. Word routinely splits
# a single word into several runs for spelling, editing history, or formatting.
function Get-HtmlText([string]$html) {
    $text = $html -replace '<br\s*/?>|</?(?:p|div|li|tr|td|th|h[1-6]|figure)\b[^>]*>', ' '
    $text = $text -replace '</span><span class="math-den">', '/'
    $text = $text -replace '</span><span class="math-stack-bottom">', ' '
    return ([System.Net.WebUtility]::HtmlDecode(($text -replace '<[^>]+>', '')) -replace '\s+', ' ').Trim()
}

# Paragraphs may contain inline text around block equations or figures. Splitting
# here keeps both order and valid HTML; wrapping the entire result in <p> does not.
function Format-ParagraphHtml([string]$html) {
    $result = ''
    foreach ($part in [regex]::Split($html, '(<figure\b[^>]*>[\s\S]*?</figure>|<div class="math-block">[\s\S]*?</div>)')) {
        if (-not $part.Trim()) { continue }
        if ($part -match '^<(?:figure|div)\b') { $result += $part }
        else { $result += "<p>$part</p>" }
    }
    return $result
}

function Test-WordFormatting($node) {
    if (-not $node) { return $false }
    # An omitted value means enabled; an explicit false overrides inherited style.
    return $node.GetAttribute('val', $node.NamespaceURI) -notin @('0', 'false', 'off', 'none', 'nil')
}

# Content controls are transparent containers at body, row, cell, and inline
# levels. Unwrap only their content, keeping source order and skipping metadata.
function Get-WordContentChildren($node) {
    if (-not $node) { return }
    foreach ($child in $node.ChildNodes) {
        if ($child.LocalName -eq 'sdt' -and $child.NamespaceURI -eq 'http://schemas.openxmlformats.org/wordprocessingml/2006/main') {
            Get-WordContentChildren ($child.SelectSingleNode('./*[local-name()="sdtContent"]'))
        } else { $child }
    }
}

function Assert-NoUnsupportedWordContent($node) {
    # Unknown wrappers carrying visible material must not silently lose it. This
    # check is namespace-independent so small fixtures need not register aliases.
    $visible = $node.SelectSingleNode('descendant-or-self::*[(namespace-uri()="http://schemas.openxmlformats.org/wordprocessingml/2006/main" and (local-name()="t" or local-name()="drawing" or local-name()="pict" or local-name()="object" or local-name()="sym" or local-name()="footnoteReference" or local-name()="endnoteReference")) or (namespace-uri()="http://schemas.openxmlformats.org/officeDocument/2006/math" and (local-name()="oMath" or local-name()="t"))]')
    if ($visible) { throw "Unsupported Word content '$($node.LocalName)'. Add a faithful converter before publishing this document." }
}

function Get-WordTableChildren($node, [string]$childName) {
    foreach ($child in (Get-WordContentChildren $node)) {
        if ($child.LocalName -eq $childName) { $child }
        else { Assert-NoUnsupportedWordContent $child }
    }
}

function Test-WordParagraphEmpty($node, $ns) {
    if ($node.InnerText.Trim()) { return $false }
    # Pictures and operator-only equations have no InnerText. They are content,
    # never a blank separator to skip while joining lists or code blocks.
    return $null -eq $node.SelectSingleNode('.//w:drawing | .//w:pict | .//w:object | .//w:sym | .//w:noBreakHyphen | .//w:softHyphen | .//m:oMath', $ns)
}

# Both prose and code must choose the same compatibility representation. Reading
# only direct w:t children drops fallback Unicode characters from code snippets.
function Get-CompatibilityBranch($node) {
    $branch = $node.SelectSingleNode('./*[local-name()="Fallback"]')
    if (-not $branch) { $branch = $node.SelectSingleNode('./*[local-name()="Choice"]') }
    return $branch
}

function Get-WordSymbolText($node) {
    $wordNs = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main'
    $font = $node.GetAttribute('font', $wordNs)
    $hex = $node.GetAttribute('char', $wordNs)
    $value = [Convert]::ToInt32($hex, 16)
    # Wingdings uses private-use values, not Unicode letters with the same low
    # byte. The archive uses only these left/right barb arrows. Normalize their
    # decorative shape to standard directional arrows so mobile devices need no
    # Wingdings font. Never guess mappings for other fonts/characters.
    # Glyph identities: Unicode L2/11-344, Wingdings IDs 1223 and 1224.
    if ($font -ieq 'Wingdings') {
        if ($value -in @(0xDF, 0xF0DF)) { return '←' }
        if ($value -in @(0xE0, 0xF0E0)) { return '→' }
    }
    throw "Unsupported Word symbol '$font`:$hex'. Add an explicit Unicode mapping before publishing."
}

# Render one run's content, selecting a single compatibility branch so Word's
# fallback characters are retained without duplicating the modern representation.
function Convert-RunContent($node, $ns, $rels, $noteImgRelDir, $zip, $noteImgDiskDir) {
    switch ($node.LocalName) {
        't' { return Escape-Html $node.InnerText }
        'br' { return '<br>' }
        'cr' { return '<br>' }
        'tab' { return '&nbsp;&nbsp;&nbsp;&nbsp;' }
        'noBreakHyphen' { return Escape-Html ([string][char]0x2011) }
        'softHyphen' { return Escape-Html ([string][char]0x00AD) }
        'sym' { return Escape-Html (Get-WordSymbolText $node) }
        'drawing' { return Convert-DrawingNode $node $ns $rels $noteImgRelDir $zip $noteImgDiskDir }
        'pict' { return Convert-WordDiagram $node $zip $noteImgRelDir $noteImgDiskDir }
        'object' {
            # OLE objects include a cached picture of their visible content. Use
            # that preview, never execute/activate the embedded application.
            $previews = @($node.SelectNodes('.//*[local-name()="imagedata"]/@*[local-name()="id"]'))
            if ($previews.Count -ne 1 -or -not $rels.ContainsKey($previews[0].Value)) { throw 'Embedded object has no unambiguous cached preview relationship.' }
            $target = Get-WordPartPath $rels[$previews[0].Value]
            if (-not $zip.GetEntry($target)) { throw "Missing embedded object preview '$target'." }
            return Convert-WordDiagram $node $zip $noteImgRelDir $noteImgDiskDir
        }
        'AlternateContent' {
            $branch = Get-CompatibilityBranch $node
            $html = ''
            if ($branch) {
                foreach ($child in $branch.ChildNodes) {
                    $html += Convert-RunContent $child $ns $rels $noteImgRelDir $zip $noteImgDiskDir
                }
            }
            return $html
        }
        'symEx' {
            $value = $node.GetAttribute('char', $node.NamespaceURI)
            if ($value) { return Escape-Html ([char]::ConvertFromUtf32([Convert]::ToInt32($value, 16))) }
        }
        default { Assert-NoUnsupportedWordContent $node }
    }
    return ''
}

# Keep run colours identical in prose and inline code. Semantic classes handle
# the archive palette; other explicit colours retain the existing inline style.
function Format-WordRunColor([string]$html, [string]$color) {
    switch ($color) {
        '66D9EE' { return "<span class=`"highlight-cyan`">$html</span>" }
        'F92772' { return "<span class=`"highlight-magenta`">$html</span>" }
        'E6DB74' { return "<span class=`"highlight-yellow`">$html</span>" }
        'A6E22E' { return "<span class=`"highlight-green`">$html</span>" }
    }
    if ($color -match '^[0-9a-f]{6}$' -and $color -ne 'FFFFFF') { return "<span style=`"color:#$color;`">$html</span>" }
    return $html
}

function Format-WordUnderline([string]$html, $underline) {
    if (-not (Test-WordFormatting $underline)) { return $html }
    if ($underline.GetAttribute('val', $underline.NamespaceURI) -eq 'double') {
        return '<u class="word-double">' + $html + '</u>'
    }
    return "<u>$html</u>"
}

function Format-WordTextToken($token) {
    $part = Format-WordRunColor $token.Text $token.ColorVal
    if ($token.IsBold) { $part = "<strong>$part</strong>" }
    if ($token.IsItalic) { $part = "<em>$part</em>" }
    if ($token.Underline) { $part = Format-WordUnderline $part $token.Underline }
    if ($token.IsStrike) { $part = "<s>$part</s>" }
    if ($token.VertAlign -eq 'superscript') { $part = "<sup>$part</sup>" }
    if ($token.VertAlign -eq 'subscript') { $part = "<sub>$part</sub>" }
    return $part
}

# Word positions paragraph indents and tab stops in twentieths of a point,
# relative to the text area's left edge. Resolve the paragraph style chain
# before applying direct formatting (including explicit zero indents).
function Get-WordLineGeometry($pNode, $ns, $zip) {
    $properties = [Collections.Generic.List[object]]::new()
    $properties.Add($pNode.SelectSingleNode('./w:pPr', $ns))
    if ($zip -and $zip.GetEntry('word/styles.xml')) {
        $styles = Read-WordXmlPart $zip 'word/styles.xml'
        $styleId = $pNode.SelectSingleNode('./w:pPr/w:pStyle/@w:val', $ns).Value
        if (-not $styleId) { $styleId = $styles.SelectSingleNode('//w:style[@w:type="paragraph" and @w:default="1"]/@w:styleId', $ns).Value }
        $seen = @{}
        while ($styleId -and -not $seen.ContainsKey($styleId)) {
            $seen[$styleId] = $true
            $style = $styles.SelectNodes('//w:style', $ns) | Where-Object { $_.GetAttribute('styleId', $ns.LookupNamespace('w')) -ceq $styleId } | Select-Object -First 1
            if (-not $style) { break }
            $properties.Add($style.SelectSingleNode('./w:pPr', $ns))
            $styleId = $style.SelectSingleNode('./w:basedOn/@w:val', $ns).Value
        }
        $properties.Add($styles.SelectSingleNode('//w:docDefaults/w:pPrDefault/w:pPr', $ns))
    }
    $left = 0; $first = 0; $tabs = @{}
    for ($i = $properties.Count - 1; $i -ge 0; $i--) {
        $pPr = $properties[$i]
        if (-not $pPr) { continue }
        $indent = $pPr.SelectSingleNode('./w:ind', $ns)
        if ($indent) {
            $start = $indent.SelectSingleNode('./@w:start', $ns)
            if (-not $start) { $start = $indent.SelectSingleNode('./@w:left', $ns) }
            if ($start) { $left = [int]$start.Value }
            $hanging = $indent.SelectSingleNode('./@w:hanging', $ns)
            $firstLine = $indent.SelectSingleNode('./@w:firstLine', $ns)
            if ($hanging) { $first = -[int]$hanging.Value }
            elseif ($firstLine) { $first = [int]$firstLine.Value }
        }
        foreach ($tab in $pPr.SelectNodes('./w:tabs/w:tab', $ns)) {
            $position = [int]$tab.GetAttribute('pos', $ns.LookupNamespace('w'))
            $type = $tab.GetAttribute('val', $ns.LookupNamespace('w'))
            if ($type -eq 'clear') { $tabs.Remove($position) }
            else { $tabs[$position] = $type }
        }
    }
    $defaultTab = 720
    if ($zip -and $zip.GetEntry('word/settings.xml')) {
        $settings = Read-WordXmlPart $zip 'word/settings.xml'
        $value = $settings.SelectSingleNode('//w:defaultTabStop/@w:val', $ns)
        if ($value -and [int]$value.Value -gt 0) { $defaultTab = [int]$value.Value }
    }
    return @{ Start = $left + $first; Tabs = $tabs; DefaultTab = $defaultTab }
}

function Convert-TwipsToPoints([int]$twips) {
    return ($twips / 20.0).ToString('0.##', [Globalization.CultureInfo]::InvariantCulture) + 'pt'
}

# Unshaded, single-line monospace paragraphs can be diagrams or sample output.
# Unlike source-code listings, their visual alignment comes from paragraph
# geometry, not just characters. Keep the Word tab columns as sized fields.
function Format-WordMonospaceLine($tokens, $pNode, $ns, $zip) {
    if ($pNode.LocalName -ne 'p' -or -not $tokens.Count -or
        @($tokens | Where-Object { $_.Type -ne 'text' -or -not $_.IsCode -or $_.Text -match '<br>' }).Count) { return }
    $style = $pNode.SelectSingleNode('./w:pPr/w:pStyle/@w:val', $ns).Value
    if ($style -like 'Heading*' -or $style -eq 'ListParagraph' -or $pNode.SelectSingleNode('./w:pPr/w:numPr', $ns)) { return }
    $hasTabs = @($tokens | Where-Object IsTab).Count -gt 0
    $geometry = Get-WordLineGeometry $pNode $ns $zip
    if (-not $hasTabs -and -not $geometry.Start) { return }
    # Other tab alignments require different layout semantics. Keep the existing
    # inline rendering for those rather than treating them as left stops.
    if ($hasTabs -and @($geometry.Tabs.Values | Where-Object { $_ -notin @('left', 'start') }).Count) { return }
    $stops = @($geometry.Tabs.Keys | Sort-Object)
    $position = $geometry.Start
    $fontSize = $pNode.SelectSingleNode('./w:r[w:t]/w:rPr/w:sz/@w:val', $ns)
    if (-not $fontSize) { $fontSize = $pNode.SelectSingleNode('./w:pPr/w:rPr/w:sz/@w:val', $ns) }
    # Monospace advance is approximately 0.6em; Word sizes are half-points.
    $characterWidth = if ($fontSize) { [int]$fontSize.Value * 6 } else { 144 }
    $fields = ''; $field = ''; $plain = ''
    foreach ($token in $tokens) {
        if ($token.IsTab) {
            # Estimate the occupied source width for choosing a stop; the browser
            # itself renders the field and can expand it for longer content.
            $cursor = $position + $plain.Length * $characterWidth
            $next = $stops | Where-Object { $_ -gt $cursor } | Select-Object -First 1
            if ($null -eq $next) { $next = ([Math]::Floor($cursor / $geometry.DefaultTab) + 1) * $geometry.DefaultTab }
            $width = Convert-TwipsToPoints ($next - $position)
            $fields += '<span class="word-tab-field" style="min-width:' + $width + '">' + $field + '<span class="word-tab-separator">&#9;</span></span>'
            $position = $next; $field = ''; $plain = ''
        } else {
            $field += Format-WordTextToken $token
            $plain += [Net.WebUtility]::HtmlDecode($token.Text)
        }
    }
    $start = Convert-TwipsToPoints $geometry.Start
    return '<code class="word-mono-line" style="margin-left:' + $start + '">' + $fields + $field + '</code>'
}

function Format-WordHyperlink($node, $ns, $rels, [string]$inner) {
    $id = $node.GetAttribute('id', $ns.LookupNamespace('r'))
    $anchor = $node.GetAttribute('anchor', $ns.LookupNamespace('w'))
    if ($id) {
        if (-not $rels.ContainsKey($id)) { throw "Missing hyperlink relationship '$id'." }
        $url = $rels[$id]
        if ($anchor -and -not $url.Contains('#')) { $url += '#' + [Uri]::EscapeDataString($anchor) }
        return '<a href="' + (Escape-Html $url) + '" target="_blank" rel="noopener" class="doc-link">' + $inner + '</a>'
    }
    if ($anchor) { return '<a href="#word-' + (Escape-Html $anchor) + '" class="doc-link">' + $inner + '</a>' }
    return $inner
}

# Helper to convert inline paragraph runs to HTML
function Convert-ParagraphRuns($pNode, $ns, $rels, $noteImgRelDir, $zip, $noteImgDiskDir) {
    # 1. Parse run objects into tokens
    $tokens = @()
    
    foreach ($child in (Get-WordContentChildren $pNode)) {
        $localName = $child.LocalName
        
        if ($localName -eq "r") {
            # Run
            $rPr = $child.SelectSingleNode("./w:rPr", $ns)
            $isBold = $false
            $isItalic = $false
            $underline = $null
            $isStrike = $false
            $colorVal = ""
            $isCode = $false
            $vertAlign = ""
            
            if ($rPr) {
                $bold = $rPr.SelectSingleNode('./w:b', $ns)
                $isBold = if ($bold) { Test-WordFormatting $bold } else { $rPr.rStyle.val -eq 'Strong' }
                $isItalic = Test-WordFormatting ($rPr.SelectSingleNode('./w:i', $ns))
                $underline = $rPr.SelectSingleNode('./w:u', $ns)
                $isStrike = Test-WordFormatting ($rPr.SelectSingleNode('./w:strike', $ns))
                
                $col = $rPr.SelectSingleNode("./w:color/@w:val", $ns)
                if ($col) { $colorVal = $col.Value }
                
                $rFonts = $rPr.SelectSingleNode("./w:rFonts/@w:ascii", $ns)
                if ($rFonts -and ($rFonts.Value -like "*Mono*" -or $rFonts.Value -like "*Consolas*" -or $rFonts.Value -like "*Courier*")) {
                    $isCode = $true
                }
                
                $va = $rPr.SelectSingleNode("./w:vertAlign/@w:val", $ns)
                if ($va) { $vertAlign = $va.Value }
            }
            
            # Keep text and drawings in source order, even when they share a run.
            foreach ($sub in $child.ChildNodes) {
                $runText = Convert-RunContent $sub $ns $rels $noteImgRelDir $zip $noteImgDiskDir
                if ($sub.LocalName -in @('drawing', 'pict') -or $runText -match '<figure\b') {
                    # Drawings are block content, never formatted text inside code/strong.
                    $tokens += [PSCustomObject]@{ Type = 'raw'; Html = $runText }
                } elseif ($runText) {
                    $tokens += [PSCustomObject]@{
                        Type = "text"
                        Text = $runText
                        IsBold = $isBold
                        IsItalic = $isItalic
                        Underline = $underline
                        IsStrike = $isStrike
                        ColorVal = $colorVal
                        IsCode = $isCode
                        IsTab = $sub.LocalName -eq 'tab'
                        VertAlign = $vertAlign
                    }
                }
            }
        } elseif ($localName -eq "drawing") {
            $imgHtml = Convert-DrawingNode $child $ns $rels $noteImgRelDir $zip $noteImgDiskDir
            $tokens += [PSCustomObject]@{
                Type = "raw"
                Html = $imgHtml
            }
        } elseif ($localName -eq "oMath" -or $localName -eq "oMathPara") {
            $mathHtml = Convert-MathNode $child $ns
            $tokens += [PSCustomObject]@{
                Type = "raw"
                Html = $mathHtml
            }
        } elseif ($localName -eq 'bookmarkStart') {
            # Only emit anchors for bookmarks used by in-document links.
            $name = $child.GetAttribute('name', $ns.LookupNamespace('w'))
            if ($name -and $name -notlike '_Toc*' -and $name -in $pNode.OwnerDocument.SelectNodes('//w:hyperlink/@w:anchor', $ns).Value) {
                $tokens += [pscustomobject]@{ Type = 'raw'; Html = '<span id="word-' + (Escape-Html $name) + '"></span>' }
            }
        } elseif ($localName -eq "hyperlink") {
            $linkInner = Convert-ParagraphRuns $child $ns $rels $noteImgRelDir $zip $noteImgDiskDir
            $linkHtml = Format-WordHyperlink $child $ns $rels $linkInner
            $tokens += [PSCustomObject]@{
                Type = "raw"
                Html = $linkHtml
            }
        } else {
            Assert-NoUnsupportedWordContent $child
        }
    }
    
    $line = Format-WordMonospaceLine $tokens $pNode $ns $zip
    if ($line) { return $line }

    # 2. Render tokens with contiguous code grouping
    $html = ""
    $i = 0
    while ($i -lt $tokens.Count) {
        $tok = $tokens[$i]
        
        if ($tok.Type -eq "raw") {
            $html += $tok.Html
            $i++
            continue
        }
        
        if ($tok.IsCode) {
            # Collect all contiguous code tokens
            $codeHtml = ""
            while ($i -lt $tokens.Count -and $tokens[$i].Type -eq "text" -and $tokens[$i].IsCode) {
                $cTok = $tokens[$i]
                # Monospace does not cancel mathematical notation or crossed-out
                # examples. Apply the same meaningful formatting as normal text.
                $part = Format-WordTextToken $cTok
                $codeHtml += $part
                $i++
            }
            $html += "<code>$codeHtml</code>"
        } else {
            $part = Format-WordTextToken $tok
            $html += $part
            $i++
        }
    }
    
    # Coalesce adjacent duplicate tags
    $html = $html -replace '</code><code>', ''
    $html = $html -replace '</strong><strong>', ''
    $html = $html -replace '</em><em>', ''
    
    return $html
}

# Helper to extract and convert drawing node
function Convert-DrawingNode($drawingNode, $ns, $rels, $noteImgRelDir, $zip, $noteImgDiskDir) {
    # Editable charts/shapes are not bitmap pictures. Looking for their first
    # nested blip either fails or publishes only part of the complete diagram.
    $native = $drawingNode.SelectSingleNode('.//*[(namespace-uri()="http://schemas.openxmlformats.org/drawingml/2006/chart" and local-name()="chart") or (namespace-uri()="http://schemas.microsoft.com/office/word/2010/wordprocessingShape" and local-name()="wsp") or (namespace-uri()="http://schemas.microsoft.com/office/word/2010/wordprocessingCanvas" and local-name()="wpc") or (namespace-uri()="http://schemas.microsoft.com/office/word/2010/wordprocessingGroup" and local-name()="wgp")]')
    if ($native) {
        $relationshipNs = $ns.LookupNamespace('r')
        $references = $drawingNode.SelectNodes('.//*[local-name()="chart"]/@*[local-name()="id"] | .//*[local-name()="blip" or local-name()="svgBlip"]/@*[local-name()="embed"]')
        foreach ($reference in $references) {
            if ($reference.NamespaceURI -ne $relationshipNs) { continue }
            if (-not $rels.ContainsKey($reference.Value)) { throw 'Native Word diagram has a missing embedded relationship.' }
            $target = Get-WordPartPath $rels[$reference.Value]
            if (-not $zip.GetEntry($target)) { throw "Missing native Word diagram part '$target'." }
        }
        return Convert-WordDiagram $drawingNode $zip $noteImgRelDir $noteImgDiskDir
    }
    # Check for SVG blip first
    $svgBlip = $drawingNode.SelectSingleNode(".//asvg:svgBlip/@r:embed", $ns)
    $pngBlip = $drawingNode.SelectSingleNode(".//a:blip/@r:embed", $ns)
    
    $chosenRelId = $null
    if ($svgBlip -and $rels.ContainsKey($svgBlip.Value)) {
        $chosenRelId = $svgBlip.Value
    } elseif ($pngBlip -and $rels.ContainsKey($pngBlip.Value)) {
        $chosenRelId = $pngBlip.Value
    }
    
    if (-not $chosenRelId) { throw 'Unsupported drawing or missing embedded image relationship.' }
    
    $zipEntryPath = Get-WordPartPath $rels[$chosenRelId]
    
    $fileName = [System.IO.Path]::GetFileName($zipEntryPath)
    $geometry = Get-WordImageGeometry $drawingNode
    if ($geometry.Changed) {
        $viewHash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($geometry.Signature))).ToLowerInvariant().Substring(0, 12)
        $fileName = [IO.Path]::GetFileNameWithoutExtension($fileName) + "-view-$viewHash.svg"
    }
    $diskFilePath = Join-Path $noteImgDiskDir $fileName
    $webImgPath = "$noteImgRelDir/$fileName"
    
    # Refresh from the source document on every build, including existing images.
    $entry = $zip.GetEntry($zipEntryPath)
    if (-not $entry) { throw "Missing drawing media '$zipEntryPath' (relationship '$chosenRelId')." }
    if ($entry) {
        if ($zipEntryPath.EndsWith('.svg', [StringComparison]::OrdinalIgnoreCase) -or $geometry.Changed) {
            if ($zipEntryPath.EndsWith('.svg', [StringComparison]::OrdinalIgnoreCase)) {
                $reader = [IO.StreamReader]::new($entry.Open())
                try { $svgContent = $reader.ReadToEnd() } finally { $reader.Dispose() }
            } else {
                # A transformed raster also gets a standalone cropped SVG viewport.
                Add-Type -AssemblyName System.Drawing.Common
                $stream = $entry.Open(); $memory = [IO.MemoryStream]::new()
                try { $stream.CopyTo($memory) } finally { $stream.Dispose() }
                $memory.Position = 0
                $bitmap = [Drawing.Image]::FromStream($memory)
                try {
                    $mime = switch ([IO.Path]::GetExtension($zipEntryPath).ToLowerInvariant()) { '.jpg' { 'image/jpeg' }; '.jpeg' { 'image/jpeg' }; '.gif' { 'image/gif' }; '.png' { 'image/png' }; default { throw 'Unsupported transformed raster image type.' } }
                    $data = [Convert]::ToBase64String($memory.ToArray())
                    $svgContent = "<svg xmlns=`"http://www.w3.org/2000/svg`" width=`"$($bitmap.Width)`" height=`"$($bitmap.Height)`" viewBox=`"0 0 $($bitmap.Width) $($bitmap.Height)`"><image width=`"$($bitmap.Width)`" height=`"$($bitmap.Height)`" href=`"data:$mime;base64,$data`"/></svg>"
                } finally { $bitmap.Dispose(); $memory.Dispose() }
            }
            $svgContent = Convert-WordImageSvg $svgContent $geometry
            # Keep the established page background in exported Word diagrams.
            $svgContent = $svgContent -replace '(?i)fill="#1D2025"', 'fill="#16161F"'
            $previousSvg = if (Test-Path -LiteralPath $diskFilePath) { Get-Content -LiteralPath $diskFilePath -Raw -Encoding UTF8 } else { '' }
            if ($previousSvg.Trim() -cne $svgContent.Trim()) {
                Set-Content -LiteralPath $diskFilePath -Value $svgContent -Encoding UTF8
            }
        } else {
            [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $diskFilePath, $true)
        }
    }
    
    # Get image dimensions / description if present
    $docPr = $drawingNode.SelectSingleNode(".//wp:docPr", $ns)
    $title = ""
    $descr = ""
    if ($docPr) {
        $title = $docPr.GetAttribute("name")
        $descr = $docPr.GetAttribute("descr")
    }
    $alt = if ($descr) { $descr } elseif ($title) { $title } else { "Lecture diagram" }
    
    # Get original display size from Word extent (1 px = 9525 EMUs)
    $extentNode = $drawingNode.SelectSingleNode(".//wp:extent", $ns)
    $styleAttr = ""
    $sizeAttr = ""
    if ($extentNode) {
        $cx = [int64]$extentNode.GetAttribute("cx")
        $cy = [int64]$extentNode.GetAttribute("cy")
        $wPx = [Math]::Round($cx / 9525)
        $hPx = [Math]::Round($cy / 9525)
        if ($geometry.Changed -and $geometry.Angle -ne 0) {
            $radians = $geometry.Angle * [Math]::PI / 180
            $unrotatedWidth = $wPx
            $wPx = [Math]::Round([Math]::Abs($unrotatedWidth * [Math]::Cos($radians)) + [Math]::Abs($hPx * [Math]::Sin($radians)))
            $hPx = [Math]::Round([Math]::Abs($unrotatedWidth * [Math]::Sin($radians)) + [Math]::Abs($hPx * [Math]::Cos($radians)))
        }
        if ($wPx -gt 0 -and $hPx -gt 0) {
            # Cap at 560px for optimal study reading measure, scale down to 100% on mobile
            $displayW = [Math]::Min(560, $wPx)
            # Explicit width and aspect ratio reserve the same box before and
            # after lazy loading, keeping anchor destinations in place.
            $sizeAttr = " width=`"$wPx`" height=`"$hPx`""
            $styleAttr = " style=`"width: min(100%, ${displayW}px); aspect-ratio: $wPx / $hPx;`""
        }
    }
    
    $altEscaped = Escape-Html $alt
    return "<figure class=`"note-figure`"><img src=`"$webImgPath`" alt=`"$altEscaped`" loading=`"lazy`" class=`"note-img`"$sizeAttr$styleAttr /></figure>"
}

function Get-WordCellAttributes($cell, $ns) {
    $fill = $cell.SelectSingleNode('./w:tcPr/w:shd/@w:fill', $ns).Value
    $classes = @()
    $style = ''
    if ($fill -match '^[0-9a-f]{6}$') {
        # Some diagrams encode state solely through the fill of empty cells.
        $style = ' style="background-color:#' + $fill + ';"'
        $rgb = [Convert]::FromHexString($fill)
        $brightness = 0.299 * $rgb[0] + 0.587 * $rgb[1] + 0.114 * $rgb[2]
        if ($brightness -ge 106) { $classes += 'word-light-cell' }
    }
    if (Test-WordFormatting ($cell.SelectSingleNode('./w:tcPr/w:tcBorders/w:tl2br', $ns))) {
        $classes += 'word-diagonal'
    }
    if ($classes.Count) { $style += ' class="' + ($classes -join ' ') + '"' }
    return $style
}

# Helper to convert table XML (<w:tbl>) to HTML
function Convert-TableNode($tblNode, $ns, $rels, $noteImgRelDir, $zip, $noteImgDiskDir, $numbering) {
    if (-not $numbering -and $zip) { $numbering = Read-WordNumbering $zip }
    $rows = @(Get-WordTableChildren $tblNode 'tr')
    if ($rows.Count -eq 0) { return "" }

    # Build the logical grid first, so vertical continuations extend the origin
    # cell instead of introducing extra HTML cells and shifting later columns.
    $htmlRows = [System.Collections.Generic.List[object]]::new()
    $previousMerges = @{}
    foreach ($row in $rows) {
        $cells = [System.Collections.Generic.List[object]]::new()
        $currentMerges = @{}
        $before = $row.SelectSingleNode('./w:trPr/w:gridBefore/@w:val', $ns)
        $column = if ($before) { [int]$before.Value } else { 0 }
        if ($column -gt 0) {
            $cells.Add([PSCustomObject]@{ Span = $column; Rows = 1; Html = '' })
        }
        foreach ($cell in (Get-WordTableChildren $row 'tc')) {
            $spanNode = $cell.SelectSingleNode('./w:tcPr/w:gridSpan/@w:val', $ns)
            $span = if ($spanNode) { [Math]::Max(1, [int]$spanNode.Value) } else { 1 }
            $merge = $cell.SelectSingleNode('./w:tcPr/w:vMerge', $ns)
            $content = ''
            $cellLists = [Collections.Generic.List[object]]::new()
            # A cell can interleave paragraphs and nested tables; selecting only
            # ./w:p discards the nested data and changes its reading order.
            $children = @(Get-WordContentChildren $cell)
            for ($i = 0; $i -lt $children.Count; $i++) {
                $child = $children[$i]
                if (Test-WordCodeParagraph $child $ns) {
                    $content += Close-WordLists $cellLists
                    $records = [Collections.Generic.List[object]]::new()
                    while ($i -lt $children.Count) {
                        $paragraph = $children[$i]
                        if (Test-WordCodeParagraph $paragraph $ns) {
                            $records.Add((Get-WordCodeRecord $paragraph $ns $rels))
                        } elseif ($paragraph.LocalName -eq 'p' -and $i + 1 -lt $children.Count -and
                            (Test-WordParagraphEmpty $paragraph $ns) -and (Test-WordCodeParagraph $children[$i + 1] $ns)) {
                            $records.Add([pscustomobject]@{ Text = Get-CodeBlockText $paragraph $ns; Marker = '' })
                        } else { break }
                        $i++
                    }
                    $i--
                    $content += Convert-CodeParagraphsToHtml @($records.ToArray())
                    continue
                }
                if ($child.LocalName -eq 'p') {
                    $converted = Convert-ParagraphRuns $child $ns $rels $noteImgRelDir $zip $noteImgDiskDir
                    $item = Get-WordListItem $child $ns $numbering
                    if ($item -and $converted.Trim()) {
                        $content += Add-WordListItem $cellLists $numbering $item $converted
                    } elseif ($converted.Trim()) {
                        $content += Close-WordLists $cellLists
                        $content += Format-ParagraphHtml $converted
                    }
                } elseif ($child.LocalName -eq 'tbl') {
                    $content += Close-WordLists $cellLists
                    $content += Convert-TableNode $child $ns $rels $noteImgRelDir $zip $noteImgDiskDir $numbering
                } else { Assert-NoUnsupportedWordContent $child }
            }
            $content += Close-WordLists $cellLists
            if ($merge -and $merge.GetAttribute('val', $ns.LookupNamespace('w')) -ne 'restart' -and
                $previousMerges.ContainsKey($column) -and $previousMerges[$column].Span -eq $span) {
                $origin = $previousMerges[$column]
                $origin.Rows++
                $origin.Html += $content
                $currentMerges[$column] = $origin
            } else {
                $model = [PSCustomObject]@{ Span = $span; Rows = 1; Html = $content; Attributes = Get-WordCellAttributes $cell $ns }
                $cells.Add($model)
                if ($merge) { $currentMerges[$column] = $model }
            }
            $column += $span
        }
        $after = $row.SelectSingleNode('./w:trPr/w:gridAfter/@w:val', $ns)
        if ($after -and [int]$after.Value -gt 0) {
            $cells.Add([PSCustomObject]@{ Span = [int]$after.Value; Rows = 1; Html = '' })
        }
        $htmlRows.Add($cells)
        $previousMerges = $currentMerges
    }

    # A rowspan cannot cross the thead/tbody boundary. Keep such a table in one
    # row group while retaining th cells for its first row.
    $separateHeader = @($htmlRows[0] | Where-Object { $_.Rows -gt 1 }).Count -eq 0
    $tableHtml = '<div class="table-wrapper"><table class="note-table">'
    if ($separateHeader) { $tableHtml += '<thead>' } else { $tableHtml += '<tbody>' }
    for ($rowIndex = 0; $rowIndex -lt $htmlRows.Count; $rowIndex++) {
        if ($separateHeader -and $rowIndex -eq 1) { $tableHtml += '</thead><tbody>' }
        $tableHtml += '<tr>'
        $tag = if ($rowIndex -eq 0) { 'th' } else { 'td' }
        foreach ($cell in $htmlRows[$rowIndex]) {
            $attributes = [string]$cell.Attributes
            if ($cell.Span -gt 1) { $attributes += " colspan=`"$($cell.Span)`"" }
            if ($cell.Rows -gt 1) { $attributes += " rowspan=`"$($cell.Rows)`"" }
            $tableHtml += "<$tag$attributes>$($cell.Html)</$tag>"
        }
        $tableHtml += '</tr>'
    }
    if ($separateHeader -and $htmlRows.Count -eq 1) { $tableHtml += '</thead>' }
    else { $tableHtml += '</tbody>' }
    return $tableHtml + '</table></div>'
}
