# Counters belong to Word numbering instances, not to individual HTML list tags.
function Get-NextListOrdinal($counters, $starts, $restarts, [string]$numId, [int]$level) {
    foreach ($key in @($counters.Keys)) {
        $parts = $key.Split(':')
        if ($parts[0] -ne $numId -or [int]$parts[1] -le $level) { continue }
        $restart = if ($restarts.ContainsKey($key)) { $restarts[$key] } else { [int]$parts[1] }
        if ($restart -gt 0 -and $level -lt $restart) { $counters.Remove($key) }
    }
    $key = "${numId}:$level"
    if ($counters.ContainsKey($key)) { $counters[$key]++ }
    else { $counters[$key] = if ($starts.ContainsKey($key)) { $starts[$key] } else { 1 } }
    return $counters[$key]
}

# Numbering labels are content: preserve parent-level references and punctuation.
function Format-WordOrdinal([int]$value, [string]$format) {
    switch ($format) {
        { $_ -in @('lowerLetter', 'upperLetter') } {
            $label = ''; $remaining = $value
            while ($remaining -gt 0) {
                $remaining--; $label = [string][char](65 + ($remaining % 26)) + $label
                $remaining = [int][Math]::Floor($remaining / 26)
            }
            if ($format -eq 'lowerLetter') { return $label.ToLowerInvariant() }
            return $label
        }
        { $_ -in @('lowerRoman', 'upperRoman') } {
            $label = ''; $remaining = $value
            foreach ($pair in @(@(1000,'M'),@(900,'CM'),@(500,'D'),@(400,'CD'),@(100,'C'),@(90,'XC'),@(50,'L'),@(40,'XL'),@(10,'X'),@(9,'IX'),@(5,'V'),@(4,'IV'),@(1,'I'))) {
                while ($remaining -ge $pair[0]) { $label += $pair[1]; $remaining -= $pair[0] }
            }
            if ($format -eq 'lowerRoman') { return $label.ToLowerInvariant() }
            return $label
        }
        'decimalZero' { return $value.ToString('D2') }
        'none' { return '' }
        default { return [string]$value }
    }
}

function Get-WordNumberLabel($counters, $starts, $formats, $texts, [string]$numId, [int]$level) {
    $key = "${numId}:$level"
    $pattern = if ($texts.ContainsKey($key)) { $texts[$key] } else { "%$($level + 1)." }
    return [regex]::Replace($pattern, '%([1-9])', {
        param($match)
        $reference = "${numId}:$([int]$match.Groups[1].Value - 1)"
        $value = if ($counters.ContainsKey($reference)) { $counters[$reference] }
            elseif ($starts.ContainsKey($reference)) { $starts[$reference] } else { 1 }
        Format-WordOrdinal $value $formats[$reference]
    })
}

# Read the document's definitions once. Body, headings and table cells share
# counters, but each HTML container has its own stack of open lists.
function Read-WordNumbering($zip) {
    $data = @{ Formats = @{}; Texts = @{}; Fonts = @{}; Starts = @{}; Restarts = @{}; Counters = @{} }
    if (-not $zip.GetEntry('word/numbering.xml')) { return $data }
    $doc = Read-WordXmlPart $zip 'word/numbering.xml'
    $ns = [Xml.XmlNamespaceManager]::new($doc.NameTable)
    $w = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main'
    $ns.AddNamespace('w', $w)
    foreach ($num in $doc.SelectNodes('//w:num', $ns)) {
        $id = $num.GetAttribute('numId', $w)
        $abstractId = $num.SelectSingleNode('./w:abstractNumId/@w:val', $ns).Value
        $levels = $doc.SelectNodes("//w:abstractNum[@w:abstractNumId='$abstractId']/w:lvl", $ns)
        foreach ($lvl in (@($levels) + @($num.SelectNodes('./w:lvlOverride/w:lvl', $ns)))) {
            $key = "${id}:" + $lvl.GetAttribute('ilvl', $w)
            $format = $lvl.SelectSingleNode('./w:numFmt/@w:val', $ns)
            $pattern = $lvl.SelectSingleNode('./w:lvlText/@w:val', $ns)
            $font = $lvl.SelectSingleNode('./w:rPr/w:rFonts/@w:ascii', $ns)
            $start = $lvl.SelectSingleNode('./w:start/@w:val', $ns)
            $restart = $lvl.SelectSingleNode('./w:lvlRestart/@w:val', $ns)
            if ($format) { $data.Formats[$key] = $format.Value }
            if ($pattern) { $data.Texts[$key] = $pattern.Value }
            if ($font) { $data.Fonts[$key] = $font.Value }
            if ($start) { $data.Starts[$key] = [int]$start.Value }
            if ($restart) { $data.Restarts[$key] = [int]$restart.Value }
        }
        foreach ($override in $num.SelectNodes('./w:lvlOverride/w:startOverride', $ns)) {
            $key = "${id}:" + $override.ParentNode.GetAttribute('ilvl', $w)
            $data.Starts[$key] = [int]$override.GetAttribute('val', $w)
        }
    }
    return $data
}

