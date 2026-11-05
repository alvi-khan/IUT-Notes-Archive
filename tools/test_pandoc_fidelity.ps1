param(
    [string]$PandocPath = 'pandoc',
    [string]$ReportDir = (Join-Path (Split-Path $PSScriptRoot -Parent) '.pandoc-review'),
    [string]$CourseId,
    [ValidateRange(0, 2147483647)][int]$Limit = 0,
    [switch]$ReuseReferences
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem
$repo = Split-Path $PSScriptRoot -Parent
$pandoc = (Get-Command $PandocPath -ErrorAction Stop).Source
$report = [IO.Path]::GetFullPath($ReportDir)
$docs = [IO.Path]::GetFullPath((Join-Path $repo 'docs'))
if ($report -eq $docs -or $report.StartsWith($docs + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
    throw 'Review output must be outside the published docs directory.'
}
if ($report -eq $repo) { throw 'Choose a separate review directory, not the repository root.' }
[IO.Directory]::CreateDirectory($report) | Out-Null
$config = Get-Content (Join-Path $PSScriptRoot 'site.config.json') -Raw | ConvertFrom-Json
$records = [Collections.Generic.List[object]]::new()
foreach ($course in $config.courses | Where-Object { -not $CourseId -or $_.id -eq $CourseId }) {
    if ($course.id -notmatch '^[a-z0-9-]+$') { throw 'Unsafe course output identifier.' }
    $hubDir = Join-Path $docs "courses/$($course.id)"
    $hub = [IO.File]::ReadAllText((Join-Path $hubDir 'index.html'))
    foreach ($item in [regex]::Matches($hub, '<li\b[^>]*>([\s\S]*?)</li>')) {
        $page = [regex]::Match($item.Value, 'href="(notes/[^"#]+\.html)"').Groups[1].Value
        $raw = [regex]::Match($item.Value, 'href="(https://raw[^"#]+\.docx)"').Groups[1].Value
        if (-not $page -or -not $raw) { continue }
        if (-not $raw.StartsWith($config.sourceBaseUrl, [StringComparison]::Ordinal)) { throw "Unexpected source URL: $raw" }
        $relative = [Uri]::UnescapeDataString($raw.Substring($config.sourceBaseUrl.Length))
        $source = [IO.Path]::GetFullPath((Join-Path $repo $relative))
        if (-not $source.StartsWith($repo + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) { throw 'Source escapes repository.' }
        $directory = Join-Path $report ($course.id + '/' + [IO.Path]::GetFileNameWithoutExtension($page))
        [IO.Directory]::CreateDirectory($directory) | Out-Null
        $zip = [IO.Compression.ZipFile]::OpenRead($source)
        try {
            $reader = [IO.StreamReader]::new($zip.GetEntry('word/document.xml').Open())
            try { [IO.File]::WriteAllText((Join-Path $directory 'source.xml'), $reader.ReadToEnd()) } finally { $reader.Dispose() }
        } finally { $zip.Dispose() }
        $records.Add([pscustomobject]@{
            course = $course.id; source = $source; sourceRelative = $relative
            current = Join-Path $hubDir $page; directory = $directory
            sourceHash = (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash
        })
        if ($Limit -gt 0 -and $records.Count -ge $Limit) { break }
    }
    if ($Limit -eq 0) {
        $listed = @($records | Where-Object course -eq $course.id | ForEach-Object source)
        $sourceDirectory = Join-Path $repo $course.sourcePath
        foreach ($file in Get-ChildItem -LiteralPath $sourceDirectory -Recurse -File -Filter '*.docx') {
            if ('Notes' -in ([IO.Path]::GetRelativePath($sourceDirectory, $file.DirectoryName) -split '[/\\]') -and $file.FullName -notin $listed) {
                throw "Source note has no published HTML listing: $($file.FullName)"
            }
        }
    }
    if ($Limit -gt 0 -and $records.Count -ge $Limit) { break }
}
if (-not $records.Count) { throw 'No published notes matched the selection.' }
$plan = @{ pandoc = $pandoc; records = @($records.ToArray()); reuse = [bool]$ReuseReferences }
$planPath = Join-Path $report 'plan.json'
[IO.File]::WriteAllText($planPath, (ConvertTo-Json -InputObject $plan -Depth 8))
& node (Join-Path $PSScriptRoot 'compare_pandoc.mjs') $planPath
if ($LASTEXITCODE -ne 0) { throw 'Pandoc audit could not complete. See the report and diagnostics.' }
