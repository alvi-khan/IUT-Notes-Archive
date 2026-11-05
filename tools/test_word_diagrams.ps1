param([switch]$Word)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'docx_converter.ps1')
function Assert($condition, [string]$message) { if (-not $condition) { throw $message } }
$tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\', '/')
$fixture = Join-Path $tempRoot ('iut-diagram-tests-' + [guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($fixture) | Out-Null
$renderer = ${function:Export-WordDiagram}
try {
    # The normal suite tests conversion without Office. The optional -Word pass
    # exercises the actual renderer against every legacy picture in the archive.
    function Export-WordDiagram($picture, $zip, [string]$target) {
        [IO.File]::WriteAllBytes($target, @(1, 2, 3))
        return @{ Width = 200; Height = 100 }
    }
    [xml]$xml = '<w:p xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:v="urn:schemas-microsoft-com:vml" xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006"><w:r><w:rPr><w:b/></w:rPr><w:t>Before</w:t><mc:AlternateContent><mc:Fallback><w:pict><v:shape><v:textbox><w:txbxContent><w:p><w:r><w:t>Label &lt;A&gt;</w:t></w:r></w:p></w:txbxContent></v:textbox></v:shape></w:pict></mc:Fallback></mc:AlternateContent><w:t>After</w:t></w:r></w:p>'
    $ns = [Xml.XmlNamespaceManager]::new($xml.NameTable)
    $ns.AddNamespace('w', 'http://schemas.openxmlformats.org/wordprocessingml/2006/main')
    $html = Format-ParagraphHtml (Convert-ParagraphRuns $xml.DocumentElement $ns @{} '../images/note-01' $null $fixture)
    Assert ($html -match '^<p><strong>Before</strong></p><figure.*</figure><p><strong>After</strong></p>$') 'Legacy diagrams changed source order or produced invalid block nesting.'
    Assert ($html.Contains('alt="Label &lt;A&gt;"') -and $html.Contains('width="200" height="100"')) 'Diagram accessibility text or dimensions were lost.'
    Assert (@(Get-ChildItem -LiteralPath $fixture -Filter 'legacy-*.png').Count -eq 1) 'Legacy output was not extracted.'
    # Native charts use the same whole-object renderer, but missing chart parts
    # must still fail rather than asking Word to render a broken placeholder.
    [xml]$chart = '<w:drawing xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:c="http://schemas.openxmlformats.org/drawingml/2006/chart" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><c:chart r:id="chart"/></w:drawing>'
    $ns.AddNamespace('r', 'http://schemas.openxmlformats.org/officeDocument/2006/relationships')
    $package = Join-Path $fixture 'chart.zip'
    $chartZip = [IO.Compression.ZipFile]::Open($package, [IO.Compression.ZipArchiveMode]::Create)
    try {
        $writer = [IO.StreamWriter]::new($chartZip.CreateEntry('word/charts/chart1.xml').Open())
        try { $writer.Write('<chart/>') } finally { $writer.Dispose() }
        $writer = [IO.StreamWriter]::new($chartZip.CreateEntry('word/media/preview.wmf').Open())
        try { $writer.Write('Cached-preview fixture; renderer is mocked in this test.') } finally { $writer.Dispose() }
        $writer = [IO.StreamWriter]::new($chartZip.CreateEntry('word/document.xml').Open())
        try { $writer.Write('<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body><w:p><w:r><w:t>Surrounding note content</w:t></w:r></w:p></w:body></w:document>') } finally { $writer.Dispose() }
        $chartZip.Dispose()
        $chartZip = [IO.Compression.ZipFile]::OpenRead($package)
        $chartHtml = Convert-DrawingNode $chart.DocumentElement $ns @{ chart = 'charts/chart1.xml' } '../images/chart' $chartZip $fixture
        Assert ($chartHtml.Contains('<figure') -and $chartHtml.Contains('../images/chart/legacy-')) 'A native chart bypassed complete-object rendering.'
        foreach ($case in @(@{}, @{ chart = 'charts/missing.xml' })) {
            $failed = $false
            try { Convert-DrawingNode $chart.DocumentElement $ns $case '../images/chart' $chartZip $fixture }
            catch { $failed = $_.Exception.Message -match 'missing embedded relationship|Missing native Word diagram part' }
            Assert $failed 'A missing native chart relationship or part was accepted.'
        }
        [xml]$object = '<w:object xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:v="urn:schemas-microsoft-com:vml" xmlns:o="urn:schemas-microsoft-com:office:office" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><v:shape><v:imagedata r:id="preview"/></v:shape><o:OLEObject ProgID="Unknown" r:id="embedded"/></w:object>'
        $objectHtml = Convert-RunContent $object.DocumentElement $ns @{ preview = 'media/preview.wmf' } '../images/object' $chartZip $fixture
        Assert ($objectHtml.Contains('<figure') -and $objectHtml.Contains('../images/object/legacy-')) 'An embedded object lost its cached preview.'
        $failed = $false
        try { Convert-RunContent $object.DocumentElement $ns @{} '' $chartZip $fixture }
        catch { $failed = $_.Exception.Message.Contains('cached preview relationship') }
        Assert $failed 'An embedded object without a cached preview was accepted.'
        $originalObject = $object.OuterXml
        $isolated = New-WordDiagramDocument $object.DocumentElement $chartZip
        Assert ($isolated.SelectNodes('//*[local-name()="OLEObject"]').Count -eq 0 -and $isolated.SelectNodes('//*[local-name()="imagedata"]').Count -eq 1) 'Diagram isolation retained active OLE content or removed its preview.'
        Assert (-not $isolated.OuterXml.Contains('Surrounding note content') -and $object.OuterXml -ceq $originalObject) 'Diagram isolation changed its source or included unrelated note text.'
        $isolatedPackage = Join-Path $fixture 'isolated.docx'
        Write-WordDiagramPackage $chartZip $isolated $isolatedPackage
        $isolatedZip = [IO.Compression.ZipFile]::OpenRead($isolatedPackage)
        try {
            $roundTrip = Read-WordXmlPart $isolatedZip 'word/document.xml'
            Assert ($roundTrip.OuterXml -ceq $isolated.OuterXml -and $null -ne $isolatedZip.GetEntry('word/media/preview.wmf')) 'Isolated DOCX lost its XML or supporting parts.'
        } finally { $isolatedZip.Dispose() }
        $modernPair = $xml.SelectSingleNode('//*[local-name()="AlternateContent"]')
        $isolatedPair = New-WordDiagramDocument ($modernPair.SelectSingleNode('.//*[local-name()="pict"]')) $chartZip
        Assert ($isolatedPair.SelectNodes('//*[local-name()="AlternateContent"]').Count -eq 1) 'Diagram isolation separated a compatibility representation from its parent pair.'
    } finally { $chartZip.Dispose() }
    # Export inspection is pure file/XML work, so validate its containment and
    # one-image contract without starting Word in the normal regression suite.
    $exportDir = Join-Path $fixture 'diagram_files'
    [IO.Directory]::CreateDirectory($exportDir) | Out-Null
    $exportImage = Join-Path $exportDir 'figure 1.png'
    [IO.File]::WriteAllBytes($exportImage, @(1, 2, 3))
    $exportHtml = Join-Path $fixture 'diagram.html'
    $validImage = '<img width=148 height=153 src="diagram_files/figure%201.png">'
    [IO.File]::WriteAllText($exportHtml, $validImage)
    $export = Get-WordDiagramExport $exportHtml $fixture
    Assert ($export.Path -ceq $exportImage -and $export.DisplayWidth -eq 148) 'Export inspection changed an encoded path or Word display width.'
    foreach ($invalid in @('', ($validImage + $validImage), '<img src="../escape.png">', '<img src="missing.png">')) {
        [IO.File]::WriteAllText($exportHtml, $invalid)
        $failed = $false
        try { $null = Get-WordDiagramExport $exportHtml $fixture } catch { $failed = $true }
        Assert $failed 'An ambiguous, missing or out-of-directory Word export was accepted.'
    }
    $failed = $false
    try { Get-CodeBlockText $xml.DocumentElement $ns } catch { $failed = $_.Exception.Message.Contains('Unsupported Word content') }
    Assert $failed 'Code must not silently turn a picture into copied text.'
    function Export-WordDiagram { throw 'Renderer failed fixture' }
    $failed = $false
    try { Convert-ParagraphRuns $xml.DocumentElement $ns @{} '' $null $fixture } catch { $failed = $_.Exception.Message.Contains('Renderer failed fixture') }
    Assert $failed 'Rendering failure was silently ignored.'
    ${function:Export-WordDiagram} = $renderer
    if ($Word) {
        $repo = Split-Path $PSScriptRoot -Parent
        $count = 0
        foreach ($semester in Get-ChildItem -LiteralPath $repo -Directory -Filter 'Semester *') {
            foreach ($file in Get-ChildItem -LiteralPath $semester.FullName -Recurse -File -Filter '*.docx' | Where-Object { $_.Directory.Name -eq 'Notes' }) {
                $zip = [IO.Compression.ZipFile]::OpenRead($file.FullName)
                try {
                    $reader = [IO.StreamReader]::new($zip.GetEntry('word/document.xml').Open())
                    try { [xml]$document = $reader.ReadToEnd() } finally { $reader.Dispose() }
                    foreach ($picture in $document.SelectNodes('//*[local-name()="pict"]')) {
                        $null = Convert-WordDiagram $picture $zip '../images/test' $fixture
                        $count++
                        Write-Host "Rendered legacy picture $count ($($file.Name))."
                    }
                } finally { $zip.Dispose() }
            }
        }
        Write-Host "Word rendered all $count legacy pictures successfully."
    }
} finally {
    ${function:Export-WordDiagram} = $renderer
    $resolved = [IO.Path]::GetFullPath($fixture)
    Assert ((Split-Path $resolved -Parent) -eq $tempRoot -and (Split-Path $resolved -Leaf) -match '^iut-diagram-tests-[a-f0-9]{32}$') 'Unsafe diagram test cleanup path.'
    Remove-Item -LiteralPath $resolved -Recurse -Force
}
Write-Host 'Legacy picture source order, block nesting, accessibility, extraction, and failure checks passed.'
