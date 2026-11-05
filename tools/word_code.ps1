# Code extraction and rendering share the strict content and equation converters.
# Load through docx_converter.ps1. Rich annotations must never be flattened for copying.
# Preserve literal whitespace/Unicode and reject anything that cannot be copied
# as plain source text. Annotated listings use the separate rich-content path.
function Test-WordCodeParagraph($node, $ns) {
    if (-not $node -or $node.LocalName -ne 'p') { return $false }
    $style = $node.SelectSingleNode('./w:pPr/w:pStyle/@w:val', $ns).Value
    $fill = $node.SelectSingleNode('./w:pPr/w:shd/@w:fill', $ns).Value
    if ($style -in @('HTMLPreformatted', 'CodeLanguage') -or $fill -eq '0F0F0F') { return $true }
    # Imported editor themes use several background colours. A shaded paragraph
    # with monospace source text is a listing regardless of the particular theme.
    return ($fill -and $fill -notin @('auto', 'FFFFFF', 'none') -and $null -ne
        $node.SelectSingleNode('.//w:rFonts[contains(@w:ascii,"Mono") or contains(@w:ascii,"Consolas") or contains(@w:ascii,"Courier")]', $ns))
}

function Test-WordAnnotatedCode($node, $ns) {
    return $null -ne $node.SelectSingleNode('.//m:oMath | .//w:rPr/w:vertAlign[@w:val="superscript" or @w:val="subscript"] | .//w:rPr/w:strike[not(@w:val="0" or @w:val="false" or @w:val="off")]', $ns)
}

function Get-WordCodeRecord($paragraph, $ns, $rels) {
    $annotated = Test-WordAnnotatedCode $paragraph $ns
    $linked = $paragraph.SelectSingleNode('.//w:hyperlink', $ns)
    $html = if ($annotated -or $linked) { Get-AnnotatedCodeHtml $paragraph $ns $rels } else { '' }
    $text = if ($annotated) { Get-HtmlText $html } else { Get-CodeBlockText $paragraph $ns }
    return [pscustomobject]@{
        Text = $text; Html = $html; HasMath = $annotated
        Marker = Get-CodeLanguageMarker $paragraph $ns $text
    }
}

function Protect-CodeTrailingSpaces([string]$html) {
    # Preserve source whitespace without introducing literal trailing whitespace
    # into generated files. Entities decode to the exact original copy payload.
    return [regex]::Replace($html, '(?m) +(?=\r?$)', { param($match) '&#32;' * $match.Length })
}

function Get-CodeBlockText($node, $ns) {
    if ($node.NamespaceURI -eq $ns.LookupNamespace('w')) {
        switch ($node.LocalName) {
            't' { return $node.InnerText }
            'br' { return "`n" }
            'cr' { return "`n" }
            'tab' { return "`t" }
            'noBreakHyphen' { return [string][char]0x2011 }
            'softHyphen' { return [string][char]0x00AD }
            'sym' { return Get-WordSymbolText $node }
            { $_ -in @('p', 'r', 'hyperlink') } {
                $text = ''
                foreach ($child in (Get-WordContentChildren $node)) { $text += Get-CodeBlockText $child $ns }
                return $text
            }
        }
    }
    if ($node.LocalName -eq 'AlternateContent') {
        $text = ''
        $branch = Get-CompatibilityBranch $node
        if (-not $branch) { throw 'Code compatibility content has no supported branch.' }
        foreach ($child in $branch.ChildNodes) { $text += Get-CodeBlockText $child $ns }
        return $text
    }
    if ($node.LocalName -eq 'symEx') {
        $value = $node.GetAttribute('char', $node.NamespaceURI)
        if (-not $value) { throw 'Code symbol has no Unicode character value.' }
        return [char]::ConvertFromUtf32([Convert]::ToInt32($value, 16))
    }
    Assert-NoUnsupportedWordContent $node
    return ''
}

