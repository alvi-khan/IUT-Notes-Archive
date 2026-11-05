# Generated files are built in isolation first. A conversion error must never
# leave the published tree containing a mix of old and new course pages.
function Read-SiteConfig([string]$path) {
    $config = Get-Content -LiteralPath $path -Raw -Encoding utf8 | ConvertFrom-Json -NoEnumerate
    # Missing configuration must never be interpreted as an intentional empty
    # course list: publication would otherwise prune every existing course.
    if ($config -isnot [pscustomobject] -or $config.courses -isnot [array]) {
        throw 'Invalid site configuration: courses must be an explicit array (use [] only to intentionally publish no courses).'
    }
    $baseUri = $null
    if ($config.sourceBaseUrl -isnot [string] -or
        -not [System.Uri]::TryCreate($config.sourceBaseUrl, [System.UriKind]::Absolute, [ref]$baseUri) -or
        $baseUri.Scheme -notin @('http', 'https') -or $baseUri.Query -or $baseUri.Fragment) {
        throw 'Invalid site configuration: sourceBaseUrl must be an absolute HTTP(S) URL without a query or fragment.'
    }
    $ids = @{}
    foreach ($course in $config.courses) {
        foreach ($field in @('id', 'sourcePath', 'code', 'title')) {
            if ($course -isnot [pscustomobject] -or $course.$field -isnot [string] -or [string]::IsNullOrWhiteSpace($course.$field)) {
                throw "Invalid site configuration: every course needs a nonempty '$field' string."
            }
        }
        if ($course.id -notmatch '^[a-z0-9]+(?:-[a-z0-9]+)*$' -or $ids.ContainsKey($course.id)) {
            throw "Invalid or duplicate course ID: $($course.id)"
        }
        $ids[$course.id] = $true
    }
    return $config
}

function Assert-UniqueNoteOutputs([object[]]$notes) {
    $pages = @{}
    $images = @{}
    foreach ($note in $notes) {
        if ($pages.ContainsKey($note.HtmlFileName)) {
            throw "Duplicate note HTML filename '$($note.HtmlFileName)': '$($pages[$note.HtmlFileName])' and '$($note.FileName)'. Rename or renumber one source document."
        }
        $pages[$note.HtmlFileName] = $note.FileName
    }
    foreach ($note in $notes) {
        # Direct image URLs retain note numbers; nested collections supply their
        # own stable ImageFolder. Reject actual folder reuse in either case.
        $imageKey = if ($note.ImageFolder) { $note.ImageFolder } else { "note-$($note.NumberStr)" }
        if ($images.ContainsKey($imageKey)) {
            throw "Duplicate note number '$($note.NumberStr)': '$($images[$imageKey])' and '$($note.FileName)' share an image directory. Renumber one source document."
        }
        $images[$imageKey] = $note.FileName
    }
}

function ConvertTo-SearchJson([object[]]$records) {
    # Pipeline serialization unwraps singleton arrays and emits nothing for [].
    return ConvertTo-Json -InputObject @($records) -Compress -Depth 20
}

function Get-ContainedPath([string]$root, [string]$relative) {
    if ([System.IO.Path]::IsPathRooted($relative)) { throw "Expected a relative path: $relative" }
    $absoluteRoot = [System.IO.Path]::GetFullPath($root)
    $path = [System.IO.Path]::GetFullPath((Join-Path $absoluteRoot $relative))
    $check = [System.IO.Path]::GetRelativePath($absoluteRoot, $path)
    if ($check -eq '.' -or $check -eq '..' -or $check -match '^\.\.[/\\]') {
        throw "Path escapes its output directory: $relative"
    }
    return $path
}

function Test-SameFileBytes([string]$left, [string]$right) {
    if (-not (Test-Path -LiteralPath $left -PathType Leaf) -or -not (Test-Path -LiteralPath $right -PathType Leaf)) { return $false }
    if ((Get-Item -LiteralPath $left).Length -ne (Get-Item -LiteralPath $right).Length) { return $false }
    return (Get-FileHash -LiteralPath $left -Algorithm SHA256 -ErrorAction Stop).Hash -ceq (Get-FileHash -LiteralPath $right -Algorithm SHA256 -ErrorAction Stop).Hash
}

