param([string]$HtmlOutput)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'docx_converter.ps1')
function Assert($condition, [string]$message) { if (-not $condition) { throw $message } }
function Render([string]$content) {
    [xml]$xml = '<m:oMath xmlns:m="http://schemas.openxmlformats.org/officeDocument/2006/math" xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">' + $content + '</m:oMath>'
    $ns = [Xml.XmlNamespaceManager]::new($xml.NameTable)
    $ns.AddNamespace('m', $xml.DocumentElement.NamespaceURI)
    $ns.AddNamespace('w', 'http://schemas.openxmlformats.org/wordprocessingml/2006/main')
    return Convert-MathNode $xml.DocumentElement $ns
}
$paired = Render '<m:sSubSup><m:e><m:r><m:t>A</m:t></m:r></m:e><m:sub><m:r><m:t>long</m:t></m:r></m:sub><m:sup><m:r><m:t>2</m:t></m:r></m:sup></m:sSubSup>'
Assert ($paired.Contains('A<span class="math-scripts"><sub>long</sub><sup>2</sup></span>')) 'Simultaneous scripts must share a column.'
$marked = Render '<m:r><w:rPr><w:color w:val="2ACA7C"/><w:u w:val="single"/></w:rPr><m:t>a</m:t><w:softHyphen/><w:lastRenderedPageBreak/><m:t>b</m:t></m:r>'
Assert ($marked.Contains('<u><span style="color:#2ACA7C;">a&#173;b</span></u>')) 'Equation colour, underline, or hyphen was lost.'
$failed = $false
try { Render '<m:r><m:t>X</m:t><w:drawing/></m:r>' } catch { $failed = $_.Exception.Message.Contains('Unsupported equation run content') }
Assert $failed 'An unsupported object in a math run was silently dropped.'
$crossed = Render '<m:r><w:rPr><w:strike/></w:rPr><m:t>incorrect</m:t></m:r><m:r><w:rPr><w:strike w:val="0"/></w:rPr><m:t>correct</m:t></m:r><m:d><m:dPr><m:ctrlPr><w:rPr><w:strike/></w:rPr></m:ctrlPr></m:dPr><m:e><m:r><m:t>x</m:t></m:r></m:e></m:d>'
Assert ($crossed.Contains('<s>incorrect</s>correct<s>(x)</s>')) 'Crossed-out equation text or delimiters became valid-looking mathematics.'
$arguments = '<m:sub><m:r><m:t>LOWER</m:t></m:r></m:sub><m:sup><m:r><m:t>UPPER</m:t></m:r></m:sup><m:e><m:f><m:num><m:r><m:t>dx</m:t></m:r></m:num><m:den><m:sSup><m:e><m:r><m:t>x</m:t></m:r></m:e><m:sup><m:r><m:t>2</m:t></m:r></m:sup></m:sSup></m:den></m:f></m:e>'
$integral = Render ('<m:nary>' + $arguments + '</m:nary>')
Assert ($integral.Contains('math-nary-subSup') -and (Get-HtmlText $integral).StartsWith('∫')) 'An omitted n-ary character must produce an integral.'
Assert ($integral.Contains('math-nary-lower">LOWER') -and $integral.Contains('math-nary-upper">UPPER') -and $integral.Contains('x<sup>2</sup>')) 'Integral limits or nested operands were lost.'
$summation = Render ('<m:nary><m:naryPr><m:chr m:val="∑"/><m:limLoc m:val="undOvr"/></m:naryPr>' + $arguments + '</m:nary>')
Assert ($summation.Contains('math-nary-undOvr') -and (Get-HtmlText $summation).StartsWith('∑')) 'Summation character or limit placement changed.'
foreach ($symbol in @('∏', '∮', '⋃', '⨁', '&lt;')) {
    $html = Render ('<m:nary><m:naryPr><m:chr m:val="' + $symbol + '"/><m:limLoc m:val="subSup"/></m:naryPr>' + $arguments + '</m:nary>')
    Assert ((Get-HtmlText $html).StartsWith([Net.WebUtility]::HtmlDecode($symbol))) 'An explicit n-ary symbol changed.'
}
foreach ($value in @('1', 'true', 'on', '')) {
    $attribute = if ($value) { ' m:val="' + $value + '"' } else { '' }
    $html = Render ('<m:nary><m:naryPr><m:subHide' + $attribute + '/><m:supHide' + $attribute + '/></m:naryPr>' + $arguments + '</m:nary>')
    Assert (-not $html.Contains('LOWER') -and -not $html.Contains('UPPER') -and $html.Contains('dx')) 'Hidden limits were displayed or the integrand disappeared.'
}
foreach ($value in @('0', 'false', 'off')) {
    $html = Render ('<m:nary><m:naryPr><m:subHide m:val="' + $value + '"/><m:supHide m:val="' + $value + '"/></m:naryPr>' + $arguments + '</m:nary>')
    Assert ($html.Contains('LOWER') -and $html.Contains('UPPER')) 'Explicit false hide flags removed visible limits.'
}
$html = Render ('<m:nary><m:naryPr><m:chr/><m:limLoc/></m:naryPr>' + $arguments + '</m:nary>')
Assert (-not (Get-HtmlText $html).Contains('∫') -and $html.Contains('math-nary-undOvr')) 'Explicitly absent operator or empty limit-location defaults were ignored.'
$radical = '<m:rad><m:radPr>{0}</m:radPr><m:deg><m:r><m:t>3</m:t></m:r></m:deg><m:e><m:r><m:t>x</m:t></m:r></m:e></m:rad>'
foreach ($flag in @('<m:degHide/>', '<m:degHide m:val="1"/>', '<m:degHide m:val="true"/>', '<m:degHide m:val="on"/>')) {
    Assert ((Render ($radical -f $flag)) -ceq '<span class="math-inline">&radic;(x)</span>') 'A hidden radical degree became visible.'
}
foreach ($flag in @('', '<m:degHide m:val="0"/>', '<m:degHide m:val="false"/>', '<m:degHide m:val="off"/>')) {
    Assert ((Render ($radical -f $flag)) -ceq '<span class="math-inline"><sup>3</sup>&radic;(x)</span>') 'A visible radical degree disappeared.'
}
$failed = $false
try { Render ('<m:nary><m:naryPr><m:limLoc m:val="invalid"/></m:naryPr>' + $arguments + '</m:nary>') } catch { $failed = $_.Exception.Message.Contains('Unsupported n-ary limit location') }
Assert $failed 'An unknown limit location was silently accepted.'
$reaction = Render '<m:box><m:boxPr><m:opEmu m:val="1"/></m:boxPr><m:e><m:groupChr><m:groupChrPr><m:chr m:val="→"/></m:groupChrPr><m:e><m:sSup><m:e><m:r><m:t>H</m:t></m:r></m:e><m:sup><m:r><m:t>+</m:t></m:r></m:sup></m:sSup></m:e></m:groupChr></m:e></m:box>'
Assert ($reaction.Contains('H<sup>+</sup>') -and $reaction.Contains('math-group-bot') -and (Get-HtmlText $reaction).Contains('→')) 'An annotated reaction lost its arrow or catalyst charge.'
$groupDefault = Render '<m:groupChr><m:e><m:r><m:t>x+y</m:t></m:r></m:e></m:groupChr>'
Assert ($groupDefault.Contains('math-group-bot') -and (Get-HtmlText $groupDefault).Contains('⏟')) 'Default grouping character changed.'
$groupTop = Render '<m:groupChr><m:groupChrPr><m:chr m:val="⏞"/><m:pos m:val="top"/></m:groupChrPr><m:e><m:r><m:t>x+y</m:t></m:r></m:e></m:groupChr>'
Assert ($groupTop.Contains('math-group-top') -and (Get-HtmlText $groupTop).Contains('⏞')) 'Above-expression grouping character changed.'

