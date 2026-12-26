$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$root = Split-Path $PSScriptRoot -Parent
$res = Join-Path $root 'station_flutter/android/app/src/main/res'
$sizes = @{
    'mipmap-mdpi' = 48
    'mipmap-hdpi' = 72
    'mipmap-xhdpi' = 96
    'mipmap-xxhdpi' = 144
    'mipmap-xxxhdpi' = 192
}
$canvas = New-Object System.Drawing.Bitmap 512, 512
$g = [System.Drawing.Graphics]::FromImage($canvas)
$g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
$g.Clear([System.Drawing.Color]::Transparent)
$path = New-Object System.Drawing.Drawing2D.GraphicsPath
$r = 112
$path.AddArc(0, 0, $r, $r, 180, 90)
$path.AddArc(512 - $r, 0, $r, $r, 270, 90)
$path.AddArc(512 - $r, 512 - $r, $r, $r, 0, 90)
$path.AddArc(0, 512 - $r, $r, $r, 90, 90)
$path.CloseFigure()
$rect = New-Object System.Drawing.Rectangle 0, 0, 512, 512
$gradient = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
    $rect,
    [System.Drawing.Color]::FromArgb(255, 99, 138, 255),
    [System.Drawing.Color]::FromArgb(255, 42, 82, 218),
    45
)
$g.FillPath($gradient, $path)
$points = @(
    [System.Drawing.PointF]::new(256, 92),
    [System.Drawing.PointF]::new(402, 408),
    [System.Drawing.PointF]::new(256, 342),
    [System.Drawing.PointF]::new(110, 408)
)
$white = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::White)
$g.FillPolygon($white, $points)
$accent = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::FromArgb(230, 207, 224, 255))
$g.FillEllipse($accent, 224, 202, 64, 64)
$g.Dispose()
foreach ($entry in $sizes.GetEnumerator()) {
    $size = $entry.Value
    $out = New-Object System.Drawing.Bitmap $size, $size
    $ig = [System.Drawing.Graphics]::FromImage($out)
    $ig.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $ig.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $ig.DrawImage($canvas, 0, 0, $size, $size)
    $ig.Dispose()
    $dest = Join-Path $res "$($entry.Key)/ic_launcher.png"
    $out.Save($dest, [System.Drawing.Imaging.ImageFormat]::Png)
    $out.Dispose()
}
$gradient.Dispose()
$white.Dispose()
$accent.Dispose()
$path.Dispose()
$canvas.Dispose()
Write-Host 'Android launcher icons generated.'