function Publish-GeneratedSite([string]$stagingDir, [string]$destinationDir, [string]$RootRedirectHtml) {
    $manifestName = 'generated-files.json'
    $files = @(Get-ChildItem -LiteralPath $stagingDir -Recurse -File | ForEach-Object {
        [System.IO.Path]::GetRelativePath($stagingDir, $_.FullName) -replace '\\', '/'
    } | Sort-Object)
    $previous = @()
    $manifest = Join-Path $destinationDir $manifestName
    if (Test-Path -LiteralPath $manifest) {
        $previous = @(Get-Content -LiteralPath $manifest -Raw | ConvertFrom-Json)
    } else {
        # First-build migration: only adopt legacy generator-owned filenames.
        # Do not recursively clear docs: shared assets and hand-authored files live there.
        $coursesPath = Join-Path $destinationDir 'courses'
        if (Test-Path -LiteralPath $coursesPath) {
            $previous = @(Get-ChildItem -LiteralPath $coursesPath -Recurse -File | Where-Object {
                $relative = [System.IO.Path]::GetRelativePath($coursesPath, $_.FullName) -replace '\\', '/'
                $relative -match '^[^/]+/(notes/note-[^/]+\.html|images/note-[^/]+/[^/]+|search-(index\.json|data\.js)|index\.html)$'
            } | ForEach-Object { [System.IO.Path]::GetRelativePath($destinationDir, $_.FullName) -replace '\\', '/' })
        }
    }
    # Validate every path before copying or removing any file, including old manifests.
    foreach ($relative in @($files) + @($previous)) { $null = Get-ContainedPath $destinationDir $relative }
    $operations = [System.Collections.Generic.List[object]]::new()
    function Add-PublicationOperation([string]$kind, [string]$source, [string]$target) {
        if (Test-Path -LiteralPath $target -PathType Container) { throw "Cannot publish a file over directory '$target'." }
        $operations.Add([pscustomobject]@{ Kind = $kind; Source = $source; Target = $target; Backup = $null })
    }
    foreach ($relative in $files) {
        if ($relative -eq $manifestName) { throw 'The staging directory must not supply its own publication manifest.' }
        $target = Get-ContainedPath $destinationDir $relative
        $source = Get-ContainedPath $stagingDir $relative
        # Preserve existing SVG encoding/newlines when only the staging writer's
        # BOM or trailing newline differs. Real source edits still copy.
        if ($relative.EndsWith('.svg') -and (Test-Path -LiteralPath $target -PathType Leaf) -and
            [System.IO.File]::ReadAllText($source).Trim() -ceq [System.IO.File]::ReadAllText($target).Trim()) { continue }
        if (Test-SameFileBytes $source $target) { continue }
        Add-PublicationOperation 'write' $source $target
    }
    foreach ($relative in @($previous | Sort-Object -Unique)) {
        if ($relative -notin $files) {
            $obsolete = Get-ContainedPath $destinationDir $relative
            if (Test-Path -LiteralPath $obsolete -PathType Leaf) { Add-PublicationOperation 'delete' '' $obsolete }
        }
    }

    $tempRoot = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath()).TrimEnd('\', '/')
    $backupDir = [System.IO.Path]::GetFullPath((Join-Path $tempRoot ('iut-publish-' + [guid]::NewGuid().ToString('N'))))
    if ((Split-Path $backupDir -Parent) -ne $tempRoot -or (Split-Path $backupDir -Leaf) -notmatch '^iut-publish-[a-f0-9]{32}$') { throw 'Unsafe publication backup directory.' }
    [System.IO.Directory]::CreateDirectory($backupDir) | Out-Null
    $journal = [System.Collections.Generic.List[object]]::new()
    $createdDirectories = [System.Collections.Generic.HashSet[string]]::new()
    $keepRecovery = $false
    try {
        # Include the root redirect in the same rollback boundary, although it
        # intentionally lives beside docs and is not listed in docs' manifest.
        if ($PSBoundParameters.ContainsKey('RootRedirectHtml')) {
            $redirectTarget = Join-Path (Split-Path ([System.IO.Path]::GetFullPath($destinationDir)) -Parent) 'index.html'
            if (-not (Test-Path -LiteralPath $redirectTarget -PathType Leaf) -or
                [System.IO.File]::ReadAllText($redirectTarget).Trim() -cne $RootRedirectHtml.Trim()) {
                $redirectSource = Join-Path $backupDir 'new-redirect.html'
                Set-Content -LiteralPath $redirectSource -Value $RootRedirectHtml -Encoding utf8
                Add-PublicationOperation 'write' $redirectSource $redirectTarget
            }
        }
        $manifestSource = Join-Path $backupDir 'new-manifest.json'
        Set-Content -LiteralPath $manifestSource -Value (ConvertTo-Json -InputObject @($files)) -Encoding utf8
        if (-not (Test-SameFileBytes $manifestSource $manifest)) { Add-PublicationOperation 'write' $manifestSource $manifest }

        # Back up every affected existing file before the first mutation. Keep a
        # recovery map on disk as well as in memory in case restoration is blocked.
        for ($i = 0; $i -lt $operations.Count; $i++) {
            $operation = $operations[$i]
            if (Test-Path -LiteralPath $operation.Target -PathType Leaf) {
                $operation.Backup = Join-Path $backupDir ("original-$i")
                [System.IO.File]::Copy($operation.Target, $operation.Backup)
            }
        }
        ConvertTo-Json -InputObject @($operations.ToArray()) -Depth 5 | Set-Content -LiteralPath (Join-Path $backupDir 'recovery.json') -Encoding utf8
        foreach ($operation in $operations) {
            # Journal before writing: a failed copy can still truncate its target.
            $journal.Add($operation)
            if ($operation.Kind -eq 'delete') { Remove-Item -LiteralPath $operation.Target -ErrorAction Stop }
            else {
                $directory = Split-Path $operation.Target -Parent
                $cursor = $directory
                while (-not (Test-Path -LiteralPath $cursor -PathType Container)) {
                    $null = $createdDirectories.Add($cursor)
                    $cursor = Split-Path $cursor -Parent
                }
                [System.IO.Directory]::CreateDirectory($directory) | Out-Null
                [System.IO.File]::Copy($operation.Source, $operation.Target, $true)
            }
        }
    } catch {
        $publicationError = $_
        $restoreErrors = [System.Collections.Generic.List[string]]::new()
        # Remove newly created files first, then restore overwritten/deleted ones.
        # An unchanged locked target needs no restoration and must not mask the
        # original error (the common Windows sharing-violation case).
        foreach ($operation in @($journal.ToArray() | Where-Object { -not $_.Backup })) {
            try { if (Test-Path -LiteralPath $operation.Target -PathType Leaf) { Remove-Item -LiteralPath $operation.Target -ErrorAction Stop } }
            catch { $restoreErrors.Add($_.Exception.Message) }
        }
        for ($i = $journal.Count - 1; $i -ge 0; $i--) {
            $operation = $journal[$i]
            if (-not $operation.Backup) { continue }
            try {
                if (-not (Test-SameFileBytes $operation.Target $operation.Backup)) {
                    [System.IO.File]::Copy($operation.Backup, $operation.Target, $true)
                }
            } catch { $restoreErrors.Add($_.Exception.Message) }
        }
        foreach ($directory in @($createdDirectories | Sort-Object Length -Descending)) {
            try {
                if ((Test-Path -LiteralPath $directory -PathType Container) -and @(Get-ChildItem -LiteralPath $directory -Force).Count -eq 0) {
                    [System.IO.Directory]::Delete($directory)
                }
            } catch { $restoreErrors.Add($_.Exception.Message) }
        }
        if ($restoreErrors.Count) {
            $keepRecovery = $true
            throw "Publication failed: $($publicationError.Exception.Message) Rollback could not finish: $($restoreErrors -join '; ') Original files and recovery.json are retained at '$backupDir'."
        }
        throw $publicationError
    } finally {
        # Never discard recovery files if the operating system blocked rollback.
        if (-not $keepRecovery) { Remove-Item -LiteralPath $backupDir -Recurse -Force }
    }
}
