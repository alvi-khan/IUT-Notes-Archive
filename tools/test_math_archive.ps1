# Preflight every archived equation without publishing pages or invoking Word.
# This catches unsupported nested structures in a single run instead of making
# users discover them one at a time during a full site build.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'docx_converter.ps1')
. (Join-Path $PSScriptRoot 'site_sources.ps1')
$repo = Split-Path $PSScriptRoot -Parent
$failures = @{}
$count = 0
$documents = 0
foreach ($semester in Get-ChildItem -LiteralPath $repo -Directory -Filter 'Semester *') {
    foreach ($file in Get-CourseNoteFiles $semester.FullName) {
        $zip = [IO.Compression.ZipFile]::OpenRead($file.FullName)
        try {
            $reader = [IO.StreamReader]::new($zip.GetEntry('word/document.xml').Open())
            try { [xml]$xml = $reader.ReadToEnd() } finally { $reader.Dispose() }
            $ns = [Xml.XmlNamespaceManager]::new($xml.NameTable)
            $ns.AddNamespace('m', 'http://schemas.openxmlformats.org/officeDocument/2006/math')
            $ns.AddNamespace('w', 'http://schemas.openxmlformats.org/wordprocessingml/2006/main')
            foreach ($node in $xml.SelectNodes('//m:oMath[not(ancestor::m:oMath)]', $ns)) {
                try { $null = Convert-MathNode $node $ns; $count++ }
                catch {
                    $key = $_.Exception.Message
                    if (-not $failures.ContainsKey($key)) { $failures[$key] = @{ Count = 0; File = [IO.Path]::GetRelativePath($repo, $file.FullName) } }
                    $failures[$key].Count++
                }
            }
            $documents++
        } finally { $zip.Dispose() }
    }
}
if ($failures.Count) {
    foreach ($entry in $failures.GetEnumerator()) { Write-Host "$($entry.Value.Count) equation(s): $($entry.Key) First source: $($entry.Value.File)" }
    throw 'Archive equation preflight failed.'
}
Write-Host "Archive equation preflight passed: $count equations across $documents DOCX files."