$examples = @{ paired = $paired }
$base = '<m:e><m:r><m:t>xy</m:t></m:r></m:e>'
foreach ($case in @(@('', 'ˆ'), @('⃗', '→'), @('̇', '˙'), @('̅', '¯'), @('̃', '˜'))) {
    $property = if ($case[0]) { '<m:accPr><m:chr m:val="' + $case[0] + '"/></m:accPr>' } else { '' }
    $html = Render ('<m:acc>' + $property + $base + '</m:acc>')
    Assert ((Get-HtmlText $html).Contains($case[1]) -and $html.Contains('math-accent-body">xy')) 'An accent or part of its base disappeared.'
    if (-not $case[0]) { $examples.accent = $html }
    if ($case[0] -eq '̅') { $examples.overline = $html }
}
$emptyAccent = Render ('<m:acc><m:accPr><m:chr/></m:accPr>' + $base + '</m:acc>')
Assert ((Get-HtmlText $emptyAccent) -ceq 'xy') 'An explicitly absent accent was replaced by a hat.'
$failed = $false
try { Render ('<m:acc><m:accPr><m:chr m:val="unsupported"/></m:accPr>' + $base + '</m:acc>') } catch { $failed = $_.Exception.Message.Contains('Unsupported equation accent') }
Assert $failed 'An unknown accent was silently omitted.'
foreach ($position in @('top', 'bot')) {
    $html = Render ('<m:bar><m:barPr><m:pos m:val="' + $position + '"/></m:barPr>' + $base + '</m:bar>')
    Assert ($html.Contains("math-bar-$position") -and (Get-HtmlText $html) -ceq 'xy') 'An equation bar changed its base or position.'
    $examples["bar$position"] = $html
}
foreach ($type in @('limLow', 'limUpp')) {
    $html = Render ('<m:' + $type + '><m:e><m:r><m:t>lim</m:t></m:r></m:e><m:lim><m:r><m:t>x→0</m:t></m:r></m:lim></m:' + $type + '>')
    Assert ($html.Contains("math-$type") -and (Get-HtmlText $html).Contains('x→0')) 'A limit expression lost its condition.'
    $examples[$type] = $html
}
$examples.prescript = Render '<m:sPre><m:sub><m:r><m:t>6</m:t></m:r></m:sub><m:sup><m:r><m:t>14</m:t></m:r></m:sup><m:e><m:r><m:t>C</m:t></m:r></m:e></m:sPre>'
Assert ($examples.prescript.Contains('math-prescript-lower">6') -and $examples.prescript.Contains('math-prescript-upper">14') -and $examples.prescript.Contains('math-prescript-body">C')) 'Prescripts lost isotope numbers or their base.'
$examples.matrix = Render '<m:m><m:mr><m:e><m:r><m:t>1</m:t></m:r></m:e><m:e><m:r><m:t>2</m:t></m:r></m:e></m:mr><m:mr><m:e><m:r><m:t>3</m:t></m:r></m:e><m:e><m:f><m:num><m:r><m:t>4</m:t></m:r></m:num><m:den><m:r><m:t>5</m:t></m:r></m:den></m:f></m:e></m:mr></m:m>'
Assert ([regex]::Matches($examples.matrix, 'class="math-matrix-row"').Count -eq 2 -and [regex]::Matches($examples.matrix, 'class="math-matrix-cell"').Count -eq 4 -and $examples.matrix.Contains('math-frac')) 'Matrix dimensions or nested cell content changed.'
$examples.eqArray = Render '<m:eqArr><m:e><m:r><m:t>a=b</m:t></m:r></m:e><m:e><m:r><m:t>c=d</m:t></m:r></m:e></m:eqArr>'
Assert ([regex]::Matches($examples.eqArray, 'class="math-equation-row"').Count -eq 2) 'Equation-array row boundaries disappeared.'
$html = Render '<m:r><m:t>a</m:t></m:r><w:bookmarkStart w:id="1" w:name="equation"/><m:r><m:t>+b</m:t></m:r><w:bookmarkEnd w:id="1"/>'
Assert ((Get-HtmlText $html) -ceq 'a+b') 'Word bookmark metadata changed equation content.'
$examples.linearFraction = Render '<m:f><m:fPr><m:type m:val="lin"/></m:fPr><m:num><m:r><m:t>1</m:t></m:r></m:num><m:den><m:r><m:t>2</m:t></m:r></m:den></m:f>'
Assert ((Get-HtmlText $examples.linearFraction) -ceq '1/2' -and $examples.linearFraction.Contains('math-linear-frac') -and -not $examples.linearFraction.Contains('class="math-frac"')) 'A linear fraction lost its slash or became a stacked fraction.'
[xml]$annotated = '<w:p xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:m="http://schemas.openxmlformats.org/officeDocument/2006/math"><w:r><w:t>f();</w:t><w:br/><w:tab/><w:t xml:space="preserve">// </w:t></w:r><m:oMathPara><m:oMath><m:sSub><m:e><m:r><m:t>c</m:t></m:r></m:e><m:sub><m:r><m:t>1</m:t></m:r></m:sub></m:sSub></m:oMath></m:oMathPara><w:r><w:t xml:space="preserve"> &lt;n</w:t></w:r></w:p>'
$annotatedNs = [Xml.XmlNamespaceManager]::new($annotated.NameTable)
$annotatedNs.AddNamespace('w', 'http://schemas.openxmlformats.org/wordprocessingml/2006/main')
$annotatedNs.AddNamespace('m', 'http://schemas.openxmlformats.org/officeDocument/2006/math')
$annotatedHtml = Get-AnnotatedCodeHtml $annotated.DocumentElement $annotatedNs
Assert ($annotatedHtml.StartsWith("f();`n&#9;// ") -and $annotatedHtml.Contains('c<sub>1</sub>') -and $annotatedHtml.EndsWith(' &lt;n') -and -not $annotatedHtml.Contains('<div')) 'Annotated code changed whitespace, equations, escaping, or valid inline nesting.'
$examples.annotated = '<pre><code class="math-annotated-code">' + $annotatedHtml + '</code></pre>'
$records = @(
    [pscustomobject]@{ Text = 'f();'; Marker = ''; HasMath = $false; Html = '' },
    [pscustomobject]@{ Text = '// c1'; Marker = ''; HasMath = $true; Html = '// <span class="math-inline">c<sub>1</sub></span>' },
    [pscustomobject]@{ Text = 'C'; Marker = 'C'; HasMath = $false; Html = '' }
)
$rendered = Convert-CodeParagraphsToHtml $records
Assert ($rendered -ceq (Convert-CodeParagraphsToHtml $records) -and $records.Count -eq 3 -and $records[-1].Marker -ceq 'C') 'Rendering consumed or mutated code records, making repeated builds differ.'
Assert ($rendered.Contains('C · Math annotations') -and $rendered.Contains('c<sub>1</sub>') -and -not $rendered.Contains('btn-copy')) 'Independent code rendering changed annotations or copy behaviour.'
Assert ((Convert-CodeParagraphsToHtml @()) -ceq '') 'An empty code block emitted markup.'
foreach ($codes in @(@('F0DF', 'F0E0'), @('00DF', '00E0'))) {
    [xml]$symbols = '<w:p xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:r><w:t>a</w:t><w:sym w:font="Wingdings" w:char="' + $codes[0] + '"/><w:t>b</w:t><w:sym w:font="Wingdings" w:char="' + $codes[1] + '"/><w:t>c</w:t></w:r></w:p>'
    Assert ((Get-CodeBlockText $symbols.DocumentElement $annotatedNs) -ceq 'a←b→c') 'Wingdings arrow direction or code source order changed.'
    Assert ((Convert-ParagraphRuns $symbols.DocumentElement $annotatedNs @{} '' $null '') -ceq 'a←b→c') 'Wingdings arrows were lost in prose.'
}

