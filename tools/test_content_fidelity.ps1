param([string]$CourseId)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'docx_converter.ps1')
$repo = Split-Path $PSScriptRoot -Parent
$config = Get-Content (Join-Path $PSScriptRoot 'site.config.json') -Raw | ConvertFrom-Json
function Assert($condition, [string]$message) { if (-not $condition) { throw $message } }

# Independent literal alphabets verify all historical Unicode holes, not merely
# that the output agrees with another invocation of the production converter.
$latin = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz'
foreach ($example in @(
    @('script', $false, '𝒜ℬ𝒞𝒟ℰℱ𝒢ℋℐ𝒥𝒦ℒℳ𝒩𝒪𝒫𝒬ℛ𝒮𝒯𝒰𝒱𝒲𝒳𝒴𝒵𝒶𝒷𝒸𝒹ℯ𝒻ℊ𝒽𝒾𝒿𝓀𝓁𝓂𝓃ℴ𝓅𝓆𝓇𝓈𝓉𝓊𝓋𝓌𝓍𝓎𝓏'),
    @('script', $true, '𝓐𝓑𝓒𝓓𝓔𝓕𝓖𝓗𝓘𝓙𝓚𝓛𝓜𝓝𝓞𝓟𝓠𝓡𝓢𝓣𝓤𝓥𝓦𝓧𝓨𝓩𝓪𝓫𝓬𝓭𝓮𝓯𝓰𝓱𝓲𝓳𝓴𝓵𝓶𝓷𝓸𝓹𝓺𝓻𝓼𝓽𝓾𝓿𝔀𝔁𝔂𝔃'),
    @('fraktur', $false, '𝔄𝔅ℭ𝔇𝔈𝔉𝔊ℌℑ𝔍𝔎𝔏𝔐𝔑𝔒𝔓𝔔ℜ𝔖𝔗𝔘𝔙𝔚𝔛𝔜ℨ𝔞𝔟𝔠𝔡𝔢𝔣𝔤𝔥𝔦𝔧𝔨𝔩𝔪𝔫𝔬𝔭𝔮𝔯𝔰𝔱𝔲𝔳𝔴𝔵𝔶𝔷'),
    @('double-struck', $false, '𝔸𝔹ℂ𝔻𝔼𝔽𝔾ℍ𝕀𝕁𝕂𝕃𝕄ℕ𝕆ℙℚℝ𝕊𝕋𝕌𝕍𝕎𝕏𝕐ℤ𝕒𝕓𝕔𝕕𝕖𝕗𝕘𝕙𝕚𝕛𝕜𝕝𝕞𝕟𝕠𝕡𝕢𝕣𝕤𝕥𝕦𝕧𝕨𝕩𝕪𝕫')
)) {
    Assert ((Convert-MathAlphabet $latin $example[0] $example[1]) -ceq $example[2]) "Incorrect $($example[0]) alphabet mapping."
}
$g = @{ Changed = $true; Crop = @{ l = .1; t = .2; r = .3; b = .1 }; Angle = 0; FlipH = $false; FlipV = $false }
[xml]$cropped = Convert-WordImageSvg '<svg xmlns="http://www.w3.org/2000/svg" width="400" height="200" viewBox="10 20 400 200"><rect width="400" height="200"/></svg>' $g
Assert ($cropped.svg.viewBox -ceq '50 60 240 140' -and $cropped.svg.width -eq '240' -and $cropped.svg.height -eq '140' -and $cropped.svg.overflow -eq 'hidden') 'A standalone SVG did not contain its own crop.'
$g.Angle = 90; $g.FlipH = $true
[xml]$turned = Convert-WordImageSvg '<svg xmlns="http://www.w3.org/2000/svg" width="400" height="200"><rect width="400" height="200"/></svg>' $g
Assert ($turned.svg.width -eq '140' -and $turned.svg.height -eq '240' -and $turned.svg.g.transform.Contains('rotate(90) scale(-1 1)')) 'SVG crop/orientation composition changed.'
[xml]$codeFixture = '<w:p xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:m="http://schemas.openxmlformats.org/officeDocument/2006/math"><w:pPr><w:shd w:fill="24292E"/></w:pPr><w:r><w:rPr><w:rFonts w:ascii="Consolas"/></w:rPr><w:t xml:space="preserve">    split x</w:t></w:r><w:r><w:rPr><w:vertAlign w:val="subscript"/></w:rPr><w:t>i</w:t></w:r><w:r><w:br/><w:tab/><w:t>return</w:t></w:r></w:p>'
$fixtureNs = [Xml.XmlNamespaceManager]::new($codeFixture.NameTable)
$fixtureNs.AddNamespace('w', 'http://schemas.openxmlformats.org/wordprocessingml/2006/main'); $fixtureNs.AddNamespace('m', 'http://schemas.openxmlformats.org/officeDocument/2006/math')
Assert (Test-WordCodeParagraph $codeFixture.DocumentElement $fixtureNs) 'A different editor background lost its code listing.'
Assert (Test-WordAnnotatedCode $codeFixture.DocumentElement $fixtureNs) 'Typed code subscripts were not recognized as annotations.'
Assert ((Get-AnnotatedCodeHtml $codeFixture.DocumentElement $fixtureNs) -ceq "    split x<sub>i</sub>`n&#9;return") 'Code indentation, tabs, line breaks or typed subscripts changed.'
$codeFixture.DocumentElement.SelectSingleNode('./w:pPr/w:shd', $fixtureNs).SetAttribute('fill', $fixtureNs.LookupNamespace('w'), 'FFFFFF') | Out-Null
Assert (-not (Test-WordCodeParagraph $codeFixture.DocumentElement $fixtureNs)) 'Unshaded inline monospace was incorrectly promoted to a code listing.'