# Keep literal code whitespace while rendering embedded equations. Do not move
# this behaviour into Get-CodeBlockText: its callers promise exact plain text.
function Get-AnnotatedCodeHtml($node, $ns, $rels) {
    if ($node.NamespaceURI -eq $ns.LookupNamespace('m')) {
        if ($node.LocalName -eq 'oMath') { return Convert-MathNode $node $ns }
        if ($node.LocalName -eq 'oMathPara') {
            $html = ''
            foreach ($child in $node.ChildNodes) {
                if ($child.LocalName -eq 'oMath') { $html += Convert-MathNode $child $ns }
                else { Assert-NoUnsupportedWordContent $child }
            }
            return $html
        }
    }
    if ($node.NamespaceURI -eq $ns.LookupNamespace('w') -and $node.LocalName -in @('p', 'r', 'hyperlink')) {
        $html = ''
        foreach ($child in (Get-WordContentChildren $node)) { $html += Get-AnnotatedCodeHtml $child $ns $rels }
        if ($node.LocalName -eq 'hyperlink') { return Format-WordHyperlink $node $ns $rels $html }
        if ($node.LocalName -eq 'r') {
            $vertical = $node.SelectSingleNode('./w:rPr/w:vertAlign/@w:val', $ns).Value
            if ($vertical -eq 'superscript') { $html = "<sup>$html</sup>" }
            if ($vertical -eq 'subscript') { $html = "<sub>$html</sub>" }
            if (Test-WordFormatting ($node.SelectSingleNode('./w:rPr/w:strike', $ns))) { $html = "<s>$html</s>" }
        }
        return $html
    }
    if ($node.LocalName -eq 'AlternateContent') {
        $html = ''
        $branch = Get-CompatibilityBranch $node
        if (-not $branch) { throw 'Code compatibility content has no supported branch.' }
        foreach ($child in $branch.ChildNodes) { $html += Get-AnnotatedCodeHtml $child $ns $rels }
        return $html
    }
    return (Escape-Html (Get-CodeBlockText $node $ns)).Replace("`t", '&#9;')
}

function Get-CodeLanguageMarker($paragraph, $ns, [string]$text) {
    $style = $paragraph.SelectSingleNode('./w:pPr/w:pStyle/@w:val', $ns).Value
    $alignment = $paragraph.SelectSingleNode('./w:pPr/w:jc/@w:val', $ns).Value
    # Existing notes use separate right-aligned labels. New documents may use a
    # dedicated style. A final line containing C/SQL/etc. alone is still code.
    if ($style -ne 'CodeLanguage' -and $alignment -ne 'right') { return '' }
    if ($text.Trim().ToUpper() -in @('C#', 'CSHARP', 'JAVA', 'JAV', 'C', 'C++', 'CPP', 'PYTHON', 'PY', 'SQL', 'BASH', 'SH', 'PSEUDOCODE', 'XML', 'HTML', 'JAVASCRIPT', 'JS', 'JSON')) {
        return $text.Trim()
    }
    return ''
}

