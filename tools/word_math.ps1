# Equation rendering is separate from Word paragraph/run traversal.
# Load through docx_converter.ps1 so shared escaping/formatting helpers are available.
function Convert-MathAlphabet([string]$text, [string]$alphabet, [bool]$bold) {
    # Unicode's mathematical alphabets have historical holes in Letterlike Symbols.
    # Font styling alone cannot distinguish D from script D or X from double-struck X.
    $starts = switch ($alphabet) {
        'script' { if ($bold) { @(0x1D4D0, 0x1D4EA) } else { @(0x1D49C, 0x1D4B6) } }
        'fraktur' { if ($bold) { @(0x1D56C, 0x1D586) } else { @(0x1D504, 0x1D51E) } }
        'double-struck' { @(0x1D538, 0x1D552) }
        default { throw "Unsupported mathematical alphabet '$alphabet'." }
    }
    $holes = @{
        0x1D49D = 0x212C; 0x1D4A0 = 0x2130; 0x1D4A1 = 0x2131; 0x1D4A3 = 0x210B
        0x1D4A4 = 0x2110; 0x1D4A7 = 0x2112; 0x1D4A8 = 0x2133; 0x1D4AD = 0x211B
        0x1D4BA = 0x212F; 0x1D4BC = 0x210A; 0x1D4C4 = 0x2134
        0x1D506 = 0x212D; 0x1D50B = 0x210C; 0x1D50C = 0x2111; 0x1D515 = 0x211C; 0x1D51D = 0x2128
        0x1D53A = 0x2102; 0x1D53F = 0x210D; 0x1D545 = 0x2115; 0x1D547 = 0x2119
        0x1D548 = 0x211A; 0x1D549 = 0x211D; 0x1D551 = 0x2124
    }
    $result = [Text.StringBuilder]::new()
    foreach ($rune in $text.EnumerateRunes()) {
        $v = $rune.Value; $mapped = $v
        if ($v -ge 65 -and $v -le 90) { $mapped = $starts[0] + $v - 65 }
        elseif ($v -ge 97 -and $v -le 122) { $mapped = $starts[1] + $v - 97 }
        elseif ($alphabet -eq 'double-struck' -and $v -ge 48 -and $v -le 57) { $mapped = 0x1D7D8 + $v - 48 }
        if ($holes.ContainsKey($mapped)) { $mapped = $holes[$mapped] }
        $null = $result.Append([char]::ConvertFromUtf32($mapped))
    }
    return $result.ToString()
}

function Convert-MathNode($node, $ns) {
    if (-not $node) { return '' }
    $html = Convert-MathNodeCore $node $ns
    if ($html -and $ns.LookupNamespace('w')) {
        $pr = if ($node.LocalName -eq 'r') { $node.SelectSingleNode('./w:rPr', $ns) }
            else { $node.SelectSingleNode('./m:*/m:ctrlPr/w:rPr', $ns) }
        if ($pr) {
            $color = $pr.SelectSingleNode('./w:color/@w:val', $ns).Value
            if ($color -match '^[0-9a-f]{6}$') {
                $html = '<span style="color:#' + $color + ';">' + $html + '</span>'
            }
            $underline = $pr.SelectSingleNode('./w:u', $ns)
            if ($underline) { $html = Format-WordUnderline $html $underline }
            if (Test-WordFormatting ($pr.SelectSingleNode('./w:strike', $ns))) { $html = "<s>$html</s>" }
        }
    }
    return $html
}