function Read-ArticleXml([string]$content) {
    # HTML parsers normalize CRLF/CR to LF before constructing the DOM. Match
    # that behavior so a Windows checkout does not look like changed code text.
    $content = $content -replace "`r`n?", "`n"
    $content = $content -replace '<br\s*>', '<br/>'
    $content = [regex]::Replace($content, '&([A-Za-z][A-Za-z0-9]+);', { param($match)
        $decoded = [Net.WebUtility]::HtmlDecode($match.Value)
        return (($decoded.EnumerateRunes() | ForEach-Object { '&#' + $_.Value + ';' }) -join '')
    })
    $xml = [Xml.XmlDocument]::new(); $xml.PreserveWhitespace = $true
    $xml.LoadXml('<root>' + $content + '</root>')
    return ,$xml
}
function Normalize-Prose([string]$text) { return ($text -replace '\s+', ' ').Trim() }
function Visible-Source($node, [bool]$code = $false) {
    if ($node.LocalName -like '*Pr') { return '' }
    if ($node.LocalName -eq 'AlternateContent') {
        $branch = $node.SelectSingleNode('./*[local-name()="Fallback"]')
        if (-not $branch) { $branch = $node.SelectSingleNode('./*[local-name()="Choice"]') }
        return Join-SourceChildren $branch $code
    }
    if ($node.NamespaceURI -eq $script:w) {
        switch ($node.LocalName) {
            'tc' { return ' ' + (Visible-SourceSequence @(Get-WordContentChildren $node)) + ' ' }
            'p' {
                if ($node.SelectSingleNode('./w:pPr/w:pStyle/@w:val', $script:ns).Value -like 'TOC*') { return '' }
                return ' ' + (Join-SourceChildren $node $code) + ' '
            }
            't' { return $node.InnerText }
            'tab' { if ($code) { return "`t" }; return ' ' }
            { $_ -in @('br', 'cr') } { if ($code) { return "`n" }; return ' ' }
            'noBreakHyphen' { return [string][char]0x2011 }
            'softHyphen' { return [string][char]0xAD }
            'sym' { if ($node.GetAttribute('char', $script:w) -match 'DF$') { return '←' }; return '→' }
            { $_ -in @('drawing', 'pict', 'object') } {
                $script:sourceImages.Add($node)
                return " §IMAGE$($script:sourceImages.Count)§ "
            }
            'r' {
                $inner = Join-SourceChildren $node $code
                if (-not $code -or $script:richCode) {
                    $va = $node.SelectSingleNode('./w:rPr/w:vertAlign/@w:val', $script:ns).Value
                    if ($va -in @('subscript', 'superscript')) { $tag = if ($va -eq 'subscript') { 'sub' } else { 'sup' }; $inner = "[$tag]$inner[/$tag]" }
                    if (Test-WordFormatting ($node.SelectSingleNode('./w:rPr/w:strike', $script:ns))) { $inner = "[s]$inner[/s]" }
                }
                return $inner
            }
        }
    }
    if ($node.NamespaceURI -eq $script:m -and $node.LocalName -eq 'oMath') {
        $script:sourceEquations.Add($node)
        return " §MATH$($script:sourceEquations.Count)§ "
    }
    if ($node.LocalName -eq 'symEx') { return [char]::ConvertFromUtf32([Convert]::ToInt32($node.GetAttribute('char', $node.NamespaceURI), 16)) }
    return Join-SourceChildren $node $code
}
function Join-SourceChildren($node, [bool]$code) {
    $builder = [Text.StringBuilder]::new()
    foreach ($child in (Get-WordContentChildren $node)) { $null = $builder.Append((Visible-Source $child $code)) }
    return $builder.ToString()
}

