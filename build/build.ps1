# Builds Headroom.exe using only the C# compiler that ships with Windows (.NET Framework 4).
$ErrorActionPreference = 'Stop'
$build = Split-Path -Parent $MyInvocation.MyCommand.Path
$src   = Split-Path -Parent $build
$out   = Join-Path $src 'Headroom.exe'
$csc   = "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
$sma   = [PSObject].Assembly.Location

# --- icon: gradient tile with an upward chevron, saved as a PNG-based .ico
Add-Type -AssemblyName System.Drawing
$ico = Join-Path $build 'Headroom.ico'
$sizes = 256, 64, 48, 32, 24, 16
$pngs = foreach ($s in $sizes) {
    $bmp = New-Object System.Drawing.Bitmap($s, $s)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'; $g.PixelOffsetMode = 'HighQuality'; $g.Clear([System.Drawing.Color]::Transparent)
    $k = $s / 256.0
    $pad = if ($s -le 24) { 0 } else { 8 * $k }; $w = $s - 2 * $pad; $r = [math]::Max(4, 64 * $k)
    $path = New-Object System.Drawing.Drawing2D.GraphicsPath
    $path.AddArc($pad, $pad, $r, $r, 180, 90); $path.AddArc($pad + $w - $r, $pad, $r, $r, 270, 90)
    $path.AddArc($pad + $w - $r, $pad + $w - $r, $r, $r, 0, 90); $path.AddArc($pad, $pad + $w - $r, $r, $r, 90, 90); $path.CloseFigure()
    $bg = New-Object System.Drawing.Drawing2D.LinearGradientBrush((New-Object System.Drawing.PointF(0, 0)), (New-Object System.Drawing.PointF($s, $s)), [System.Drawing.Color]::FromArgb(255, 34, 211, 238), [System.Drawing.Color]::FromArgb(255, 192, 132, 252))
    $blend = New-Object System.Drawing.Drawing2D.ColorBlend(3)
    $blend.Colors = @([System.Drawing.Color]::FromArgb(255, 34, 211, 238), [System.Drawing.Color]::FromArgb(255, 124, 108, 246), [System.Drawing.Color]::FromArgb(255, 192, 132, 252))
    $blend.Positions = @([single]0, [single]0.55, [single]1); $bg.InterpolationColors = $blend
    $g.FillPath($bg, $path)
    # soft top sheen
    $sheen = New-Object System.Drawing.Drawing2D.LinearGradientBrush((New-Object System.Drawing.PointF(0, 0)), (New-Object System.Drawing.PointF(0, $s)), [System.Drawing.Color]::FromArgb(70, 255, 255, 255), [System.Drawing.Color]::FromArgb(0, 255, 255, 255))
    $g.FillPath($sheen, $path)
    # chevron + baseline
    $pen = New-Object System.Drawing.Pen([System.Drawing.Color]::White, [single][math]::Max(2, 26 * $k))
    $pen.StartCap = 'Round'; $pen.EndCap = 'Round'; $pen.LineJoin = 'Round'
    $g.DrawLines($pen, [System.Drawing.PointF[]]@((New-Object System.Drawing.PointF((72 * $k), (150 * $k))), (New-Object System.Drawing.PointF((128 * $k), (94 * $k))), (New-Object System.Drawing.PointF((184 * $k), (150 * $k)))))
    $thin = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(170, 255, 255, 255), [single][math]::Max(1.5, 16 * $k)); $thin.StartCap = 'Round'; $thin.EndCap = 'Round'
    if ($s -ge 32) { $g.DrawLine($thin, (86 * $k), (192 * $k), (170 * $k), (192 * $k)) }
    $g.Dispose()
    $ms = New-Object System.IO.MemoryStream; $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
    , $ms.ToArray()
}
$fs = [System.IO.File]::Create($ico); $bw = New-Object System.IO.BinaryWriter($fs)
$bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
    $s = $sizes[$i]; $dim = if ($s -ge 256) { 0 } else { $s }
    $bw.Write([byte]$dim); $bw.Write([byte]$dim); $bw.Write([byte]0); $bw.Write([byte]0)
    $bw.Write([uint16]1); $bw.Write([uint16]32); $bw.Write([uint32]$pngs[$i].Length); $bw.Write([uint32]$offset)
    $offset += $pngs[$i].Length
}
foreach ($p in $pngs) { $bw.Write($p) }
$bw.Close()

# --- compile
& $csc /nologo /target:winexe /optimize+ /platform:anycpu "/out:$out" "/win32icon:$ico" `
    "/reference:$sma" /reference:System.Windows.Forms.dll `
    "/resource:$src\Headroom.ps1,Headroom.ps1" `
    "/resource:$src\Headroom.xaml,Headroom.xaml" `
    "/resource:$src\Native.cs,Native.cs" `
    "/resource:$src\Headroom.Features.ps1,Headroom.Features.ps1" `
    "/resource:$src\Headroom.More.ps1,Headroom.More.ps1" `
    "/resource:$src\bloatware.json,bloatware.json" `
    "/resource:$src\languages.txt,languages.txt" `
    "/resource:$src\headroom-config.default.json,headroom-config.json" `
    (Join-Path $build 'Launcher.cs')
if ($LASTEXITCODE -ne 0) { throw "Compile failed" }
"Built $out ($([math]::Round((Get-Item $out).Length / 1KB)) KB)"
