Add-Type -AssemblyName System.Drawing

$ErrorActionPreference = 'Stop'

New-Item -ItemType Directory -Force -Path 'tool/beta_icons/ios' | Out-Null
New-Item -ItemType Directory -Force -Path 'tool/beta_icons/web' | Out-Null

$bmp = New-Object System.Drawing.Bitmap 1024, 1024
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
$g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
$g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
$g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit

# 1. Fundo Gradiente Beta (Carvao Quente -> Ambar/Laranja Intenso)
$rect = New-Object System.Drawing.Rectangle 0, 0, 1024, 1024
$cTop = [System.Drawing.Color]::FromArgb(255, 28, 17, 10)
$cBottom = [System.Drawing.Color]::FromArgb(255, 194, 65, 12)
$brushBg = New-Object System.Drawing.Drawing2D.LinearGradientBrush $rect, $cTop, $cBottom, 45.0
$g.FillRectangle($brushBg, $rect)

# 2. Circulos Cartograficos Dourados Decorativos
$penGrid = New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(45, 253, 186, 116)), 3
$g.DrawEllipse($penGrid, 162, 112, 700, 700)
$g.DrawEllipse($penGrid, 262, 212, 500, 500)
$g.DrawLine($penGrid, 512, 60, 512, 860)
$g.DrawLine($penGrid, 100, 462, 924, 462)

# 3. Mapa Desdobrado de Territorio (Paleta Ambar / Dourado / Terracota)
$pathLeft = New-Object System.Drawing.Drawing2D.GraphicsPath
[System.Drawing.Point[]]$ptsLeft = @(
    (New-Object System.Drawing.Point 230, 500),
    (New-Object System.Drawing.Point 410, 440),
    (New-Object System.Drawing.Point 410, 700),
    (New-Object System.Drawing.Point 230, 760)
)
$pathLeft.AddPolygon($ptsLeft)
$brushLeft = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(245, 180, 83, 9))
$g.FillPath($brushLeft, $pathLeft)

$pathMid = New-Object System.Drawing.Drawing2D.GraphicsPath
[System.Drawing.Point[]]$ptsMid = @(
    (New-Object System.Drawing.Point 410, 440),
    (New-Object System.Drawing.Point 614, 500),
    (New-Object System.Drawing.Point 614, 760),
    (New-Object System.Drawing.Point 410, 700)
)
$pathMid.AddPolygon($ptsMid)
$brushMid = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(255, 217, 119, 6))
$g.FillPath($brushMid, $pathMid)

$pathRight = New-Object System.Drawing.Drawing2D.GraphicsPath
[System.Drawing.Point[]]$ptsRight = @(
    (New-Object System.Drawing.Point 614, 500),
    (New-Object System.Drawing.Point 794, 440),
    (New-Object System.Drawing.Point 794, 700),
    (New-Object System.Drawing.Point 614, 760)
)
$pathRight.AddPolygon($ptsRight)
$brushRight = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(245, 180, 83, 9))
$g.FillPath($brushRight, $pathRight)

$penMapBorder = New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(220, 254, 243, 199)), 6
$g.DrawPath($penMapBorder, $pathLeft)
$g.DrawPath($penMapBorder, $pathMid)
$g.DrawPath($penMapBorder, $pathRight)

# Rota tracejada no mapa
$penRoute = New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(255, 255, 255, 255)), 8
$penRoute.DashStyle = [System.Drawing.Drawing2D.DashStyle]::Dash
[System.Drawing.Point[]]$ptsRoute = @(
    (New-Object System.Drawing.Point 280, 675),
    (New-Object System.Drawing.Point 410, 575),
    (New-Object System.Drawing.Point 512, 625),
    (New-Object System.Drawing.Point 740, 545)
)
$g.DrawCurve($penRoute, $ptsRoute, 0.4)

# 4. Sombra do Pino
$pathPinShadow = New-Object System.Drawing.Drawing2D.GraphicsPath
$pathPinShadow.AddEllipse(452, 570, 120, 38)
$brushShadow = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(100, 0, 0, 0))
$g.FillPath($brushShadow, $pathPinShadow)

# 5. Pino Central Laranja/Vermelho Beta
$rectPin = New-Object System.Drawing.Rectangle 332, 118, 360, 452
$brushPin = New-Object System.Drawing.Drawing2D.LinearGradientBrush $rectPin, ([System.Drawing.Color]::FromArgb(255, 251, 191, 36)), ([System.Drawing.Color]::FromArgb(255, 220, 38, 38)), 60.0

$pathPin = New-Object System.Drawing.Drawing2D.GraphicsPath
$pathPin.AddArc(332, 118, 360, 360, 145, 250)
$pathPin.AddLine(655, 358, 512, 565)
$pathPin.AddLine(512, 565, 369, 358)
$pathPin.CloseFigure()
$g.FillPath($brushPin, $pathPin)

$penPin = New-Object System.Drawing.Pen ([System.Drawing.Color]::White), 12
$g.DrawPath($penPin, $pathPin)

$brushWhite = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::White)
$g.FillEllipse($brushWhite, 432, 218, 160, 160)

# Simbolo do livro aberto dentro do pino
$brushCore = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(255, 180, 83, 9))
[System.Drawing.Point[]]$ptsPageL = @(
    (New-Object System.Drawing.Point 506, 268),
    (New-Object System.Drawing.Point 455, 280),
    (New-Object System.Drawing.Point 455, 333),
    (New-Object System.Drawing.Point 506, 320)
)
$pathPageL = New-Object System.Drawing.Drawing2D.GraphicsPath
$pathPageL.AddPolygon($ptsPageL)
$g.FillPath($brushCore, $pathPageL)