# Traverse block containers recursively so table listings receive the same exact
# whitespace comparison as top-level listings. Source text is read independently.
function Visible-SourceSequence([object[]]$elements, [string]$duplicateTitle = '') {
    $expected = [Text.StringBuilder]::new()
    for ($i = 0; $i -lt $elements.Count; $i++) {
        $node = $elements[$i]
        if (Test-WordCodeParagraph $node $script:ns) {
            $records = [Collections.Generic.List[object]]::new()
            while ($i -lt $elements.Count) {
                $p = $elements[$i]
                if (Test-WordCodeParagraph $p $script:ns) {
                    $script:richCode = Test-WordAnnotatedCode $p $script:ns
                    $text = Join-SourceChildren $p $true
                    $records.Add(@{ Text = $text; Marker = Get-CodeLanguageMarker $p $script:ns $text })
                } elseif ($p.LocalName -eq 'p' -and $i + 1 -lt $elements.Count -and
                    (Test-WordParagraphEmpty $p $script:ns) -and (Test-WordCodeParagraph $elements[$i + 1] $script:ns)) {
                    $records.Add(@{ Text = (Join-SourceChildren $p $true); Marker = '' })
                } else { break }
                $i++
            }
            $i--
            $label = ''
            if ($records.Count -gt 1 -and $records[-1].Marker) { $label = $records[-1].Marker; $records.RemoveAt($records.Count - 1) }
            $text = (($records | ForEach-Object { $_.Text }) -join "`n").Trim("`r", "`n")
            if ($text.Trim()) {
                $script:sourceCode.Add($text); $script:sourceLabels.Add($label)
                $null = $expected.Append(" §CODE$($script:sourceCode.Count)§ ")
            }
        } else {
            $pTitle = ($node.SelectNodes('.//w:t', $script:ns) | ForEach-Object InnerText) -join ''
            if ($duplicateTitle -and $i -eq 0 -and $node.LocalName -eq 'p' -and $pTitle.Trim() -ceq $duplicateTitle -and
                $node.SelectSingleNode('./w:pPr/w:pStyle/@w:val', $script:ns).Value -notlike 'Heading*') { continue }
            $null = $expected.Append((Visible-Source $node))
        }
    }
    return $expected.ToString()
}
function Visible-Html($node, [bool]$code = $false) {
    if ($node.NodeType -in @([Xml.XmlNodeType]::Text, [Xml.XmlNodeType]::Whitespace, [Xml.XmlNodeType]::SignificantWhitespace)) { return $node.Value }
    if ($node.NodeType -ne [Xml.XmlNodeType]::Element) { return '' }
    $classes = $node.GetAttribute('class') -split ' '
    if ('heading-anchor' -in $classes -or 'code-header' -in $classes -or 'word-number' -in $classes) { return '' }
    if ('math-inline' -in $classes) { $script:htmlEquations.Add($node); return " §MATH$($script:htmlEquations.Count)§ " }
    if ($node.LocalName -eq 'img') { $script:htmlImages.Add($node); return " §IMAGE$($script:htmlImages.Count)§ " }
    if ($node.LocalName -eq 'pre') {
        $body = Join-HtmlChildren $node $true
        $script:htmlCode.Add($body)
        return " §CODE$($script:htmlCode.Count)§ "
    }
    if ($node.LocalName -eq 'br') { if ($code) { return "`n" }; return ' ' }
    $inner = Join-HtmlChildren $node $code
    if ($node.LocalName -in @('sub', 'sup', 's')) { return "[$($node.LocalName)]$inner[/$($node.LocalName)]" }
    if ($node.LocalName -in @('p', 'li', 'td', 'th', 'tr', 'h2', 'h3', 'h4', 'figure', 'div')) { return " $inner " }
    return $inner
}
function Join-HtmlChildren($node, [bool]$code) {
    $builder = [Text.StringBuilder]::new()
    foreach ($child in $node.ChildNodes) { $null = $builder.Append((Visible-Html $child $code)) }
    return $builder.ToString()
}
function Canonical-Math([string]$html) {
    $xml = Read-ArticleXml $html
    return $xml.root.FirstChild.OuterXml
}
function Describe-Difference([string]$expected, [string]$actual) {
    $i = 0; while ($i -lt [Math]::Min($expected.Length, $actual.Length) -and $expected[$i] -ceq $actual[$i]) { $i++ }
    $start = [Math]::Min([Math]::Max(0, $i - 60), [Math]::Min($expected.Length, $actual.Length))
    return "offset $i source=<$($expected.Substring($start, [Math]::Min(180, $expected.Length - $start)))> HTML=<$($actual.Substring($start, [Math]::Min(180, [Math]::Max(0, $actual.Length - $start))))>"
}

