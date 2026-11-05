# Bake Word picture crops and orientation into standalone extracted SVGs. A
# picture can be reused with different crops, so transformed placements receive
# distinct filenames rather than overwriting the shared original media.
function Get-WordImageGeometry($drawing) {
    $picture = $drawing.SelectSingleNode('.//*[local-name()="pic"]')
    if (-not $picture) { $picture = $drawing }
    $crop = $picture.SelectSingleNode('./*[local-name()="blipFill"]/*[local-name()="srcRect"]')
    $transform = $picture.SelectSingleNode('./*[local-name()="spPr"]/*[local-name()="xfrm"]')
    $values = @{}
    foreach ($side in @('l', 't', 'r', 'b')) {
        $values[$side] = if ($crop -and $crop.HasAttribute($side)) { [double]::Parse($crop.GetAttribute($side), [Globalization.CultureInfo]::InvariantCulture) / 100000 } else { 0.0 }
    }
    $angle = if ($transform -and $transform.HasAttribute('rot')) { [double]::Parse($transform.GetAttribute('rot'), [Globalization.CultureInfo]::InvariantCulture) / 60000 } else { 0.0 }
    $flipH = $transform -and $transform.GetAttribute('flipH') -in @('1', 'true', 'on')
    $flipV = $transform -and $transform.GetAttribute('flipV') -in @('1', 'true', 'on')
    $changed = $angle -ne 0 -or $flipH -or $flipV -or @($values.Values | Where-Object { $_ -ne 0 }).Count -gt 0
    $signature = (@($values.l, $values.t, $values.r, $values.b, $angle, [int]$flipH, [int]$flipV) | ForEach-Object { ([double]$_).ToString('R', [Globalization.CultureInfo]::InvariantCulture) }) -join ','
    return @{ Crop = $values; Angle = $angle; FlipH = $flipH; FlipV = $flipV; Changed = $changed; Signature = $signature }
}

function Format-SvgNumber([double]$number) {
    return $number.ToString('0.##########', [Globalization.CultureInfo]::InvariantCulture)
}

function Convert-WordImageSvg([string]$content, $geometry) {
    $xml = [Xml.XmlDocument]::new()
    $xml.PreserveWhitespace = $true
    $xml.LoadXml($content)
    $root = $xml.DocumentElement
    if ($root.LocalName -ne 'svg') { throw 'Image media is not an SVG document.' }
    $viewBox = $root.GetAttribute('viewBox')
    if ($viewBox) {
        $v = @($viewBox.Trim() -split '[,\s]+' | ForEach-Object { [double]::Parse($_, [Globalization.CultureInfo]::InvariantCulture) })
        if ($v.Count -ne 4) { throw 'Invalid SVG viewBox.' }
    } else {
        $dimensions = @()
        foreach ($name in @('width', 'height')) {
            $dimension = [regex]::Match($root.GetAttribute($name), '^([0-9.]+)(px)?$')
            if (-not $dimension.Success) { throw 'SVG without a viewBox must have numeric pixel dimensions.' }
            $dimensions += [double]::Parse($dimension.Groups[1].Value, [Globalization.CultureInfo]::InvariantCulture)
        }
        $v = @(0.0, 0.0, $dimensions[0], $dimensions[1])
    }
    if ($v[2] -le 0 -or $v[3] -le 0) { throw 'SVG has an empty viewport.' }
    if (-not $geometry.Changed) {
        # Leave unchanged assets byte-for-byte stable unless a viewBox is needed.
        if (-not $viewBox) { $root.SetAttribute('viewBox', (($v | ForEach-Object { Format-SvgNumber $_ }) -join ' ')); return $xml.OuterXml }
        return $content
    }
    $c = $geometry.Crop
    $x = $v[0] + $v[2] * $c.l; $y = $v[1] + $v[3] * $c.t
    $width = $v[2] * (1 - $c.l - $c.r); $height = $v[3] * (1 - $c.t - $c.b)
    if ($width -le 0 -or $height -le 0) { throw 'Word image crop has an empty viewport.' }
    $root.SetAttribute('viewBox', ((@($x, $y, $width, $height) | ForEach-Object { Format-SvgNumber $_ }) -join ' '))
    $root.SetAttribute('width', (Format-SvgNumber $width))
    $root.SetAttribute('height', (Format-SvgNumber $height))
    $root.SetAttribute('overflow', 'hidden')
    if ($geometry.Angle -eq 0 -and -not $geometry.FlipH -and -not $geometry.FlipV) { return $xml.OuterXml }
    $radians = $geometry.Angle * [Math]::PI / 180
    $outWidth = [Math]::Abs($width * [Math]::Cos($radians)) + [Math]::Abs($height * [Math]::Sin($radians))
    $outHeight = [Math]::Abs($width * [Math]::Sin($radians)) + [Math]::Abs($height * [Math]::Cos($radians))
    $w = Format-SvgNumber $outWidth; $h = Format-SvgNumber $outHeight
    $sx = if ($geometry.FlipH) { -1 } else { 1 }; $sy = if ($geometry.FlipV) { -1 } else { 1 }
    $transform = 'translate(' + (Format-SvgNumber ($outWidth / 2)) + ' ' + (Format-SvgNumber ($outHeight / 2)) + ') rotate(' + (Format-SvgNumber $geometry.Angle) + ") scale($sx $sy) translate(" + (Format-SvgNumber (-$width / 2)) + ' ' + (Format-SvgNumber (-$height / 2)) + ')'
    return "<svg xmlns=`"http://www.w3.org/2000/svg`" width=`"$w`" height=`"$h`" viewBox=`"0 0 $w $h`" overflow=`"hidden`"><g transform=`"$transform`">$($root.OuterXml)</g></svg>"
}