function Convert-MathNodeCore($node, $ns) {
    if (-not $node) { return "" }
    $localName = $node.LocalName
    
    switch ($localName) {
        "oMath" {
            $inner = ""
            foreach ($child in $node.ChildNodes) {
                $inner += Convert-MathNode $child $ns
            }
            return "<span class=`"math-inline`">$inner</span>"
        }
        "oMathPara" {
            $inner = ""
            foreach ($child in $node.ChildNodes) {
                $inner += Convert-MathNode $child $ns
            }
            return "<div class=`"math-block`">$inner</div>"
        }
        "d" {
            # OMML defaults apply only when a character element is absent.
            # An explicitly empty element/val suppresses that delimiter.
            $characters = @{ begChr = '('; endChr = ')'; sepChr = [string][char]0x2502 }
            foreach ($name in @('begChr', 'endChr', 'sepChr')) {
                $characterNode = $node.SelectSingleNode("./m:dPr/m:$name", $ns)
                if ($characterNode) {
                    $characters[$name] = $characterNode.GetAttribute('val', $ns.LookupNamespace('m'))
                }
            }
            $arguments = @($node.SelectNodes('./m:e', $ns) | ForEach-Object { Convert-MathNode $_ $ns })
            $separator = Escape-Html $characters.sepChr
            return (Escape-Html $characters.begChr) + ($arguments -join $separator) + (Escape-Html $characters.endChr)
        }
        "sSub" {
            $baseNode = $node.SelectSingleNode("./m:e", $ns)
            $subNode = $node.SelectSingleNode("./m:sub", $ns)
            $baseHtml = Convert-MathNode $baseNode $ns
            $subHtml = Convert-MathNode $subNode $ns
            return "$baseHtml<sub>$subHtml</sub>"
        }
        "sSup" {
            $baseNode = $node.SelectSingleNode("./m:e", $ns)
            $supNode = $node.SelectSingleNode("./m:sup", $ns)
            $baseHtml = Convert-MathNode $baseNode $ns
            $supHtml = Convert-MathNode $supNode $ns
            return "$baseHtml<sup>$supHtml</sup>"
        }
        "sSubSup" {
            $baseNode = $node.SelectSingleNode("./m:e", $ns)
            $subNode = $node.SelectSingleNode("./m:sub", $ns)
            $supNode = $node.SelectSingleNode("./m:sup", $ns)
            $baseHtml = Convert-MathNode $baseNode $ns
            $subHtml = Convert-MathNode $subNode $ns
            $supHtml = Convert-MathNode $supNode $ns
            # Both scripts attach to the same base, even with a wide subscript.
            return "$baseHtml<span class=`"math-scripts`"><sub>$subHtml</sub><sup>$supHtml</sup></span>"
        }
        "acc" {
            $character = $node.SelectSingleNode('./m:accPr/m:chr', $ns)
            $accent = if ($character) { $character.GetAttribute('val', $ns.LookupNamespace('m')) } else { [string][char]0x0302 }
            $content = Convert-MathNode ($node.SelectSingleNode('./m:e', $ns)) $ns
            if (-not $accent) { return $content }
            # Combining marks rendered alone can acquire a dotted-circle glyph.
            # Use their spacing equivalents above the complete base expression,
            # retaining the source codepoint for verification. Never drop a mark.
            $marks = @{ ([string][char]0x0302) = 'ˆ'; ([string][char]0x0303) = '˜'; ([string][char]0x0305) = '¯'; ([string][char]0x0307) = '˙'; ([string][char]0x0308) = '¨'; ([string][char]0x20D7) = '→' }
            if (-not $marks.ContainsKey($accent)) { throw "Unsupported equation accent '$accent'." }
            $kind = if ($accent -eq [string][char]0x0305) { 'math-accent-bar' } else { '' }
            return "<span class=`"math-accent $kind`" data-math-accent=`"$(Escape-Html $accent)`"><span class=`"math-accent-mark`">$(Escape-Html $marks[$accent])</span><span class=`"math-accent-body`">$content</span></span>"
        }
        "bar" {
            $positionNode = $node.SelectSingleNode('./m:barPr/m:pos/@m:val', $ns)
            $position = if ($positionNode) { $positionNode.Value } else { 'bot' }
            if ($position -notin @('top', 'bot')) { throw "Unsupported equation bar position '$position'." }
            $content = Convert-MathNode ($node.SelectSingleNode('./m:e', $ns)) $ns
            return "<span class=`"math-bar math-bar-$position`">$content</span>"
        }
        { $_ -in @('limLow', 'limUpp') } {
            $content = Convert-MathNode ($node.SelectSingleNode('./m:e', $ns)) $ns
            $limit = Convert-MathNode ($node.SelectSingleNode('./m:lim', $ns)) $ns
            return "<span class=`"math-limit math-$localName`"><span class=`"math-limit-body`">$content</span><span class=`"math-limit-script`">$limit</span></span>"
        }
        "sPre" {
            # Isotope and combinatorial notation put BOTH scripts to the left.
            $content = Convert-MathNode ($node.SelectSingleNode('./m:e', $ns)) $ns
            $lower = Convert-MathNode ($node.SelectSingleNode('./m:sub', $ns)) $ns
            $upper = Convert-MathNode ($node.SelectSingleNode('./m:sup', $ns)) $ns
            return "<span class=`"math-prescript`"><span class=`"math-prescript-upper`">$upper</span><span class=`"math-prescript-lower`">$lower</span><span class=`"math-prescript-body`">$content</span></span>"
        }
        "m" {
            # Matrix row/cell boundaries carry meaning. Flattening their text
            # changes the matrix, even when every individual digit is retained.
            $rows = ''
            foreach ($row in $node.SelectNodes('./m:mr', $ns)) {
                $cells = ''
                foreach ($cell in $row.SelectNodes('./m:e', $ns)) {
                    $cells += '<span class="math-matrix-cell">' + (Convert-MathNode $cell $ns) + '</span>'
                }
                $rows += "<span class=`"math-matrix-row`">$cells</span>"
            }
            return "<span class=`"math-matrix`">$rows</span>"
        }
        "eqArr" {
            $rows = ''
            foreach ($row in $node.SelectNodes('./m:e', $ns)) { $rows += '<span class="math-equation-row">' + (Convert-MathNode $row $ns) + '</span>' }
            return "<span class=`"math-equation-array`">$rows</span>"
        }
        "box" {
            # OMML box groups an expression; it is not a visible borderBox.
            # Preserve the group (including operator emulators) without a border.
            $content = Convert-MathNode ($node.SelectSingleNode('./m:e', $ns)) $ns
            return "<span class=`"math-box`">$content</span>"
        }
        "groupChr" {
            # Reaction conditions can be placed over an arrow using groupChr.
            # Losing that arrow turns an annotated reaction into unrelated text.
            $mathNs = $ns.LookupNamespace('m')
            $character = $node.SelectSingleNode('./m:groupChrPr/m:chr', $ns)
            $symbol = if ($character) { $character.GetAttribute('val', $mathNs) } else { [string][char]0x23DF }
            $positionNode = $node.SelectSingleNode('./m:groupChrPr/m:pos/@m:val', $ns)
            $position = if ($positionNode) { $positionNode.Value } else { 'bot' }
            if ($position -notin @('top', 'bot')) { throw "Unsupported group character position '$position'." }
            $content = Convert-MathNode ($node.SelectSingleNode('./m:e', $ns)) $ns
            return "<span class=`"math-group math-group-$position`"><span class=`"math-group-body`">$content</span><span class=`"math-group-symbol`">$(Escape-Html $symbol)</span></span>"
        }
        "nary" {
            # OMML omits chr for an ordinary integral. Flattening this node loses
            # the operator entirely; hidden limits must likewise stay hidden.
            # See ISO 29500 chr/naryPr and limLoc (Microsoft Open XML reference).
            $mathNs = $ns.LookupNamespace('m')
            $character = $node.SelectSingleNode('./m:naryPr/m:chr', $ns)
            $symbol = if ($character) { $character.GetAttribute('val', $mathNs) } else { [string][char]0x222B }
            $locationNode = $node.SelectSingleNode('./m:naryPr/m:limLoc', $ns)
            $location = if ($locationNode) {
                if ($locationNode.HasAttribute('val', $mathNs)) { $locationNode.GetAttribute('val', $mathNs) } else { 'undOvr' }
            } elseif ($symbol -match '[\u222B-\u2233]') { 'subSup' } else { 'undOvr' }
            if ($location -notin @('subSup', 'undOvr')) { throw "Unsupported n-ary limit location '$location'." }
            $limits = ''
            foreach ($argument in @('sub', 'sup')) {
                if (-not (Test-WordFormatting ($node.SelectSingleNode("./m:naryPr/m:${argument}Hide", $ns)))) {
                    $content = Convert-MathNode ($node.SelectSingleNode("./m:$argument", $ns)) $ns
                    if ($content) {
                        $position = if ($argument -eq 'sub') { 'lower' } else { 'upper' }
                        $limits += "<span class=`"math-nary-$position`">$content</span>"
                    }
                }
            }
            $body = Convert-MathNode ($node.SelectSingleNode('./m:e', $ns)) $ns
            return "<span class=`"math-nary`"><span class=`"math-nary-operator math-nary-$location`"><span class=`"math-nary-symbol`">$(Escape-Html $symbol)</span>$limits</span><span class=`"math-nary-body`">$body</span></span>"
        }
        "f" {
            # OMML also uses f for stacks (e.g. binomial coefficients). Adding a
            # fraction bar changes their meaning; unsupported types must fail.
            $typeNode = $node.SelectSingleNode('./m:fPr/m:type', $ns)
            $type = if ($typeNode) { $typeNode.GetAttribute('val', $ns.LookupNamespace('m')) } else { 'bar' }
            if ($type -notin @('bar', 'noBar', 'lin')) { throw "Unsupported equation fraction type '$type'." }
            $numNode = $node.SelectSingleNode("./m:num", $ns)
            $denNode = $node.SelectSingleNode("./m:den", $ns)
            $numHtml = Convert-MathNode $numNode $ns
            $denHtml = Convert-MathNode $denNode $ns
            if ($type -eq 'lin') {
                # A Word linear fraction is an inline slash, not a stacked bar.
                return "<span class=`"math-linear-frac`"><span class=`"math-linear-num`">$numHtml</span><span class=`"math-linear-slash`">/</span><span class=`"math-linear-den`">$denHtml</span></span>"
            }
            if ($type -eq 'noBar') {
                return "<span class=`"math-stack`"><span class=`"math-stack-top`">$numHtml</span><span class=`"math-stack-bottom`">$denHtml</span></span>"
            }
            return "<span class=`"math-frac`"><span class=`"math-num`">$numHtml</span><span class=`"math-den`">$denHtml</span></span>"
        }
        "rad" {
            # Radical / Sqrt
            $baseNode = $node.SelectSingleNode("./m:e", $ns)
            $degNode = $node.SelectSingleNode("./m:deg", $ns)
            $baseHtml = Convert-MathNode $baseNode $ns
            $hideDegree = Test-WordFormatting ($node.SelectSingleNode('./m:radPr/m:degHide', $ns))
            if (-not $hideDegree -and $degNode -and $degNode.InnerText.Trim()) {
                $degHtml = Convert-MathNode $degNode $ns
                return "<sup>$degHtml</sup>&radic;($baseHtml)"
            }
            return "&radic;($baseHtml)"
        }
        "func" {
            $fName = $node.SelectSingleNode("./m:fName", $ns)
            $eNode = $node.SelectSingleNode("./m:e", $ns)
            $fHtml = Convert-MathNode $fName $ns
            $eHtml = Convert-MathNode $eNode $ns
            return "<span class=`"math-func`">$fHtml</span> $eHtml"
        }
        "r" {
            $text = ''
            foreach ($child in $node.ChildNodes) {
                if ($child.NodeType -ne [Xml.XmlNodeType]::Element -or $child.LocalName -eq 'rPr') { continue }
                switch ($child.LocalName) {
                    'lastRenderedPageBreak' { } # Cached pagination, not a typed break.
                    't' { $text += $child.InnerText }
                    'softHyphen' { $text += [char]0xAD }
                    'noBreakHyphen' { $text += [char]0x2011 }
                    'sym' { $text += Get-WordSymbolText $child }
                    default { throw "Unsupported equation run content '$($child.Name)'." }
                }
            }
            $alphabet = $node.SelectSingleNode('./m:rPr/m:scr/@m:val', $ns).Value
            $style = $node.SelectSingleNode('./m:rPr/m:sty/@m:val', $ns).Value
            if ($style -and $style -notin @('p', 'b', 'i', 'bi')) { throw "Unsupported mathematical run style '$style'." }
            if ($alphabet -and $alphabet -ne 'roman') { $text = Convert-MathAlphabet $text $alphabet ($style -in @('b', 'bi')) }
            $html = Escape-Html $text
            if ($alphabet -or $style) {
                $effectiveStyle = if ($style) { $style } else { 'i' }
                $scriptAttribute = if ($alphabet) { ' data-math-script="' + (Escape-Html $alphabet) + '"' } else { '' }
                return "<span class=`"math-run math-style-$effectiveStyle`"$scriptAttribute>$html</span>"
            }
            return $html
        }
        default {
            # Only known containers/properties may be flattened. Silently walking
            # an unknown operator (e.g. phant or borderBox) corrupts equations.
            if ($node.NodeType -ne [System.Xml.XmlNodeType]::Element) { return '' }
            # Word bookmarks annotate positions, not visible equation content.
            if ($node.NamespaceURI -eq $ns.LookupNamespace('w') -and $localName -in @('bookmarkStart', 'bookmarkEnd')) { return '' }
            if ($localName -like '*Pr') { return '' }
            if ($localName -notin @('e', 'sub', 'sup', 'num', 'den', 'deg', 'fName', 'lim')) {
                throw "Unsupported equation element '$localName'. Add a faithful converter before publishing this document."
            }
            $inner = ""
            foreach ($child in $node.ChildNodes) {
                $inner += Convert-MathNode $child $ns
            }
            return $inner
        }
    }
}