function Test-ImageParity($sourceNode, $htmlNode, $zip, $relationships, [string]$page) {
    $path = [IO.Path]::GetFullPath((Join-Path (Split-Path $page) $htmlNode.GetAttribute('src')))
    Assert (Test-Path -LiteralPath $path -PathType Leaf) "Missing image $path"
    $native = $sourceNode.LocalName -in @('pict', 'object') -or $null -ne $sourceNode.SelectSingleNode('.//*[local-name()="chart" or local-name()="wsp" or local-name()="wpc" or local-name()="wgp"]')
    if ($native) {
        Assert ([IO.Path]::GetFileName($path).StartsWith('legacy-')) "Native diagram was replaced by partial media: $page"
        return
    }
    $reference = $sourceNode.SelectSingleNode('.//*[local-name()="svgBlip"]/@*[local-name()="embed"]')
    if (-not $reference) { $reference = $sourceNode.SelectSingleNode('.//*[local-name()="blip"]/@*[local-name()="embed"]') }
    Assert ($reference -and $relationships.ContainsKey($reference.Value)) "Missing source image relationship: $page"
    $part = Get-WordPartPath $relationships[$reference.Value]
    $entry = $zip.GetEntry($part)
    Assert ($null -ne $entry) "Missing source media: $part"
    $memory = [IO.MemoryStream]::new(); $stream = $entry.Open()
    try { $stream.CopyTo($memory) } finally { $stream.Dispose() }
    try {
        $sourceBytes = $memory.ToArray()
        if ([IO.Path]::GetExtension($path) -ine '.svg') {
            Assert ([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($sourceBytes)) -ceq (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash) "Image bytes differ: $page $part"
            return
        }
        $saved = [Xml.XmlDocument]::new(); $saved.PreserveWhitespace = $true; $saved.Load($path)
        $picture = $sourceNode.SelectSingleNode('.//*[local-name()="pic"]')
        $crop = if ($picture) { $picture.SelectSingleNode('./*[local-name()="blipFill"]/*[local-name()="srcRect"]') } else { $null }
        $xfrm = if ($picture) { $picture.SelectSingleNode('./*[local-name()="spPr"]/*[local-name()="xfrm"]') } else { $null }
        $angle = if ($xfrm -and $xfrm.HasAttribute('rot')) { [double]$xfrm.GetAttribute('rot') / 60000 } else { 0 }
        $flipH = $xfrm -and $xfrm.GetAttribute('flipH') -in @('1', 'true', 'on')
        $flipV = $xfrm -and $xfrm.GetAttribute('flipV') -in @('1', 'true', 'on')
        $oriented = $angle -ne 0 -or $flipH -or $flipV
        $viewport = if ($oriented) { $saved.SelectSingleNode('/*/*[local-name()="g"]/*[local-name()="svg"]') } else { $saved.DocumentElement }
        Assert ($null -ne $viewport) "Orientation is absent from standalone SVG: $path"
        if ($part.EndsWith('.svg', [StringComparison]::OrdinalIgnoreCase)) {
            $original = [Xml.XmlDocument]::new(); $original.PreserveWhitespace = $true
            $original.LoadXml(([Text.Encoding]::UTF8.GetString($sourceBytes) -replace '(?i)fill="#1D2025"', 'fill="#16161F"'))
            Assert ($original.DocumentElement.InnerXml -ceq $viewport.InnerXml) "SVG drawing content changed: $path"
            $root = $original.DocumentElement
            $box = if ($root.HasAttribute('viewBox')) { @($root.GetAttribute('viewBox') -split '[,\s]+' | ForEach-Object { [double]::Parse($_, [Globalization.CultureInfo]::InvariantCulture) }) } else { @(0, 0, [double]($root.GetAttribute('width') -replace 'px$', ''), [double]($root.GetAttribute('height') -replace 'px$', '')) }
        } else {
            $image = $viewport.SelectSingleNode('./*[local-name()="image"]')
            Assert ($null -ne $image) "Transformed bitmap absent from SVG: $path"
            $data = $image.GetAttribute('href').Split(',')[1]
            Assert ([Convert]::ToBase64String($sourceBytes) -ceq $data) "Transformed bitmap bytes differ: $path"
            $box = @(0, 0, [double]$image.GetAttribute('width'), [double]$image.GetAttribute('height'))
        }
        $sides = @{}
        foreach ($side in @('l', 't', 'r', 'b')) { $sides[$side] = if ($crop -and $crop.HasAttribute($side)) { [double]$crop.GetAttribute($side) / 100000 } else { 0 } }
        $expectedBox = @($box[0] + $box[2] * $sides.l; $box[1] + $box[3] * $sides.t; $box[2] * (1 - $sides.l - $sides.r); $box[3] * (1 - $sides.t - $sides.b))
        $actualBox = @($viewport.GetAttribute('viewBox') -split '[,\s]+' | ForEach-Object { [double]::Parse($_, [Globalization.CultureInfo]::InvariantCulture) })
        Assert ($actualBox.Count -eq 4) "SVG viewport is absent: $path"
        for ($j = 0; $j -lt 4; $j++) { Assert ([Math]::Abs($expectedBox[$j] - $actualBox[$j]) -lt 0.000001) "Saved SVG crop differs from Word: $path" }
        if ($oriented -or @($sides.Values | Where-Object { $_ -ne 0 }).Count) {
            Assert ($viewport.GetAttribute('overflow') -eq 'hidden') "Standalone SVG does not clip its crop: $path"
            $script:crops++
        }
        if ($oriented) {
            $transform = $saved.DocumentElement.FirstChild.GetAttribute('transform')
            $sx = if ($flipH) { -1 } else { 1 }; $sy = if ($flipV) { -1 } else { 1 }
            Assert ($transform.Contains("rotate($angle) scale($sx $sy)")) "Saved SVG orientation differs from Word: $path"
        }
    } finally { $memory.Dispose() }
}

$w = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main'
$m = 'http://schemas.openxmlformats.org/officeDocument/2006/math'
$failures = [Collections.Generic.List[string]]::new()
$documents = 0; $equations = 0; $images = 0; $blocks = 0; $crops = 0
foreach ($course in $config.courses | Where-Object { -not $CourseId -or $_.id -eq $CourseId }) {
    $directory = Join-Path $repo "docs/courses/$($course.id)"
    $hub = [IO.File]::ReadAllText((Join-Path $directory 'index.html'))
    foreach ($item in [regex]::Matches($hub, '<li\b[^>]*>([\s\S]*?)</li>')) {
        $href = [regex]::Match($item.Value, 'href="(notes/[^"]+)"').Groups[1].Value
        $raw = [regex]::Match($item.Value, 'href="(https://raw[^"]+\.docx)"').Groups[1].Value
        if (-not $href -or -not $raw) { continue }
        $source = [Uri]::UnescapeDataString($raw.Substring($config.sourceBaseUrl.Length))
        $page = Join-Path $directory $href
        $html = [IO.File]::ReadAllText($page)
        $article = Read-ArticleXml ([regex]::Match($html, '<article class="note-body">([\s\S]*?)</article>').Groups[1].Value)
        $titleNode = (Read-ArticleXml ([regex]::Match($html, '<h1 class="note-title">([\s\S]*?)</h1>').Groups[1].Value)).DocumentElement
        $title = $titleNode.InnerText
        $sourceEquations = [Collections.Generic.List[object]]::new(); $sourceImages = [Collections.Generic.List[object]]::new(); $sourceCode = [Collections.Generic.List[string]]::new(); $sourceLabels = [Collections.Generic.List[string]]::new()
        $htmlEquations = [Collections.Generic.List[object]]::new(); $htmlImages = [Collections.Generic.List[object]]::new(); $htmlCode = [Collections.Generic.List[string]]::new()
        $zip = [IO.Compression.ZipFile]::OpenRead((Join-Path $repo $source))
        try {
            $xml = Read-WordXmlPart $zip 'word/document.xml'
            $ns = [Xml.XmlNamespaceManager]::new($xml.NameTable); $ns.AddNamespace('w', $w); $ns.AddNamespace('m', $m)
            $body = $xml.SelectSingleNode('/w:document/w:body', $ns)
            $elements = @(Get-WordContentChildren $body)
            # Check the promoted title separately, before excluding its duplicate
            # from body comparison. A plain-string check misses I²C becoming I2C.
            $first = $elements[0]
            if ($first.LocalName -eq 'p' -and $first.SelectSingleNode('.//w:vertAlign | .//w:strike', $ns) -and
                $first.InnerText.Trim() -ceq $title -and -not $first.SelectSingleNode('.//m:oMath | .//w:drawing', $ns)) {
                if ((Normalize-Prose (Join-SourceChildren $first $false)) -cne (Normalize-Prose (Join-HtmlChildren $titleNode $false))) {
                    $failures.Add("Title formatting $source")
                }
            }
            $fills = @($body.SelectNodes('.//w:tcPr/w:shd/@w:fill', $ns) | Where-Object Value -Match '^[0-9A-Fa-f]{6}$' | ForEach-Object Value)
            $htmlFills = @($article.SelectNodes('//th/@style | //td/@style') | ForEach-Object { if ($_.Value -match 'background-color:#(\w{6})') { $Matches[1] } })
            if (($fills -join ',') -ne ($htmlFills -join ',')) { $failures.Add("Cell shading $source") }
            if ($body.SelectNodes('.//w:tc//w:p/w:pPr/w:numPr/w:numId[@w:val!="0"]', $ns).Count -ne $article.SelectNodes('//th//li | //td//li').Count) {
                $failures.Add("Table list items $source")
            }
            if ($body.SelectNodes('.//m:sSubSup', $ns).Count -ne $article.SelectNodes('//span[@class="math-scripts"][sub and sup]').Count) {
                $failures.Add("Paired equation scripts $source")
            }
            if ($article.SelectSingleNode('//ul/ul | //ul/ol | //ol/ul | //ol/ol')) { $failures.Add("Invalid list nesting $source") }
            # Compare destinations as well as link text. Word stores external
            # fragments separately from the relationship's target URL.
            $links = $body.SelectNodes('.//w:hyperlink[not(ancestor::w:p[starts-with(w:pPr/w:pStyle/@w:val,"TOC")])]', $ns)
            $renderedLinks = @($titleNode.SelectNodes('.//a[@class="doc-link"]')) + @($article.SelectNodes('//a[@class="doc-link"]'))
            if ($links.Count -ne $renderedLinks.Count) { $failures.Add("Link count $source") }
            elseif ($links.Count) {
                $targets = @{}
                $rels = Read-WordXmlPart $zip 'word/_rels/document.xml.rels'
                foreach ($rel in $rels.Relationships.Relationship) { $targets[$rel.Id] = $rel.Target }
                for ($i = 0; $i -lt $links.Count; $i++) {
                    $link = $links[$i]
                    $url = if ($link.id) { $targets[$link.id] } else { '#word-' + $link.anchor }
                    if ($link.id -and $link.anchor -and $url -notmatch '#') { $url += '#' + [Uri]::EscapeDataString($link.anchor) }
                    if ($url -cne $renderedLinks[$i].GetAttribute('href')) { $failures.Add("Link destination $source #$($i+1)") }
                }
            }
            $expected = Visible-SourceSequence $elements $title
            $actual = Join-HtmlChildren $article.root $false
            $a = Normalize-Prose $actual; $e = Normalize-Prose $expected
            if ($e -cne $a) { $failures.Add("Prose/order $source : $(Describe-Difference $e $a)") }
            if ($sourceCode.Count -ne $htmlCode.Count) { $failures.Add("Code count $source : $($sourceCode.Count)/$($htmlCode.Count)") }
            else { for ($i = 0; $i -lt $sourceCode.Count; $i++) { if ($sourceCode[$i] -cne $htmlCode[$i]) { $failures.Add("Code $source block $($i+1): $(Describe-Difference $sourceCode[$i] $htmlCode[$i])") } } }
            $labels = @($article.SelectNodes('//span[@class="code-lang"]'))
            for ($i = 0; $i -lt $sourceLabels.Count; $i++) {
                if ($sourceLabels[$i] -and $labels[$i].InnerText -cne $sourceLabels[$i] -and $labels[$i].InnerText -cne ($sourceLabels[$i] + ' · Math annotations')) { $failures.Add("Code language label differs: $source block $($i+1)") }
            }
            if ($sourceEquations.Count -ne $htmlEquations.Count) { $failures.Add("Equation count $source : $($sourceEquations.Count)/$($htmlEquations.Count)") }
            else { for ($i = 0; $i -lt $sourceEquations.Count; $i++) {
                # Compare the complete equation DOM, including all operators,
                # operands, scripts, limits, matrices and alphabet/style markers.
                $e = Canonical-Math (Convert-MathNode $sourceEquations[$i] $ns)
                if ($e -cne $htmlEquations[$i].OuterXml) { $failures.Add("Equation $source #$($i+1)") }
                $strikes = @($sourceEquations[$i].SelectNodes('.//w:strike', $ns) | Where-Object { Test-WordFormatting $_ }).Count
                if ($strikes -ne $htmlEquations[$i].SelectNodes('.//s').Count) { $failures.Add("Equation strikethrough $source #$($i+1)") }
            } }
            if ($sourceImages.Count -ne $htmlImages.Count) { $failures.Add("Image count $source : $($sourceImages.Count)/$($htmlImages.Count)") }
            else {
                $relationships = @{}
                $rels = Read-WordXmlPart $zip 'word/_rels/document.xml.rels'
                if ($rels) { foreach ($r in $rels.Relationships.Relationship) { $relationships[$r.Id] = $r.Target } }
                for ($i = 0; $i -lt $sourceImages.Count; $i++) {
                    try { Test-ImageParity $sourceImages[$i] $htmlImages[$i] $zip $relationships $page } catch { $failures.Add($_.Exception.Message) }
                }
            }
            $equations += $sourceEquations.Count; $images += $sourceImages.Count; $blocks += $sourceCode.Count; $documents++
        } finally { $zip.Dispose() }
    }
}
$failures | Select-Object -First 25 | ForEach-Object { Write-Host $_ }
Assert ($failures.Count -eq 0) "Content fidelity failed with $($failures.Count) differences."
Write-Host "Content fidelity passed: $documents documents, ordered prose, $blocks exact code blocks and source language labels, $equations complete equation DOMs, $images image placements/media, $crops baked SVG crops/orientations, and mathematical alphabet fixtures."