[System.Drawing.Point[]]$ptsPageR = @(
    (New-Object System.Drawing.Point 518, 268),
    (New-Object System.Drawing.Point 569, 280),
    (New-Object System.Drawing.Point 569, 333),
    (New-Object System.Drawing.Point 518, 320)
)
$pathPageR = New-Object System.Drawing.Drawing2D.GraphicsPath
$pathPageR.AddPolygon($ptsPageR)
$g.FillPath($brushCore, $pathPageR)

$penRibbon = New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(255, 220, 38, 38)), 5
$g.DrawLine($penRibbon, 512, 263, 512, 348)

# 6. Faixa / Selo BETA inconfundivel na base do icone
$pillX = 122
$pillY = 782
$pillW = 780
$pillH = 166
$pillR = 64
$pillPath = New-Object System.Drawing.Drawing2D.GraphicsPath
$pillPath.AddArc($pillX, $pillY, $pillR * 2, $pillR * 2, 180, 90)
$pillPath.AddArc($pillX + $pillW - $pillR * 2, $pillY, $pillR * 2, $pillR * 2, 270, 90)
$pillPath.AddArc($pillX + $pillW - $pillR * 2, $pillY + $pillH - $pillR * 2, $pillR * 2, $pillR * 2, 0, 90)
$pillPath.AddArc($pillX, $pillY + $pillH - $pillR * 2, $pillR * 2, $pillR * 2, 90, 90)
$pillPath.CloseFigure()

$brushPill = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(255, 220, 38, 38))
$g.FillPath($brushPill, $pillPath)

$penPill = New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(255, 254, 240, 138)), 10
$g.DrawPath($penPill, $pillPath)

$font = New-Object System.Drawing.Font 'Arial', 110, ([System.Drawing.FontStyle]::Bold), ([System.Drawing.GraphicsUnit]::Pixel)
$sf = New-Object System.Drawing.StringFormat
$sf.Alignment = [System.Drawing.StringAlignment]::Center
$sf.LineAlignment = [System.Drawing.StringAlignment]::Center
$pillRect = New-Object System.Drawing.RectangleF $pillX, ($pillY + 4), $pillW, $pillH
$g.DrawString('BETA', $font, $brushWhite, $pillRect, $sf)

$masterPath = 'tool/beta_icons/ios/Icon-App-1024x1024@1x.png'
$bmp.Save($masterPath, [System.Drawing.Imaging.ImageFormat]::Png)

function Resize-Save($src, $w, $h, $dest) {
    $target = New-Object System.Drawing.Bitmap $w, $h
    $gt = [System.Drawing.Graphics]::FromImage($target)
    $gt.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $gt.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $gt.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $gt.DrawImage($src, 0, 0, $w, $h)
    $gt.Dispose()
    $target.Save($dest, [System.Drawing.Imaging.ImageFormat]::Png)
    $target.Dispose()
}

# Tamanhos exatos do AppIcon.appiconset iOS
Resize-Save $bmp 167 167 'tool/beta_icons/ios/Icon-App-83.5x83.5@2x.png'
Resize-Save $bmp 152 152 'tool/beta_icons/ios/Icon-App-76x76@2x.png'
Resize-Save $bmp 76 76 'tool/beta_icons/ios/Icon-App-76x76@1x.png'
Resize-Save $bmp 180 180 'tool/beta_icons/ios/Icon-App-60x60@3x.png'
Resize-Save $bmp 120 120 'tool/beta_icons/ios/Icon-App-60x60@2x.png'
Resize-Save $bmp 120 120 'tool/beta_icons/ios/Icon-App-40x40@3x.png'
Resize-Save $bmp 80 80 'tool/beta_icons/ios/Icon-App-40x40@2x.png'
Resize-Save $bmp 40 40 'tool/beta_icons/ios/Icon-App-40x40@1x.png'
Resize-Save $bmp 87 87 'tool/beta_icons/ios/Icon-App-29x29@3x.png'
Resize-Save $bmp 58 58 'tool/beta_icons/ios/Icon-App-29x29@2x.png'
Resize-Save $bmp 29 29 'tool/beta_icons/ios/Icon-App-29x29@1x.png'
Resize-Save $bmp 60 60 'tool/beta_icons/ios/Icon-App-20x20@3x.png'
Resize-Save $bmp 40 40 'tool/beta_icons/ios/Icon-App-20x20@2x.png'
Resize-Save $bmp 20 20 'tool/beta_icons/ios/Icon-App-20x20@1x.png'

# Icones Web / PWA Beta
Resize-Save $bmp 512 512 'tool/beta_icons/web/Icon-512.png'
Resize-Save $bmp 512 512 'tool/beta_icons/web/Icon-maskable-512.png'
Resize-Save $bmp 192 192 'tool/beta_icons/web/Icon-192.png'
Resize-Save $bmp 192 192 'tool/beta_icons/web/Icon-maskable-192.png'
Resize-Save $bmp 64 64 'tool/beta_icons/web/favicon.png'

$font.Dispose()
$sf.Dispose()
$g.Dispose()
$bmp.Dispose()
Write-Host 'Beta icons generated successfully!'