function Detect-Language([string]$rawCode, [string]$langMarker) {
    $m = if ($langMarker) { $langMarker.Trim().ToUpper() } else { "" }
    if ($m -eq 'PSEUDOCODE') { return @{ Prism = 'none'; Display = 'Pseudocode' } }
    if ($m -in @('XML', 'HTML')) { return @{ Prism = 'markup'; Display = $m } }
    if ($m -in @('JAVASCRIPT', 'JS')) { return @{ Prism = 'javascript'; Display = 'JavaScript' } }
    if ($m -eq 'JSON') { return @{ Prism = 'json'; Display = 'JSON' } }
    if ($m -eq "C#" -or $m -eq "CSHARP") { return @{ Prism = "csharp"; Display = "C#" } }
    if ($m -eq "JAVA" -or $m -eq "JAV") { return @{ Prism = "java"; Display = "Java" } }
    if ($m -eq "C") { return @{ Prism = "c"; Display = "C" } }
    if ($m -eq "C++" -or $m -eq "CPP") { return @{ Prism = "cpp"; Display = "C++" } }
    if ($m -eq "PYTHON" -or $m -eq "PY") { return @{ Prism = "python"; Display = "Python" } }
    if ($m -eq "SQL") { return @{ Prism = "sql"; Display = "SQL" } }
    if ($m -eq "BASH" -or $m -eq "SH") { return @{ Prism = "bash"; Display = "Bash" } }
    
    # Auto-detection from code content
    if ($rawCode -match 'using System;' -or $rawCode -match '\{ get; set; \}' -or $rawCode -match 'Console\.Write' -or $rawCode -match '\bnamespace\b') {
        return @{ Prism = "csharp"; Display = "C#" }
    }
    if ($rawCode -match 'System\.out\.' -or $rawCode -match 'public static void main' -or $rawCode -match '\bextends\b' -or $rawCode -match '\bimplements\b' -or $rawCode -match '\bboolean\b' -or $rawCode -match '@Override' -or $rawCode -match '@Test') {
        return @{ Prism = "java"; Display = "Java" }
    }
    if ($rawCode -match '#include' -or $rawCode -match 'printf\(' -or $rawCode -match 'scanf\(' -or $rawCode -match 'malloc\(') {
        return @{ Prism = "c"; Display = "C" }
    }
    if ($rawCode -match 'std::' -or $rawCode -match 'cout\s*<<' -or $rawCode -match 'cin\s*>>' -or $rawCode -match '\btemplate\s*<') {
        return @{ Prism = "cpp"; Display = "C++" }
    }
    if ($rawCode -match 'def \w+\(' -or $rawCode -match 'import \w+' -or $rawCode -match 'print\(') {
        return @{ Prism = "python"; Display = "Python" }
    }
    return @{ Prism = "java"; Display = "Java" }
}

function Convert-CodeParagraphsToHtml([object[]]$paragraphs) {
    # Work on a local array; rendering must not consume the caller's records.
    [object[]]$records = @($paragraphs)
    if ($records.Count -eq 0) { return "" }
    $marker = ""
    if ($records.Count -gt 1) {
        $last = $records[$records.Count - 1]
        if ($last.Marker) {
            $marker = $last.Marker
            $records = $records[0..($records.Count - 2)]
        }
    }
    $hasMath = @($records | Where-Object HasMath).Count -gt 0
    # Links preserve the exact copy payload. Equations still need the separate
    # non-copyable layout because their structure cannot be copied as text.
    $encoded = (($records | ForEach-Object {
        if ($_.Html) { $_.Html }
        else { (Escape-Html $_.Text).Replace("`t", '&#9;') }
    }) -join "`n").Trim("`r", "`n")
    $encoded = Protect-CodeTrailingSpaces $encoded
    $codeText = (($records | ForEach-Object Text) -join "`n").Trim("`r", "`n")
    if (-not $codeText.Trim()) {
        return ""
    }
    $langInfo = Detect-Language $codeText $marker
    $displayLang = Escape-Html $(if ($marker) { $marker } else { $langInfo.Display })
    $prismLang = $langInfo.Prism
    if ($hasMath) {
        # Syntax highlighting rewrites textContent and would erase OMML
        # structure. A plain-text copy button would also flatten the math.
        return @"
<div class="code-container">
  <div class="code-header"><span class="code-lang">$displayLang · Math annotations</span></div>
  <pre><code class="math-annotated-code">$encoded</code></pre>
</div>
"@
    }
    
    return @"

<div class="code-container">
  <div class="code-header">
    <span class="code-lang">$displayLang</span>
    <button class="btn-copy" type="button" aria-label="Copy code">
      <span class="copy-text">Copy</span>
    </button>
  </div>
  <pre class="line-numbers"><code class="language-$prismLang">$encoded</code></pre>
</div>

"@
}
