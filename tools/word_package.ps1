# Shared ZIP/XML operations for Word's document, numbering and drawing parts.
function Read-WordXmlPart($zip, [string]$partName) {
    $entry = $zip.GetEntry($partName)
    if (-not $entry) { throw "Missing Word document part '$partName'." }
    $reader = [IO.StreamReader]::new($entry.Open())
    try { return [xml]$reader.ReadToEnd() }
    finally { $reader.Dispose() }
}

function Get-WordPartPath([string]$target) {
    # Retain the established document-relative relationship interpretation in
    # one place so pictures, charts and cached OLE previews resolve identically.
    $path = $target -replace '^\.\./', ''
    if (-not $path.StartsWith('word/')) { $path = "word/$path" }
    return $path
}