$chemistry = Join-Path (Split-Path $PSScriptRoot -Parent) 'Semester 02/CHEM 4241 (Chemistry)/Notes/Chemical Kinetics.docx'
$count = 0
$zip = [IO.Compression.ZipFile]::OpenRead($chemistry)
try {
    $reader = [IO.StreamReader]::new($zip.GetEntry('word/document.xml').Open())
    try { [xml]$document = $reader.ReadToEnd() } finally { $reader.Dispose() }
    $ns = [Xml.XmlNamespaceManager]::new($document.NameTable)
    $ns.AddNamespace('m', 'http://schemas.openxmlformats.org/officeDocument/2006/math')
    foreach ($node in $document.SelectNodes('//m:nary', $ns)) {
        $html = Convert-MathNode $node $ns
        Assert ((Get-HtmlText $html).StartsWith('∫')) 'Chemical Kinetics lost its default integral symbol.'
        Assert ($html.Contains('math-nary-body')) 'Chemical Kinetics lost its integrand.'
        $count++
    }
    $equations = $document.SelectNodes('//m:oMath[not(ancestor::m:oMath)]', $ns)
    foreach ($node in $equations) { $null = Convert-MathNode $node $ns }
} finally { $zip.Dispose() }
Assert ($count -gt 0) 'No Chemical Kinetics equations were checked.'
if ($HtmlOutput) {
    $css = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../docs/assets/css/style.css'))
    $cssText = [IO.File]::ReadAllText($css)
    $moreExamples = ($examples.GetEnumerator() | ForEach-Object { '<div id="' + $_.Key + '">' + $_.Value + '</div>' }) -join ''
    [IO.File]::WriteAllText($HtmlOutput, "<!doctype html><html><head><meta name=`"viewport`" content=`"width=device-width, initial-scale=1`"><style>$cssText</style></head><body><div id=`"integral`">$integral</div><div id=`"summation`">$summation</div><div id=`"reaction`">$reaction</div><div id=`"groupTop`">$groupTop</div>$moreExamples</body></html>")
}
Write-Host "Math structure checks passed: accents, bars, matrices, limits, prescripts, equation arrays, linear fractions, n-ary operators, $count integrals and all $($equations.Count) Chemical Kinetics equations."