function Get-WordListItem($paragraph, $ns, $data) {
    # ListParagraph alone only supplies indentation. numId=0 cancels numbering.
    $pr = $paragraph.SelectSingleNode('./w:pPr/w:numPr', $ns)
    if (-not $pr) { return }
    $id = $pr.SelectSingleNode('./w:numId/@w:val', $ns).Value
    if (-not $id -or $id -eq '0') { return }
    $level = [int]$pr.SelectSingleNode('./w:ilvl/@w:val', $ns).Value
    $key = "${id}:$level"
    $format = $data.Formats[$key]
    if (-not $format) { throw "Missing Word numbering definition '$key'." }
    return @{ Id = $id; Level = $level; Key = $key; Format = $format }
}

function Get-WordBullet([string]$text, [string]$font) {
    # Symbol and Wingdings encode bullets in the private use area. In particular
    # the check and cross distinguish advantages from disadvantages in the notes.
    if ($text.Length -eq 1) {
        $value = [int][char]$text
        if ($font -eq 'Wingdings') {
            switch ($value) {
                0xF0FC { return [string][char]0x2713 }
                0xF0FB { return [string][char]0x2717 }
                0xF0A7 { return [string][char]0x25AA }
            }
        }
        if ($font -eq 'Symbol' -and $value -eq 0xF0B7) { return [string][char]0x2022 }
        if ($value -ge 0xE000 -and $value -le 0xF8FF) { throw "Unsupported Word bullet '$font' (U+$($value.ToString('X4')))." }
    }
    if ($text -ceq 'o' -and $font -eq 'Courier New') { return [string][char]0x25CB }
    return $text
}

function Close-WordLists($stack, [int]$fromLevel = 0) {
    $html = ''
    while ($stack.Count -and $stack[-1].Level -ge $fromLevel) {
        $html += "`n" + ('  ' * $stack.Count) + '</li>'
        $html += "`n" + ('  ' * ($stack.Count - 1)) + "</$($stack[-1].Tag)>"
        $stack.RemoveAt($stack.Count - 1)
    }
    if ($html -and $fromLevel -eq 0) { $html += "`n" }
    return $html
}

function Add-WordListItem($stack, $data, $item, [string]$content) {
    $level = $item.Level
    $ordinal = Get-NextListOrdinal $data.Counters $data.Starts $data.Restarts $item.Id $level
    $pattern = $data.Texts[$item.Key]
    $label = ''
    $start = ''
    if ($item.Format -eq 'bullet') {
        $tag = 'ul'
        $bullet = Get-WordBullet $pattern $data.Fonts[$item.Key]
        $style = switch ($bullet) {
            ([string][char]0x2022) { if ($level -gt 0) { 'disc' } else { '' } }
            ([string][char]0x25CB) { 'circle' }
            ([string][char]0x25AA) { 'square' }
            default { $label = $bullet; 'none' }
        }
    } else {
        $tag = 'ol'
        if ($ordinal -ne 1) { $start = ' start="' + $ordinal + '"' }
        $style = switch ($item.Format) {
            'decimal' { 'decimal' }
            'lowerLetter' { 'lower-alpha' }
            'upperLetter' { 'upper-alpha' }
            'lowerRoman' { 'lower-roman' }
            'upperRoman' { 'upper-roman' }
            'decimalZero' { 'none' }
            'none' { 'none' }
            default { throw "Unsupported Word numbering format '$($item.Format)'." }
        }
        # Native markers always end in a period. Render literal prefixes,
        # parent references, parentheses and zero padding explicitly.
        if ($style -eq 'none' -or ($null -ne $pattern -and $pattern -cne "%$($level + 1).")) {
            $style = 'none'
            $label = Get-WordNumberLabel $data.Counters $data.Starts $data.Formats $data.Texts $item.Id $level
        }
    }
    if ($label) { $content = '<span class="word-number">' + (Escape-Html $label) + '</span> ' + $content }
    # A resumption can start at any level. Never invent empty ancestor lists
    # or put a list directly inside another list without a containing item.
    $html = Close-WordLists $stack ($level + 1)
    if ($stack.Count -and $stack[-1].Level -eq $level) {
        $top = $stack[-1]
        if ($top.Tag -ne $tag -or $top.Style -ne $style -or ($tag -eq 'ol' -and $top.Id -ne $item.Id)) {
            $html += Close-WordLists $stack $level
        } else {
            $html += "`n" + ('  ' * $stack.Count) + '</li>'
        }
    }
    if (-not $stack.Count -or $stack[-1].Level -lt $level) {
        $attr = if ($style) { ' style="list-style-type: ' + $style + ';"' } else { '' }
        $html += "`n" + ('  ' * $stack.Count) + "<$tag class=`"note-list`"$attr$start>"
        $stack.Add(@{ Level = $level; Tag = $tag; Style = $style; Id = $item.Id })
    }
    return $html + "`n" + ('  ' * $stack.Count) + "<li>$content"
}
