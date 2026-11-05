param([switch]$Browser)
$ErrorActionPreference = 'Stop'
foreach ($script in @('verify_site.ps1', 'test_source_coverage.ps1', 'test_content_fidelity.ps1', 'test_site.ps1', 'test_build.ps1', 'test_publication.ps1', 'test_word_diagrams.ps1', 'test_math.ps1', 'test_math_archive.ps1')) {
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot $script)
    if ($LASTEXITCODE -ne 0) { throw "Failed: $script" }
}
foreach ($script in @('test_search.mjs', 'test_navigation.mjs', 'test_modals.mjs', 'test_highlighting.mjs')) {
    & node (Join-Path $PSScriptRoot $script)
    if ($LASTEXITCODE -ne 0) { throw "Failed: $script" }
}
if ($Browser) {
    & node (Join-Path $PSScriptRoot 'test_browser.mjs')
    if ($LASTEXITCODE -ne 0) { throw 'Browser checks failed.' }
    & node (Join-Path $PSScriptRoot 'test_math_browser.mjs')
    if ($LASTEXITCODE -ne 0) { throw 'Math browser checks failed.' }
    & node (Join-Path $PSScriptRoot 'test_content_browser.mjs')
    if ($LASTEXITCODE -ne 0) { throw 'Content browser checks failed.' }
}
