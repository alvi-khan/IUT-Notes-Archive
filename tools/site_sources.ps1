# Course folders contain both direct Notes and nested subject/topic collections.
# Keep direct notes first so existing filename-based URLs and numbering stay stable.
function Get-CourseNoteFiles([string]$courseDir) {
    $directNotes = Join-Path $courseDir 'Notes'
    $files = @(Get-ChildItem -LiteralPath $courseDir -Recurse -File -Filter '*.docx' | Where-Object {
        $relative = [IO.Path]::GetRelativePath($courseDir, $_.DirectoryName)
        'Notes' -in ($relative -split '[/\\]')
    })
    return $files | Sort-Object @{ Expression = { if ($_.DirectoryName -eq $directNotes) { 0 } else { 1 } } }, @{ Expression = { [IO.Path]::GetRelativePath($courseDir, $_.FullName) } }
}

function Get-SiteResourceEntries([object[]]$files, [string]$relativeTo) {
    foreach ($file in $files) {
        $relative = [IO.Path]::GetRelativePath($relativeTo, $file.FullName) -replace '\\', '/'
        # Include the collection path so identically named files remain distinct.
        $title = $relative -replace '^Additional Resources/', ''
        $title = $title -replace '\.[^./]+$', ''
        $url = ''
        if ($file.Extension -ieq '.url') {
            [string]$shortcut = Get-Content -LiteralPath $file.FullName -Raw
            $match = [regex]::Match($shortcut, '(?m)^URL=(.+)\r?$')
            $uri = $null
            if ($match.Success -and [Uri]::TryCreate($match.Groups[1].Value.Trim(), [UriKind]::Absolute, [ref]$uri) -and $uri.Scheme -in @('http', 'https')) { $url = $match.Groups[1].Value.Trim() }
        }
        # An invalid/non-web shortcut remains downloadable instead of creating an
        # empty/broken external link or disappearing from the material inventory.
        [pscustomobject]@{
            Title = $title
            Url = $url
            RelPath = Get-SourceUrl $file.FullName
            Size = Format-FileSize $file.Length
            Extension = $file.Extension.TrimStart('.').ToUpperInvariant()
        }
    }
}

function Get-SiteResourcesHtml([object[]]$resources, [string]$prefix) {
    $html = ''
    foreach ($resource in $resources) {
        if ($resource.Url) {
            $html += @"
<li class="clean-list-item">
  <div class="clean-list-left"><a href="$(Escape-Html $resource.Url)" target="_blank" rel="noopener" class="clean-list-title">$(Escape-Html $resource.Title)</a></div>
  <div class="clean-list-right"><a href="$(Escape-Html $resource.Url)" class="resource-action" target="_blank" rel="noopener" aria-label="Open $(Escape-Html $resource.Title) (external link, opens in a new tab)"><img src="${prefix}assets/icons/external-link.svg" width="28" height="28" alt="" aria-hidden="true"></a></div>
</li>
"@
        } else {
            $icon = if ($resource.Extension -in @('DOC', 'DOCX')) { 'word-download.svg' } else { 'download.svg' }
            $html += @"
<li class="clean-list-item">
  <div class="clean-list-left"><div class="resource-info"><span class="clean-list-title">$(Escape-Html $resource.Title)</span><span class="resource-meta">$($resource.Extension) &middot; $($resource.Size)</span></div></div>
  <div class="clean-list-right"><a href="$(Escape-Html $resource.RelPath)" class="resource-action" download aria-label="Download $(Escape-Html $resource.Title) ($($resource.Extension), $($resource.Size))"><img src="${prefix}assets/icons/$icon" width="28" height="28" alt="" aria-hidden="true"></a></div>
</li>
"@
        }
    }
    return $html
}
