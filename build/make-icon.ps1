# make-icon.ps1 - draws the Disk Cleaner icon (blue rounded square with a white storage ring) into a multi-size .ico.
param([string]$Out = (Join-Path $PSScriptRoot 'DiskCleaner.ico'))
Add-Type -AssemblyName System.Drawing

function New-IconPng([int]$size) {
  $bmp = New-Object System.Drawing.Bitmap $size, $size, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.SmoothingMode = 'AntiAlias'; $g.PixelOffsetMode = 'HighQuality'; $g.Clear([System.Drawing.Color]::Transparent)

  # Rounded square with a soft blue gradient
  $m = [single]($size * 0.04); $w = [single]($size - 2 * $m); $r = [single]($w * 0.24)
  $path = New-Object System.Drawing.Drawing2D.GraphicsPath
  $path.AddArc($m, $m, 2 * $r, 2 * $r, 180, 90); $path.AddArc($m + $w - 2 * $r, $m, 2 * $r, 2 * $r, 270, 90)
  $path.AddArc($m + $w - 2 * $r, $m + $w - 2 * $r, 2 * $r, 2 * $r, 0, 90); $path.AddArc($m, $m + $w - 2 * $r, 2 * $r, 2 * $r, 90, 90)
  $path.CloseFigure()
  $rect = New-Object System.Drawing.RectangleF $m, $m, $w, $w
  $grad = New-Object System.Drawing.Drawing2D.LinearGradientBrush $rect, ([System.Drawing.Color]::FromArgb(255, 64, 156, 255)), ([System.Drawing.Color]::FromArgb(255, 0, 99, 214)), 90.0
  $g.FillPath($grad, $path)

  # Storage ring: bright used part, faint free part, round caps
  $t = [single]($size * 0.065); $d = [single]($size * 0.66); $o = [single](($size - $d) / 2)
  $faint = New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(80, 255, 255, 255)), $t
  $bright = New-Object System.Drawing.Pen ([System.Drawing.Color]::White), $t
  $bright.StartCap = 'Round'; $bright.EndCap = 'Round'
  $g.DrawEllipse($faint, $o, $o, $d, $d)
  $g.DrawArc($bright, $o, $o, $d, $d, -90, 250)

  # Broom in the middle: drawn upright in size-relative units, then tilted 35 degrees around the centre
  $s = [single]$size
  function P([double]$x, [double]$y) { New-Object System.Drawing.PointF ([single]($x * $s)), ([single]($y * $s)) }
  $state = $g.Save()
  $g.TranslateTransform($s / 2, $s / 2); $g.RotateTransform(35); $g.TranslateTransform(-$s / 2, -$s / 2)
  $white = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::White)
  $handle = New-Object System.Drawing.Pen ([System.Drawing.Color]::White), ([single]($s * 0.045))
  $handle.StartCap = 'Round'; $handle.EndCap = 'Flat'
  $g.DrawLine($handle, (P 0.5 0.28), (P 0.5 0.55))                                      # handle
  $g.FillRectangle($white, [single](0.435 * $s), [single](0.545 * $s), [single](0.13 * $s), [single](0.045 * $s))   # band
  $bristles = New-Object System.Drawing.Drawing2D.GraphicsPath
  $bristles.AddPolygon([System.Drawing.PointF[]]@((P 0.44 0.59), (P 0.56 0.59), (P 0.61 0.745), (P 0.39 0.745)))
  $g.FillPath($white, $bristles)                                                         # bristles
  if ($size -ge 48) {
    # Fine gaps between bristle tufts, in the background blue
    $gap = New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(255, 20, 115, 232)), ([single]($s * 0.012))
    foreach ($fx in -0.045, 0, 0.045) { $g.DrawLine($gap, (P (0.5 + $fx * 0.6) 0.625), (P (0.5 + $fx) 0.745)) }
  }
  $g.Restore($state)

  # A small sparkle up and to the left of the broom
  if ($size -ge 32) {
    $cx = 0.335; $cy = 0.37; $R = 0.065; $q = 0.016
    $star = New-Object System.Drawing.Drawing2D.GraphicsPath
    $star.AddPolygon([System.Drawing.PointF[]]@((P $cx ($cy - $R)), (P ($cx + $q) ($cy - $q)), (P ($cx + $R) $cy), (P ($cx + $q) ($cy + $q)),
                                                 (P $cx ($cy + $R)), (P ($cx - $q) ($cy + $q)), (P ($cx - $R) $cy), (P ($cx - $q) ($cy - $q))))
    $g.FillPath($white, $star)
  }
  $g.Dispose()

  $ms = New-Object System.IO.MemoryStream
  $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
  , $ms.ToArray()
}

# ICO file = header + one directory entry per size + PNG data (PNG-in-ICO works on Windows Vista and later).
$sizes = 256, 64, 48, 32, 24, 16
$pngs = foreach ($s in $sizes) { , (New-IconPng $s) }
$fs = [System.IO.File]::Create($Out); $bw = New-Object System.IO.BinaryWriter $fs
$bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
  $s = $sizes[$i]; $len = $pngs[$i].Length
  $bw.Write([byte]($(if ($s -ge 256) { 0 } else { $s }))); $bw.Write([byte]($(if ($s -ge 256) { 0 } else { $s })))
  $bw.Write([byte]0); $bw.Write([byte]0); $bw.Write([uint16]1); $bw.Write([uint16]32)
  $bw.Write([uint32]$len); $bw.Write([uint32]$offset); $offset += $len
}
foreach ($p in $pngs) { $bw.Write($p) }
$bw.Close()
# Also keep a large PNG to look at
[System.IO.File]::WriteAllBytes((Join-Path (Split-Path $Out) 'icon-256.png'), $pngs[0])
"icon written: $Out"
