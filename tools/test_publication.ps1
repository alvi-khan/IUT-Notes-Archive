<# Real filesystem failures must restore bytes, not just avoid publishing conversion errors. #>
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'site_build.ps1')
function Assert($condition, [string]$message) { if (-not $condition) { throw $message } }
function Snapshot([string]$root) {
    return (@(Get-ChildItem -LiteralPath $root -Recurse -File | Sort-Object FullName | ForEach-Object {
        [System.IO.Path]::GetRelativePath($root, $_.FullName) + ':' + (Get-FileHash -LiteralPath $_.FullName).Hash
    }) -join "`n")
}
$tempRoot = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath()).TrimEnd('\', '/')
$fixture = [System.IO.Path]::GetFullPath((Join-Path $tempRoot ('iut-publication-tests-' + [guid]::NewGuid().ToString('N'))))
Assert ((Split-Path $fixture -Parent) -eq $tempRoot -and (Split-Path $fixture -Leaf) -match '^iut-publication-tests-[a-f0-9]{32}$') 'Unsafe publication fixture directory.'
[System.IO.Directory]::CreateDirectory($fixture) | Out-Null
try {
    foreach ($failure in @('page', 'manifest', 'redirect', 'success')) {
        $case = Join-Path $fixture $failure
        $stage = Join-Path $case 'staged'
        $published = Join-Path $case 'publication'
        $destination = Join-Path $published 'docs'
        foreach ($directory in @($stage, $destination, (Join-Path $stage 'new'))) { [System.IO.Directory]::CreateDirectory($directory) | Out-Null }
        foreach ($name in @('a.html', 'z.html')) {
            Set-Content -LiteralPath (Join-Path $stage $name) -Value "NEW $name"
            Set-Content -LiteralPath (Join-Path $destination $name) -Value "OLD $name"
        }
        Set-Content -LiteralPath (Join-Path $stage 'new/page.html') -Value 'New page'
        Set-Content -LiteralPath (Join-Path $destination 'obsolete.html') -Value 'Restore this deleted page'
        Set-Content -LiteralPath (Join-Path $destination 'manual.txt') -Value 'Preserve this hand-authored asset'
        Set-Content -LiteralPath (Join-Path $destination 'generated-files.json') -Value '["a.html","z.html","obsolete.html"]'
        Set-Content -LiteralPath (Join-Path $published 'index.html') -Value 'Old redirect'
        $before = Snapshot $published
        $lockedPath = switch ($failure) {
            'page' { Join-Path $destination 'z.html' }
            'manifest' { Join-Path $destination 'generated-files.json' }
            'redirect' { Join-Path $published 'index.html' }
        }
        $lock = if ($lockedPath) { [System.IO.File]::Open($lockedPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read) }
        $caught = $null
        try {
            try { Publish-GeneratedSite $stage $destination -RootRedirectHtml 'New redirect' }
            catch { $caught = $_.Exception.Message }
            if ($failure -ne 'success') {
                Assert ($null -ne $caught) "Expected an I/O failure while publishing $failure."
                Assert ($caught.Contains($lockedPath)) "Publication failed for an unexpected reason: $caught"
                Assert ((Snapshot $published) -ceq $before) "Failed $failure publication did not restore every original file and manifest."
                Assert (-not (Test-Path -LiteralPath (Join-Path $destination 'new'))) 'Rollback left newly created output directories behind.'
            } else {
                Assert (-not $caught) "Successful publication failed: $caught"
                Assert ((Get-Content -LiteralPath (Join-Path $destination 'a.html') -Raw).Trim() -ceq 'NEW a.html') 'New page was not published.'
                Assert (-not (Test-Path -LiteralPath (Join-Path $destination 'obsolete.html'))) 'Obsolete page survived successful publication.'
                Assert (Test-Path -LiteralPath (Join-Path $destination 'new/page.html')) 'New nested output was not published.'
                Assert ((Get-Content -LiteralPath (Join-Path $published 'index.html') -Raw).Trim() -ceq 'New redirect') 'Redirect was not committed.'
                Assert ((Get-Content -LiteralPath (Join-Path $destination 'manual.txt') -Raw).Trim() -ceq 'Preserve this hand-authored asset') 'Publication changed an unowned file.'
                $manifest = @(Get-Content -LiteralPath (Join-Path $destination 'generated-files.json') -Raw | ConvertFrom-Json)
                Assert (($manifest -join ',') -ceq 'a.html,new/page.html,z.html') 'Manifest does not match successful publication.'
            }
        } finally { if ($lock) { $lock.Dispose() } }
    }
} finally { Remove-Item -LiteralPath $fixture -Recurse -Force }
Write-Host 'Publication rollback passed for locked pages, manifest commit, and root redirect; successful publication preserves unowned files.'
