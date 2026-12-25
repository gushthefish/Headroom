# Headroom - Games, Cleanup, PC health, overlay, themes and updates.
# Dot-sourced from inside Show-Headroom, so it shares $ui, $C, $Gly, $st, $win and friends.
# Note: PowerShell variable names ignore case, so this file avoids $c, $g, $st-like short names.

$UpdateRepo = 'gushthefish/Headroom'
$AppVersion = if ($env:HEADROOM_VERSION) { $env:HEADROOM_VERSION } else { '0.0.0' }
$HistoryPath = Join-Path $Here 'play-history.json'

function New-Item2([hashtable]$p) {
    $it = New-Object Headroom.Item
    foreach ($k in $p.Keys) { $it.$k = $p[$k] }
    $it
}

function Format-Bytes([double]$b) {
    if ($b -ge 1TB) { '{0:0.00} TB' -f ($b / 1TB) } elseif ($b -ge 1GB) { '{0:0.0} GB' -f ($b / 1GB) }
    elseif ($b -ge 1MB) { '{0:0} MB' -f ($b / 1MB) } elseif ($b -gt 0) { '{0:0} KB' -f [math]::Max(1, $b / 1KB) } else { '0 MB' }
}

function Format-Ago($when) {
    if (-not $when) { return $null }
    $d = ((Get-Date) - [datetime]$when).TotalDays
    if ($d -lt 0.04) { 'Just now' }
    elseif ($d -lt 1) { 'Today' }
    elseif ($d -lt 2) { 'Yesterday' }
    elseif ($d -lt 14) { "$([math]::Floor($d)) days ago" }
    elseif ($d -lt 60) { "$([math]::Floor($d / 7)) weeks ago" }
    elseif ($d -lt 365) { "$([math]::Floor($d / 30.4)) months ago" }
    else { $y = [math]::Floor($d / 365); $m = [math]::Floor(($d - $y * 365) / 30.4); if ($m -gt 0) { "$y yr $m mo ago" } else { "$y " + $(if ($y -eq 1) { 'year' } else { 'years' }) + ' ago' } }
}

function Open-Thing([string]$target) { try { Start-Process $target } catch { Write-ErrorLog $_; Show-Toast "Couldn't open that" $Gly.Warn } }

# ================================================================== colour themes + theme maker (2.4 Fresh Paint)
$Themes = [ordered]@{
    aurora  = @('Aurora',  '#22D3EE', '#7C6CF6', '#C084FC')
    ember   = @('Ember',   '#FBBF24', '#F97316', '#F43F5E')
    sakura  = @('Sakura',  '#F9A8D4', '#EC4899', '#A855F7')
    forest  = @('Forest',  '#BEF264', '#10B981', '#0D9488')
    ocean   = @('Ocean',   '#67E8F9', '#3B82F6', '#6366F1')
    crimson = @('Crimson', '#FDA4AF', '#E11D48', '#9F1239')
    gold    = @('Gold',    '#FEF08A', '#F59E0B', '#EA580C')
    mint    = @('Mint',    '#A7F3D0', '#2DD4BF', '#0EA5E9')
    mono    = @('Mono',    '#F8FAFC', '#94A3B8', '#475569')
}
$BuiltInThemes = @($Themes.Keys)
$MaxCustomThemes = 12
foreach ($ct in @($script:Cfg.customThemes)) {
    if ($ct -and $ct.key -and @($ct.colors).Count -eq 3) { $Themes[[string]$ct.key] = @([string]$ct.name, [string]$ct.colors[0], [string]$ct.colors[1], [string]$ct.colors[2]) }
}
function New-ThemeBrush($t) {
    $stops = New-Object Windows.Media.GradientStopCollection
    $stops.Add((New-Object Windows.Media.GradientStop(([Windows.Media.ColorConverter]::ConvertFromString($t[1])), 0)))
    $stops.Add((New-Object Windows.Media.GradientStop(([Windows.Media.ColorConverter]::ConvertFromString($t[2])), 0.55)))
    $stops.Add((New-Object Windows.Media.GradientStop(([Windows.Media.ColorConverter]::ConvertFromString($t[3])), 1)))
    $br = New-Object Windows.Media.LinearGradientBrush($stops, (New-Object Windows.Point(0, 0)), (New-Object Windows.Point(1, 1)))
    $br.Freeze(); $br
}
function Set-ThemeColors($t) {
    $win.Resources['Accent'] = (New-ThemeBrush $t).PSObject.BaseObject
    $ui.Aurora1.Fill = New-FixedBrush $t[1]; $ui.Aurora2.Fill = New-FixedBrush $t[2]; $ui.Aurora3.Fill = New-FixedBrush $t[3]
    $C.GaugeOk = New-Gradient $t[1] $t[2]
    if ($script:OverlayWin) { $script:OverlayWin.Resources['Accent'] = $win.Resources['Accent'].PSObject.BaseObject }
    try { Set-Arc $ui.RamArc $st.ram; Set-Arc $ui.CpuArc $st.cpu; Update-Gauges } catch {}
}
function Set-Theme([string]$key) {
    if (-not $Themes.Contains($key)) { $key = 'aurora' }
    Set-ThemeColors $Themes[$key]
    Update-ThemeButtons
}
$pnt = @{ open = $false; edit = $null; cols = @('#22D3EE', '#7C6CF6', '#C084FC'); slot = 0; busy = $false }
$themeItems = & $NewCol
function Update-ThemeList {
    $themeItems.Clear()
    foreach ($k in $Themes.Keys) { $themeItems.Add((New-Item2 @{ Title = $Themes[$k][0]; Key = $k; Brush = (New-ThemeBrush $Themes[$k]); Selected = ($k -eq $script:Cfg.accent) })) }
}
function Update-ThemeButtons {
    $mine = ($BuiltInThemes -notcontains [string]$script:Cfg.accent) -and $Themes.Contains([string]$script:Cfg.accent)
    $vis = if ($mine -and -not $pnt.open) { 'Visible' } else { 'Collapsed' }
    $ui.BtnThemeEdit.Visibility = $vis; $ui.BtnThemeDelete.Visibility = $vis
    $ui.BtnThemeMake.Visibility = if ($pnt.open) { 'Collapsed' } else { 'Visible' }
}
Update-ThemeList
$ui.ThemesList.ItemsSource = $themeItems
$ui.ThemesList.AddHandler([Windows.Controls.Primitives.ToggleButton]::CheckedEvent, [Windows.RoutedEventHandler] {
    param($s, $e)
    try {
        $it = $e.OriginalSource.Tag
        # also fires when the list is (re)drawn and the current theme gets its tick back: ignore that
        if ($pnt.busy -or -not $it -or -not $it.Key -or $script:Cfg.accent -eq $it.Key) { return }
        if ($pnt.open) { Close-ThemeMaker }
        $script:Cfg.accent = $it.Key; Save-Config
        Set-Theme $it.Key
    } catch { Write-ErrorLog $_ }
})

# --- theme codes: HR-Name-RRGGBB-RRGGBB-RRGGBB
function Get-ThemeCode([string]$key) {
    $t = $Themes[$key]
    $nm = (([string]$t[0]) -replace '[^A-Za-z0-9 ]', '').Trim() -replace ' +', '_'
    $parts = @('HR', $nm) + @($t[1], $t[2], $t[3] | ForEach-Object { $_.TrimStart('#').ToUpper() })
    $parts -join '-'
}
function Read-ThemeCode([string]$code) {
    $m = [regex]::Match(([string]$code).Trim(), '^HR-(.*?)-?([0-9A-F]{6})-([0-9A-F]{6})-([0-9A-F]{6})$', 'IgnoreCase')
    if (-not $m.Success) { return $null }
    $nm = (($m.Groups[1].Value -replace '_', ' ') -replace '[^A-Za-z0-9 ]', '').Trim()
    if ($nm.Length -gt 16) { $nm = $nm.Substring(0, 16).Trim() }
    if (-not $nm) { $nm = "Friend's theme" }
    @($nm, ('#' + $m.Groups[2].Value.ToUpper()), ('#' + $m.Groups[3].Value.ToUpper()), ('#' + $m.Groups[4].Value.ToUpper()))
}
function Find-ThemeByColors($t) {
    $want = (@($t[1], $t[2], $t[3]) -join '').ToUpper()
    foreach ($k in $Themes.Keys) { if ((@($Themes[$k][1], $Themes[$k][2], $Themes[$k][3]) -join '').ToUpper() -eq $want) { return $k } }
    $null
}
function Save-CustomTheme([string]$key, $t) {
    $list = @($script:Cfg.customThemes | Where-Object { $_ -and $_.key -ne $key })
    $list += [pscustomobject]@{ key = $key; name = $t[0]; colors = @($t[1], $t[2], $t[3]) }
    $order = @($Themes.Keys)
    $script:Cfg.customThemes = [object[]]@($list | Sort-Object { $order.IndexOf([string]$_.key) })
    $script:Cfg.accent = $key
    Save-Config
}
function Add-Theme($t) {
    $same = Find-ThemeByColors $t
    if ($same) { $script:Cfg.accent = $same; Save-Config; Update-ThemeList; Set-Theme $same; Show-Toast "You already have that one: $($Themes[$same][0])"; return }
    if (@($Themes.Keys | Where-Object { $BuiltInThemes -notcontains $_ }).Count -ge $MaxCustomThemes) { Show-Toast "You have $MaxCustomThemes themes of your own. Delete one first" $Gly.Warn; return }
    $n = 1; while ($Themes.Contains("my$n")) { $n++ }
    $Themes["my$n"] = $t
    Save-CustomTheme "my$n" $t
    Update-ThemeList; Set-Theme "my$n"
}

# --- colour helpers
function ConvertTo-HexColor([double]$h, [double]$s, [double]$l) {
    $h = (($h % 360) + 360) % 360
    $q = if ($l -lt 0.5) { $l * (1 + $s) } else { $l + $s - $l * $s }; $p = 2 * $l - $q
    $out = '#'
    foreach ($off in 120, 0, -120) {
        $tt = (($h + $off) / 360) % 1; if ($tt -lt 0) { $tt += 1 }
        $v = if ($tt -lt 1 / 6) { $p + ($q - $p) * 6 * $tt } elseif ($tt -lt 0.5) { $q } elseif ($tt -lt 2 / 3) { $p + ($q - $p) * (2 / 3 - $tt) * 6 } else { $p }
        $out += '{0:X2}' -f [int][math]::Round([math]::Max(0, [math]::Min(1, $v)) * 255)
    }
    $out
}
$PaletteColors = @(
    'F87171', 'EF4444', 'B91C1C', 'FB923C', 'F97316', 'C2410C', 'FCD34D', 'F59E0B', 'FDE047', 'EAB308', 'A3E635', '65A30D', '4ADE80',
    '16A34A', '34D399', '059669', '2DD4BF', '0D9488', '22D3EE', '0891B2', '38BDF8', '0284C7', '60A5FA', '2563EB', '818CF8', '4F46E5',
    'A78BFA', '7C3AED', 'C084FC', '9333EA', 'E879F9', 'C026D3', 'F472B6', 'DB2777', 'FB7185', 'E11D48', 'F8FAFC', '94A3B8', '475569'
)
$paletteItems = & $NewCol
foreach ($hx in $PaletteColors) { $paletteItems.Add((New-Item2 @{ Title = "#$hx"; Brush = (New-FixedBrush "#$hx") })) }
$ui.ThemePalette.ItemsSource = $paletteItems

# --- theme maker
function Update-ThemeMaker([bool]$hexToo = $true) {
    $pnt.busy = $true
    try {
        $t = @($ui.ThemeName.Text) + $pnt.cols
        $ui.ThemeSlot1.Background = New-FixedBrush $pnt.cols[0]; $ui.ThemeSlot2.Background = New-FixedBrush $pnt.cols[1]; $ui.ThemeSlot3.Background = New-FixedBrush $pnt.cols[2]
        $ui.ThemePreview.Background = New-ThemeBrush $t
        if ($hexToo) { $ui.ThemeHex.Text = $pnt.cols[$pnt.slot].TrimStart('#') }
        Set-ThemeColors $t
    } finally { $pnt.busy = $false }
}
function Open-ThemeMaker([string]$editKey) {
    $src = if ($editKey) { $Themes[$editKey] } elseif ($Themes.Contains([string]$script:Cfg.accent)) { $Themes[[string]$script:Cfg.accent] } else { $Themes.aurora }
    $pnt.edit = if ($editKey) { $editKey } else { $null }
    $pnt.cols = @($src[1], $src[2], $src[3]); $pnt.slot = 0; $pnt.open = $true
    $ui.ThemeName.Text = if ($editKey) { $src[0] } else { $n = 1; while (@($Themes.Values | Where-Object { $_[0] -eq "My theme $n" }).Count) { $n++ }; "My theme $n" }
    $ui.ThemeMakerTitle.Text = if ($editKey) { "Edit $($src[0])" } else { 'Make your own theme' }
    $ui.ThemeSlot1.IsChecked = $true
    $ui.ThemeMaker.Visibility = 'Visible'
    Update-ThemeMaker; Update-ThemeButtons
    $win.UpdateLayout(); $ui.ThemeMaker.BringIntoView()
}
function Close-ThemeMaker {
    $pnt.open = $false; $pnt.edit = $null
    $ui.ThemeMaker.Visibility = 'Collapsed'
    Update-ThemeButtons
}
$ui.BtnThemeMake.Add_Click({ try { Open-ThemeMaker $null } catch { Write-ErrorLog $_ } })
$ui.BtnThemeEdit.Add_Click({ try { Open-ThemeMaker ([string]$script:Cfg.accent) } catch { Write-ErrorLog $_ } })
$ui.BtnThemeCancel.Add_Click({ try { Close-ThemeMaker; Set-Theme $script:Cfg.accent } catch { Write-ErrorLog $_ } })
$ui.BtnThemeSave.Add_Click({
    try {
        $nm = ($ui.ThemeName.Text -replace '[^A-Za-z0-9 ]', '').Trim()
        if (-not $nm) { $nm = 'My theme' }
        $t = @($nm) + $pnt.cols
        if ($pnt.edit -and $Themes.Contains($pnt.edit)) {
            $Themes[$pnt.edit] = $t; Save-CustomTheme $pnt.edit $t
            Close-ThemeMaker; Update-ThemeList; Set-Theme $script:Cfg.accent
            Show-Toast "Saved $nm"
        } else {
            $same = Find-ThemeByColors $t
            Close-ThemeMaker
            if ($same) { $script:Cfg.accent = $same; Save-Config; Update-ThemeList; Set-Theme $same; Show-Toast "That's the same as $($Themes[$same][0]), so Headroom picked it"; return }
            Add-Theme $t
            if ($Themes.Contains([string]$script:Cfg.accent) -and $Themes[[string]$script:Cfg.accent][0] -eq $nm) { Show-Toast "Saved $nm. Copy its theme code to share it" }
        }
    } catch { Write-ErrorLog $_ }
})
$ui.BtnThemeShuffle.Add_Click({
    try {
        $rnd = New-Object Random
        $h = $rnd.Next(0, 360); $step = $rnd.Next(25, 60) * $(if ($rnd.Next(2)) { 1 } else { -1 })
        $sat = 0.7 + $rnd.NextDouble() * 0.25
        $pnt.cols = @((ConvertTo-HexColor $h $sat 0.72), (ConvertTo-HexColor ($h + $step) $sat 0.58), (ConvertTo-HexColor ($h + 2 * $step) $sat 0.52))
        Update-ThemeMaker
    } catch { Write-ErrorLog $_ }
})
foreach ($n in 'ThemeSlot1', 'ThemeSlot2', 'ThemeSlot3') {
    $ui[$n].Add_Checked({ try { $pnt.slot = [int]$this.Tag; if ($pnt.open) { Update-ThemeMaker } } catch { Write-ErrorLog $_ } })
}
$ui.ThemePalette.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler] {
    param($s, $e)
    try {
        $it = $e.OriginalSource.Tag
        if ($it -and $it.Title) { $pnt.cols[$pnt.slot] = [string]$it.Title; Update-ThemeMaker }
    } catch { Write-ErrorLog $_ }
})
$ui.ThemeHex.Add_TextChanged({
    try {
        if ($pnt.busy -or -not $pnt.open) { return }
        $hx = $ui.ThemeHex.Text.Trim().TrimStart('#')
        if ($hx -match '^[0-9A-Fa-f]{6}$') { $pnt.cols[$pnt.slot] = '#' + $hx.ToUpper(); Update-ThemeMaker $false }
    } catch { Write-ErrorLog $_ }
})
$ui.ThemeName.Add_TextChanged({ try { if ($pnt.open -and -not $pnt.busy) { $ui.ThemeMakerTitle.Text = if ($pnt.edit) { "Edit $($ui.ThemeName.Text)" } else { 'Make your own theme' } } } catch { Write-ErrorLog $_ } })
$ui.BtnThemeDelete.Add_Click({
    try {
        $key = [string]$script:Cfg.accent
        if ($BuiltInThemes -contains $key -or -not $Themes.Contains($key)) { return }
        $nm = $Themes[$key][0]
        $Themes.Remove($key)
        $script:Cfg.customThemes = [object[]]@($script:Cfg.customThemes | Where-Object { $_ -and $_.key -ne $key })
        $script:Cfg.accent = 'aurora'; Save-Config
        Update-ThemeList; Set-Theme 'aurora'
        Show-Toast "Deleted $nm. Copy a theme code first if you want it back later" $Gly.Undo
    } catch { Write-ErrorLog $_ }
})
$ui.BtnThemeCopy.Add_Click({
    try {
        $key = if ($Themes.Contains([string]$script:Cfg.accent)) { [string]$script:Cfg.accent } else { 'aurora' }
        $code = Get-ThemeCode $key
        [Windows.Clipboard]::SetText($code)
        Show-Toast "Copied $code - paste it to a friend"
    } catch { Write-ErrorLog $_; Show-Toast "Couldn't copy the code" $Gly.Warn }
})
$ui.BtnThemeAdd.Add_Click({
    try {
        $t = Read-ThemeCode $ui.ThemeCodeBox.Text
        if (-not $t) { Show-Toast "That doesn't look like a theme code. It starts with HR-" $Gly.Warn; return }
        $ui.ThemeCodeBox.Text = ''
        if ($pnt.open) { Close-ThemeMaker }
        $before = @($Themes.Keys).Count
        Add-Theme $t
        if (@($Themes.Keys).Count -gt $before) { Show-Toast "Added $($t[0]) to your themes" }
    } catch { Write-ErrorLog $_ }
})

# --- style: corners, text size, font, animations, gauges
$LookKeys = @{ LkCr = 'corners'; LkTx = 'textSize'; LkFn = 'font'; LkAn = 'animSpeed'; LkGa = 'gaugeStyle' }
function Set-Look {
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $cf = $LookCorners[[string]$script:Cfg.corners]; if ($null -eq $cf) { $cf = 1.0 }
    foreach ($k in @($script:LookCR.Keys)) {
        $nums = @(([string]$script:LookCR[$k] -split ',') | ForEach-Object { [double]::Parse($_, $inv) * $cf })
        $win.Resources[$k] = if ($nums.Count -eq 4) { [Windows.CornerRadius]::new($nums[0], $nums[1], $nums[2], $nums[3]) } else { [Windows.CornerRadius]::new($nums[0]) }
    }
    $sf = $LookText[[string]$script:Cfg.textSize]; if ($null -eq $sf) { $sf = 1.0 }
    foreach ($k in @($script:LookFS.Keys)) { $win.Resources[$k] = [double]([double]::Parse([string]$script:LookFS[$k], $inv) * $sf) }
    $ff = $LookFonts[[string]$script:Cfg.font]; if (-not $ff) { $ff = $LookFonts.clean }
    $win.FontFamily = [Windows.Media.FontFamily]::new($ff[0])
    $win.Resources['Display'] = [Windows.Media.FontFamily]::new($ff[1])
    Set-GaugeTracks
}
function Update-LookButtons {
    $pnt.busy = $true
    try { foreach ($n in @($ui.Keys)) { if ($n -match '^(Lk\w\w)_(\w+)$') { $ui[$n].IsChecked = ([string]$script:Cfg.($LookKeys[$Matches[1]]) -eq $Matches[2]) } } }
    finally { $pnt.busy = $false }
}
foreach ($n in @($ui.Keys)) {
    if ($n -notmatch '^Lk\w\w_\w+$') { continue }
    $ui[$n].Add_Checked({
        try {
            if ($pnt.busy) { return }
            $bits = ([string]$this.Name) -split '_', 2
            $script:Cfg.($LookKeys[$bits[0]]) = $bits[1]; Save-Config; Set-Look
            if ($bits[0] -eq 'LkAn') { Show-Toast 'Animation speed changed. Switches catch up next time Headroom starts' }
        } catch { Write-ErrorLog $_ }
    })
}
$ui.BtnLookReset.Add_Click({
    try {
        foreach ($k in $LookKeys.Values) { $script:Cfg.$k = $ConfigDefaults[$k] }
        Save-Config; Update-LookButtons; Set-Look
        Show-Toast 'Style is back to normal'
    } catch { Write-ErrorLog $_ }
})
Update-LookButtons
Set-Look
Set-Theme $script:Cfg.accent

# ================================================================== play history (for games launchers don't track)
function Read-History { if (Test-Path $HistoryPath) { try { return (Get-Content $HistoryPath -Raw | ConvertFrom-Json) } catch {} }; [pscustomobject]@{} }
function Save-History($h) { try { $h | ConvertTo-Json -Depth 4 | Set-Content $HistoryPath -Encoding UTF8 } catch { Write-ErrorLog $_ } }

function Register-GameStart($proc) {
    $path = Get-ProcPath $proc
    if (-not $path) { return }
    $st.playPath = $path.ToLower(); $st.playStart = Get-Date
    $h = Read-History
    if (-not $h.PSObject.Properties[$st.playPath]) { $h | Add-Member -NotePropertyName $st.playPath -NotePropertyValue ([pscustomobject]@{ last = ''; minutes = 0 }) }
    $h.($st.playPath).last = (Get-Date).ToString('o'); Save-History $h
    Start-PlayTime $st.playPath ([string]$st.gameName)
}
function Register-GameEnd {
    $gt.closed = 0
    if (-not $st.playPath) { return }
    $st.playPath = $null
    Stop-PlayTime   # saves the minutes (Headroom.More.ps1)
}

# ================================================================== games library
$GamesScanScript = {
    param($histJson)
    $ErrorActionPreference = 'SilentlyContinue'
    $out = New-Object System.Collections.ArrayList
    $seen = @{}
    function Add-Game($o) {
        if (-not $o.Path -or -not (Test-Path -LiteralPath $o.Path)) { return }
        $k = $o.Path.TrimEnd('\', '/').ToLower() -replace '/', '\'
        if ($seen[$k]) { return }; $seen[$k] = $true
        $o.Path = $k; [void]$out.Add($o)
    }
    function Get-FolderBytes([string]$dir) {
        $total = 0L; $stack = New-Object System.Collections.Stack; $stack.Push($dir)
        while ($stack.Count) {
            $d = $stack.Pop()
            try { foreach ($f in [IO.Directory]::EnumerateFiles($d)) { try { $total += (New-Object IO.FileInfo($f)).Length } catch {} } } catch {}
            try { foreach ($sd in [IO.Directory]::EnumerateDirectories($d)) { if (-not ((New-Object IO.DirectoryInfo($sd)).Attributes -band [IO.FileAttributes]::ReparsePoint)) { $stack.Push($sd) } } } catch {}
        }
        $total
    }
    function From-Unix([long]$u) { if ($u -gt 0) { [DateTimeOffset]::FromUnixTimeSeconds($u).LocalDateTime } else { $null } }

    # --- Steam
    $steam = (Get-ItemProperty 'HKCU:\Software\Valve\Steam').SteamPath
    if ($steam) {
        $steam = $steam -replace '/', '\'
        $played = @{}
        foreach ($lc in Get-ChildItem "$steam\userdata\*\config\localconfig.vdf") {
            $stack = New-Object System.Collections.Generic.List[string]; $pending = $null
            foreach ($line in [IO.File]::ReadLines($lc.FullName)) {
                $t = $line.Trim()
                if ($t -eq '{') { $stack.Add([string]$pending); continue }
                if ($t -eq '}') { if ($stack.Count) { $stack.RemoveAt($stack.Count - 1) }; continue }
                if ($t -match '^"([^"]*)"\s+"([^"]*)"$') {
                    if (($Matches[1] -eq 'LastPlayed' -or $Matches[1] -eq 'Playtime') -and $stack.Count -ge 2 -and $stack[$stack.Count - 2] -eq 'apps') {
                        $id = $stack[$stack.Count - 1]
                        if (-not $played[$id]) { $played[$id] = @{ last = 0L; mins = 0 } }
                        if ($Matches[1] -eq 'LastPlayed') { $played[$id].last = [math]::Max($played[$id].last, [long]$Matches[2]) } else { $played[$id].mins = [math]::Max($played[$id].mins, [int]$Matches[2]) }
                    }
                } elseif ($t -match '^"([^"]*)"$') { $pending = $Matches[1] }
            }
        }
        $libs = @($steam); $seenIds = @{}
        $vdf = Get-Content "$steam\steamapps\libraryfolders.vdf" -Raw
        foreach ($m in [regex]::Matches([string]$vdf, '"path"\s+"([^"]+)"')) { $libs += ($m.Groups[1].Value -replace '\\\\', '\') }
        foreach ($lib in ($libs | Sort-Object -Unique)) {
            foreach ($mf in Get-ChildItem "$lib\steamapps\appmanifest_*.acf") {
                $txt = $null; try { $txt = [IO.File]::ReadAllText($mf.FullName) } catch { continue }
                $id = [regex]::Match($txt, '"appid"\s+"(\d+)"').Groups[1].Value
                $name = [regex]::Match($txt, '"name"\s+"([^"]+)"').Groups[1].Value
                if (-not $id -or $seenIds[$id] -or -not $name -or $name -match '^(Steamworks Common Redistributables|Steam Linux Runtime.*|Proton.*)$') { continue }
                $dir = [regex]::Match($txt, '"installdir"\s+"([^"]+)"').Groups[1].Value
                if ([long]([regex]::Match($txt, '"SizeOnDisk"\s+"(\d+)"').Groups[1].Value) -le 0) { continue }   # not actually installed
                $seenIds[$id] = $true
                $last = [long]([regex]::Match($txt, '"LastPlayed"\s+"(\d+)"').Groups[1].Value)
                if ($played[$id]) { $last = [math]::Max($last, $played[$id].last) }
                $cover = $null
                $lc2 = "$steam\appcache\librarycache"
                $cand = @(Get-ChildItem "$lc2\$id" -Recurse -Filter 'library_600x900.jpg' | Select-Object -First 1)
                if ($cand.Count) { $cover = $cand[0].FullName } elseif (Test-Path "$lc2\${id}_library_600x900.jpg") { $cover = "$lc2\${id}_library_600x900.jpg" }
                Add-Game ([pscustomobject]@{ Name = $name; Source = 'Steam'; Path = "$lib\steamapps\common\$dir"; Bytes = [long]([regex]::Match($txt, '"SizeOnDisk"\s+"(\d+)"').Groups[1].Value)
                    Last = (From-Unix $last); Minutes = $(if ($played[$id]) { $played[$id].mins } else { 0 }); Cover = $cover; Exe = $null
                    Launch = "steam://rungameid/$id"; Uninstall = "steam://uninstall/$id"; Tracked = $true })
            }
        }
    }

    # --- Epic
    foreach ($it in Get-ChildItem 'C:\ProgramData\Epic\EpicGamesLauncher\Data\Manifests\*.item') {
        $j = $null; try { $j = Get-Content $it.FullName -Raw | ConvertFrom-Json } catch { continue }
        if (-not (@($j.AppCategories) -contains 'games')) { continue }
        $exe = if ($j.LaunchExecutable) { Join-Path $j.InstallLocation $j.LaunchExecutable } else { $null }
        Add-Game ([pscustomobject]@{ Name = $j.DisplayName; Source = 'Epic'; Path = $j.InstallLocation; Bytes = [long]$j.InstallSize; Last = $null; Minutes = 0; Cover = $null; Exe = $exe
            Launch = "com.epicgames.launcher://apps/$($j.CatalogNamespace)%3A$($j.CatalogItemId)%3A$($j.AppName)?action=launch&silent=true"; Uninstall = 'com.epicgames.launcher://store/library'; Tracked = $false })
    }

    # --- Riot
    $riotNames = @{ league_of_legends = 'League of Legends'; valorant = 'VALORANT'; teamfighttactics = 'Teamfight Tactics'; lion = '2XKO'; bacon = 'Legends of Runeterra' }
    $riotClient = 'C:\Riot Games\Riot Client\RiotClientServices.exe'
    foreach ($y in Get-ChildItem 'C:\ProgramData\Riot Games\Metadata' -Recurse -Filter '*.product_settings.yaml') {
        $txt = Get-Content $y.FullName -Raw
        $p = [regex]::Match($txt, 'product_install_full_path:\s*"([^"]+)"').Groups[1].Value -replace '/', '\'
        $prod, $line = $y.Name.Replace('.product_settings.yaml', '').Split('.')
        $nm = if ($riotNames[$prod]) { $riotNames[$prod] } else { $prod }
        if ($line -ne 'live') { $nm += " ($($line.ToUpper()))" }
        $last = $null
        foreach ($logDir in @("$p\Logs", "$env:LOCALAPPDATA\VALORANT\Saved\Logs")) {
            if ($prod -ne 'valorant' -and $logDir -like '*VALORANT*') { continue }
            $f = Get-ChildItem $logDir -Recurse -File | Sort-Object LastWriteTime -Descending | Select-Object -First 1
            if ($f -and (-not $last -or $f.LastWriteTime -gt $last)) { $last = $f.LastWriteTime }
        }
        Add-Game ([pscustomobject]@{ Name = $nm; Source = 'Riot'; Path = $p; Bytes = -1; Last = $last; Minutes = 0; Cover = $null; Exe = $(if (Test-Path $riotClient) { $riotClient } else { $null })
            Launch = "`"$riotClient`" --launch-product=$prod --launch-patchline=$line"; Uninstall = 'ms-settings:appsfeatures'; Tracked = [bool]$last })
    }

    # --- Xbox / Game Pass
    $startApps = @(Get-StartApps)
    foreach ($drv in [IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -eq 'Fixed' -and $_.IsReady }) {
        foreach ($gd in Get-ChildItem (Join-Path $drv.RootDirectory 'XboxGames') -Directory) {
            $cfgFile = Join-Path $gd.FullName 'Content\MicrosoftGame.config'
            if (-not (Test-Path $cfgFile)) { continue }
            $x = $null; try { $x = [xml](Get-Content $cfgFile -Raw) } catch { continue }
            $nm = $x.Game.ShellVisuals.DefaultDisplayName; if (-not $nm) { $nm = $gd.Name }
            $logo = $x.Game.ShellVisuals.Square150x150Logo
            $cover = if ($logo) { Join-Path (Join-Path $gd.FullName 'Content') $logo } else { $null }
            $exeName = @($x.Game.ExecutableList.Executable)[0].Name
            $sa = $startApps | Where-Object { $_.Name -eq $nm } | Select-Object -First 1
            Add-Game ([pscustomobject]@{ Name = $nm; Source = 'Xbox'; Path = $gd.FullName; Bytes = -1; Last = $null; Minutes = 0; Cover = $(if ($cover -and (Test-Path $cover)) { $cover } else { $null })
                Exe = $(if ($exeName) { Join-Path (Join-Path $gd.FullName 'Content') $exeName } else { $null })
                Launch = $(if ($sa) { "shell:AppsFolder\$($sa.AppID)" } else { 'xbox:' }); Uninstall = 'ms-settings:appsfeatures'; Tracked = $false })
        }
    }

    # --- GOG
    foreach ($k in Get-ChildItem 'HKLM:\SOFTWARE\WOW6432Node\GOG.com\Games') {
        $p = Get-ItemProperty $k.PSPath
        Add-Game ([pscustomobject]@{ Name = $p.gameName; Source = 'GOG'; Path = $p.path; Bytes = -1; Last = $null; Minutes = 0; Cover = $null; Exe = $p.exe
            Launch = $(if ($p.exe) { "`"$($p.exe)`"" } else { $null }); Uninstall = 'ms-settings:appsfeatures'; Tracked = $false })
    }

    # --- Ubisoft
    foreach ($k in Get-ChildItem 'HKLM:\SOFTWARE\WOW6432Node\Ubisoft\Launcher\Installs') {
        $dir = (Get-ItemProperty $k.PSPath).InstallDir
        if ($dir) { Add-Game ([pscustomobject]@{ Name = (Split-Path ($dir.TrimEnd('\', '/')) -Leaf); Source = 'Ubisoft'; Path = ($dir -replace '/', '\'); Bytes = -1; Last = $null; Minutes = 0; Cover = $null; Exe = $null
            Launch = "uplay://launch/$($k.PSChildName)/0"; Uninstall = 'ms-settings:appsfeatures'; Tracked = $false }) }
    }

    # --- everything else that Windows lists as installed from a game publisher (EA, Blizzard, Rockstar, ...)
    $unKeys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall', 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'
    foreach ($e in (Get-ChildItem $unKeys | ForEach-Object { Get-ItemProperty $_.PSPath })) {
        $loc = [string]$e.InstallLocation
        if (-not $loc -or -not $e.DisplayName) { continue }
        $isGame = ($loc -match '\\EA Games\\|\\Origin Games\\|\\Rockstar Games\\(?!Launcher|Social Club)|\\Blizzard\\|\\Battle\.net\\Games|\\Ubisoft Game Launcher\\games\\|\\GOG Games\\') -or
                  ($e.Publisher -match 'Blizzard Entertainment' -and $e.DisplayName -notmatch 'Battle\.net')
        if (-not $isGame) { continue }
        $src = switch -regex ($loc + ' ' + $e.Publisher) { 'EA Games|Origin|Electronic Arts' { 'EA'; break } 'Rockstar' { 'Rockstar'; break } 'Blizzard|Battle' { 'Battle.net'; break } 'Ubisoft' { 'Ubisoft'; break } 'GOG' { 'GOG'; break } default { 'PC' } }
        Add-Game ([pscustomobject]@{ Name = $e.DisplayName; Source = $src; Path = ($loc -replace '/', '\'); Bytes = -1; Last = $null; Minutes = 0; Cover = $null; Exe = $e.DisplayIcon -replace ',\d+$', '' -replace '"', ''
            Launch = $null; Uninstall = 'ms-settings:appsfeatures'; Tracked = $false })
    }

    # --- Roblox
    $rbx = Get-ChildItem "$env:LOCALAPPDATA\Roblox\Versions\*\RobloxPlayerBeta.exe" | Select-Object -First 1
    if ($rbx) {
        $log = Get-ChildItem "$env:LOCALAPPDATA\Roblox\logs" -File | Where-Object { $_.Name -match 'Player' } | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        Add-Game ([pscustomobject]@{ Name = 'Roblox'; Source = 'Roblox'; Path = "$env:LOCALAPPDATA\Roblox"; Bytes = -1; Last = $(if ($log) { $log.LastWriteTime } else { $null }); Minutes = 0; Cover = $null; Exe = $rbx.FullName
            Launch = 'https://www.roblox.com/home'; Uninstall = 'ms-settings:appsfeatures'; Tracked = $true })
    }

    # --- Headroom's own play history fills in the gaps (and adds playtime)
    $hist = $null; try { $hist = $histJson | ConvertFrom-Json } catch {}
    foreach ($o in $out) {
        if ($o.Bytes -lt 0) { $o.Bytes = Get-FolderBytes $o.Path }
        if ($hist) {
            foreach ($pr in $hist.PSObject.Properties) {
                if ($pr.Name.StartsWith($o.Path + '\')) {
                    $t = [datetime]$pr.Value.last
                    if (-not $o.Last -or $t -gt $o.Last) { $o.Last = $t }
                    if ($o.Source -ne 'Steam') { $o.Minutes += [int]$pr.Value.minutes }
                    $o.Tracked = $true
                }
            }
        }
    }
    $out
}

$gameCol = & $NewCol
$ui.GamesGrid.ItemsSource = $gameCol
$gm = @{ job = $null; all = @() }

function Update-GameView {
    $q = $ui.GameSearch.Text.Trim()
    $hidSet = @{}; foreach ($h in @($script:Cfg.hiddenGames)) { if ($h) { $hidSet[[string]$h] = $true } }
    $shown = @($gm.all | Where-Object { -not $hidSet.ContainsKey([string]$_.Real) })
    Update-GameStats $shown
    $list = @($shown | Where-Object { -not $q -or $_.Title -like "*$q*" -or $_.Real -like "*$q*" })
    $never = [datetime]'1900-01-01'
    $list = if ($ui.SortRecent.IsChecked) { $list | Sort-Object { if ($_.Data) { $_.Data } else { $never } } -Descending }
            elseif ($ui.SortSize.IsChecked) { $list | Sort-Object Bytes -Descending }
            elseif ($ui.SortName.IsChecked) { $list | Sort-Object Title }
            else { $list | Sort-Object @{ Expression = { if ($_.Flag) { 0 } else { 1 } } }, @{ Expression = { if ($_.Data) { $_.Data } else { $never } } } }
    # group the games by the disk they are installed on (drive letter order, "Other" last)
    $byDisk = @{}
    foreach ($it in $list) {
        $root = ''
        if ($it.Path -match '^([A-Za-z]):') { $root = $Matches[1].ToUpper() + ':' }
        if ($it.Selected) { $root = '*' }   # favorites come first
        if (-not $byDisk.ContainsKey($root)) { $byDisk[$root] = New-Object System.Collections.ArrayList }
        [void]$byDisk[$root].Add($it)
    }
    $gameCol.Clear()
    foreach ($root in @($byDisk.Keys | Sort-Object { if ($_ -eq '*') { ' ' } elseif ($_) { $_ } else { '~' } })) {
        $games = $byDisk[$root].ToArray()
        $sum = 0L; foreach ($it in $games) { if ($it.Bytes -gt 0) { $sum += $it.Bytes } }
        $word = if ($games.Count -eq 1) { '1 game' } else { "$($games.Count) games" }
        $head = New-Item2 @{ Title = 'Other'; Sub = "$word  -  $(Format-Bytes $sum)"; Number = 0; Brush = $C.GaugeOk; Flag = $false; Glyph = [string][char]0xEDA2 }
        if ($root -eq '*') { $head.Title = [Headroom.Lang]::T('Favorites'); $head.Glyph = [string][char]0xE735; $head.Sub = $word }
        elseif ($root) {
            $head.Title = $root
            $dInfo = $null; try { $dInfo = New-Object IO.DriveInfo ($root + '\'); if (-not $dInfo.IsReady) { $dInfo = $null } } catch { $dInfo = $null }
            if ($dInfo -and $dInfo.TotalSize -gt 0) {
                if ($dInfo.VolumeLabel) { $head.Title = "$root $($dInfo.VolumeLabel)" }
                $used = 1 - $dInfo.AvailableFreeSpace / $dInfo.TotalSize
                $head.Sub = "$(Format-Bytes $dInfo.AvailableFreeSpace) free of $(Format-Bytes $dInfo.TotalSize)  -  $($head.Sub)"
                $head.Number = [math]::Round(160 * $used); $head.Flag = $true
                $head.Brush = if ($used -gt 0.9) { $C.GaugeHigh } elseif ($used -gt 0.8) { $C.GaugeMid } else { $C.GaugeOk }
            }
        }
        $head.Data = $games
        $gameCol.Add($head)
    }
}

function Start-GamesScan {
    if ($gm.job) { return }
    $ui.GamesLoading.Visibility = 'Visible'; $ui.GamesLoading.Text = 'Finding your games and measuring them (big libraries take a few seconds)...'
    $hj = if (Test-Path $HistoryPath) { Get-Content $HistoryPath -Raw } else { '{}' }
    $gm.job = Start-Worker $GamesScanScript $hj
    $gmTimer.Start()
}

function Complete-GamesScan($found) {
    $items = New-Object System.Collections.ArrayList
    $staleBytes = 0L; $stale = 0; $total = 0L
    foreach ($o in @($found)) {
        if (-not $o -or -not $o.Name) { continue }
        $days = if ($o.Last) { ((Get-Date) - [datetime]$o.Last).TotalDays } else { $null }
        $sub = if ($o.Last) { "Played " + (Format-Ago $o.Last).ToLower() } elseif ($o.Tracked) { 'Never played' } else { 'Not tracked yet' }
        $sub = $sub -replace '^Played today$', 'Played today' -replace '^Played just now$', 'Playing now'
        $brush = if ($null -eq $days) { $(if ($o.Tracked) { $C.Rose } else { $C.Faint }) } elseif ($days -lt 30) { $C.Teal } elseif ($days -lt 180) { $C.Amber } else { $C.Rose }
        $isStale = (($null -ne $days -and $days -ge 180) -or ($o.Tracked -and -not $o.Last))
        if ($isStale) { $stale++; $staleBytes += [long]$o.Bytes }
        $total += [long]$o.Bytes
        $extra = Format-Bytes $o.Bytes
        if ($o.Minutes -ge 60) { $extra += "  -  $([math]::Round($o.Minutes / 60)) h played" } elseif ($o.Minutes -gt 0) { $extra += "  -  $($o.Minutes) min played" }
        $it = New-Item2 @{ Title = $o.Name; Sub = $sub; Extra = $extra; Badge = $o.Source; Brush = $brush; Path = $o.Path; Bytes = [long]$o.Bytes; Key = [string]$o.Launch; Group = [string]$o.Uninstall; Flag = [bool]$o.Tracked; Real = $o.Name; Cover = [string]$o.Cover }
        $it.Data = $o.Last
        $it.Number = if ($isStale) { 1 } else { 0 }
        [void]$items.Add($it)
    }
    foreach ($it in @(Get-OwnItems)) { [void]$items.Add($it) }
    foreach ($it in $items) { Set-ShelfLook $it }
    $gm.all = $items.ToArray()
    $ui.GamesLoading.Visibility = if ($items.Count) { 'Collapsed' } else { 'Visible' }
    if (-not $items.Count) { $ui.GamesLoading.Text = "No installed games found." }
    Update-GameView
    Complete-Shelf
}

# counts at the top of the Games tab (hidden games don't count)
function Update-GameStats($shown) {
    if (-not $gm.all.Count) { return }
    $total = 0L; $stale = 0; $staleBytes = 0L
    foreach ($it in @($shown)) { if ($it.Bytes -gt 0) { $total += $it.Bytes }; if ($it.Number -eq 1) { $stale++; if ($it.Bytes -gt 0) { $staleBytes += $it.Bytes } } }
    $ui.GamesCount.Text = "$(@($shown).Count)"; $ui.GamesSize.Text = Format-Bytes $total; $ui.GamesStale.Text = "$stale"
    $ui.GamesHint.Text = if ($stale) { "$stale of your games haven't been played in 6 months or more. Together they take up $(Format-Bytes $staleBytes) - uninstalling them gets that space back." } else { 'Everything here has been played recently. Nice.' }
}

$gmTimer = New-Object Windows.Threading.DispatcherTimer
$gmTimer.Interval = [TimeSpan]::FromMilliseconds(300)
$gmTimer.Add_Tick({
    try {
        if (-not $gm.job -or -not $gm.job.Handle.IsCompleted) { return }
        $res = $null; try { $res = $gm.job.PS.EndInvoke($gm.job.Handle) } catch { Write-ErrorLog $_ }
        Stop-Worker $gm.job; $gm.job = $null; $gmTimer.Stop()
        Complete-GamesScan $res
    } catch { Write-ErrorLog $_ }
})

function Start-GameItem($it) {
    if (-not $it.Key) { Show-Toast "Open $($it.Title) from its launcher" $Gly.Info; return }
    if ($it.Key.StartsWith('"')) {
        $how = Get-GameStart $it
        if ($it.Own -and -not (Test-Path -LiteralPath $how.FilePath)) { Show-Toast "Can't find the file for $($it.Title). Did it move?" $Gly.Warn; return }
        Start-Process @how
    } else { Open-Thing $it.Key }
    Show-Toast "Starting $($it.Title)..." $Gly.Game
}
$ui.GamesGrid.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler] {
    param($s, $e)
    try {
        $b = $e.OriginalSource; $it = $b.Tag
        if ($it -isnot [Headroom.Item]) { return }
        switch ([string]$b.CommandParameter) {
            'play' { Start-GameItem $it }
            'folder' { Open-Thing $it.Path }
            'rules' { if ($it.Own) { Open-GameRules $it.Title '' ([IO.Path]::GetFileNameWithoutExtension((Split-Command $it.Key)[0])) } else { Open-GameRules $it.Title $it.Path '' } }
            'star' { Set-Favorite $it.Real (-not $it.Selected) }
            'edit' { Open-Shelf $it $null }
            'hide' { Set-GameHidden $it.Real $true; Show-Toast "Hid $($it.Title). Settings > Games tab brings it back" $Gly.Check }
            'uninstall' {
                if ($it.Own) { Remove-OwnGame $it; return }
                Open-Thing $it.Group
                if ($it.Group -like 'ms-settings*') { Show-Toast "Find $($it.Title) in the list to uninstall it" $Gly.Info }
            }
        }
    } catch { Write-ErrorLog $_ }
})
foreach ($n in 'SortOld', 'SortRecent', 'SortSize', 'SortName') { $ui[$n].Add_Checked({ try { Update-GameView } catch { Write-ErrorLog $_ } }) }
$ui.GameSearch.Add_TextChanged({ try { Update-GameView } catch { Write-ErrorLog $_ } })
$ui.BtnGamesScan.Add_Click({ Start-GamesScan })

# ================================================================== PC health
$HealthScript = {
    $ErrorActionPreference = 'SilentlyContinue'
    $r = New-Object System.Collections.ArrayList
    function Add-Check($id, $status, $title, $value, $sub, $detail, $action) { [void]$r.Add([pscustomobject]@{ Id = $id; Status = $status; Title = $title; Value = $value; Sub = $sub; Detail = $detail; Action = $action }) }

    $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    $name = ($cpu.Name -replace '\s+', ' ').Trim()
    $shouldHaveSmt = ($name -match 'Ryzen (5|7|9)' -and $name -notmatch '\b(3500X?|2300X|1300X|1200)\b') -or ($name -match 'Core.*i(7|9)-' -and $name -notmatch '9700')
    if ($cpu.NumberOfLogicalProcessors -gt $cpu.NumberOfCores) {
        Add-Check 'smt' 'good' 'CPU threads' "$($cpu.NumberOfCores) cores / $($cpu.NumberOfLogicalProcessors) threads" "$name - SMT / Hyper-Threading is on." $null $null
    } elseif ($shouldHaveSmt) {
        Add-Check 'smt' 'bad' 'SMT / Hyper-Threading looks turned off' "$($cpu.NumberOfCores) cores / $($cpu.NumberOfLogicalProcessors) threads" "Your $name can run 2 threads per core, but Windows only sees $($cpu.NumberOfLogicalProcessors). CPU-heavy games lose a lot of speed." 'How to fix: restart and enter the BIOS (usually Del or F2 while booting). Find "SMT Control" (AMD, often under Advanced > AMD CBS > CPU Common Options) or "Hyper-Threading" (Intel), set it to Enabled or Auto, then save and exit (F10).' $null
    } else {
        Add-Check 'smt' 'good' 'CPU threads' "$($cpu.NumberOfCores) cores / $($cpu.NumberOfLogicalProcessors) threads" "$name" $null $null
    }

    $mods = @(Get-CimInstance Win32_PhysicalMemory)
    $gb = [math]::Round((($mods | Measure-Object Capacity -Sum).Sum) / 1GB)
    $type = switch ([int]$mods[0].SMBIOSMemoryType) { 34 { 'DDR5' } 26 { 'DDR4' } 24 { 'DDR3' } default { 'RAM' } }
    $cfgSpeed = [int]$mods[0].ConfiguredClockSpeed; $rated = [int]$mods[0].Speed
    $jedec = ($type -eq 'DDR5' -and $cfgSpeed -le 4800) -or ($type -eq 'DDR4' -and $cfgSpeed -le 2666)
    if ($rated -gt $cfgSpeed -and $cfgSpeed -gt 0) {
        Add-Check 'ramspeed' 'bad' 'Memory is running slower than it can' "$cfgSpeed of $rated MT/s" "Your $type is rated for $rated MT/s but runs at $cfgSpeed." 'How to fix: in the BIOS turn on EXPO (AMD) or XMP (Intel) for your memory, then save and restart.' $null
    } elseif ($jedec) {
        Add-Check 'ramspeed' 'warn' 'Memory may be at its slow default speed' "$type at $cfgSpeed MT/s" "Most gaming $type is sold to run faster than $cfgSpeed MT/s, but only after you switch on its profile." 'How to check: look at the speed on your RAM box or listing (e.g. DDR5-6000). If it is higher, turn on EXPO (AMD) or XMP (Intel) in the BIOS. This is a safe, one-click setting and can make games noticeably smoother.' $null
    } else {
        Add-Check 'ramspeed' 'good' 'Memory speed' "$type at $cfgSpeed MT/s" 'Running at a fast profile.' $null $null
    }
    if ($mods.Count -eq 1) {
        Add-Check 'channels' 'warn' 'Only one memory stick' "1 x $gb GB" 'One stick runs in single-channel mode, which roughly halves memory bandwidth - games feel it.' 'How to fix: use two matching sticks in the slots your motherboard manual recommends (usually slots 2 and 4).' $null
    }
    if ($gb -lt 16) { Add-Check 'ramsize' 'bad' 'Not much memory' "$gb GB" 'Modern games want 16 GB, and many want more.' $null $null }
    elseif ($gb -lt 24) { Add-Check 'ramsize' 'warn' 'Memory is tight for new games' "$gb GB" 'Big games plus a browser and Discord can fill 16 GB. Optimize helps; 32 GB removes the problem.' $null $null }
    else { Add-Check 'ramsize' 'good' 'Memory amount' "$gb GB" 'Plenty for gaming.' $null $null }

    $gm = (Get-ItemProperty 'HKCU:\Software\Microsoft\GameBar').AutoGameModeEnabled
    if ($gm -eq 0) { Add-Check 'gamemode' 'warn' 'Windows Game Mode is off' 'Off' 'Game Mode stops Windows Update and other background work from interrupting games.' $null 'Turn on' }
    else { Add-Check 'gamemode' 'good' 'Windows Game Mode' 'On' 'Windows gives games priority while they run.' $null $null }

    $hist = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR').HistoricalCaptureEnabled
    if ($hist -eq 1) { Add-Check 'dvr' 'warn' 'Background recording is on' 'Recording' 'Xbox Game Bar keeps recording the last moments of every game, which costs performance.' $null 'Turn off' }
    else { Add-Check 'dvr' 'good' 'Background recording' 'Off' "Game Bar isn't recording in the background." $null $null }

    $hags = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers').HwSchMode
    if ($hags -eq 2) { Add-Check 'hags' 'good' 'Hardware-accelerated GPU scheduling' 'On' 'Lets your graphics card manage its own memory - slightly lower latency.' $null $null }
    else { Add-Check 'hags' 'info' 'Hardware-accelerated GPU scheduling is off' 'Off' 'Turning it on can lower latency a little in some games. It needs a restart.' $null 'Open setting' }

    $act = (powercfg /getactivescheme) -join ' '
    if ($act -match '\(([^)]+)\)') { $plan = $Matches[1] } else { $plan = 'Unknown' }
    if ($act -match 'a1841308-3541-4fab-bc81-f71556f20b4a') { Add-Check 'power' 'bad' 'Power saver plan is on' $plan 'Your CPU is being held back to save power.' $null 'Open setting' }
    else { Add-Check 'power' 'good' 'Power plan' $plan 'Headroom switches to High performance by itself while you play.' $null $null }

    $sys = [IO.DriveInfo]::new($env:SystemDrive)
    $freePct = $sys.AvailableFreeSpace / $sys.TotalSize
    $free = '{0:0} GB free' -f ($sys.AvailableFreeSpace / 1GB)
    if ($freePct -lt 0.08 -or $sys.AvailableFreeSpace -lt 15GB) { Add-Check 'disk' 'bad' "Drive $($env:SystemDrive) is almost full" $free 'Windows and games slow down and updates fail when the system drive is nearly full.' $null 'Open Cleanup' }
    elseif ($freePct -lt 0.15) { Add-Check 'disk' 'warn' "Drive $($env:SystemDrive) is getting full" $free 'Keep at least 15% free so Windows has room to work.' $null 'Open Cleanup' }
    else { Add-Check 'disk' 'good' "Drive $($env:SystemDrive) space" $free 'Plenty of room.' $null $null }

    foreach ($v in Get-CimInstance Win32_VideoController | Where-Object { $_.AdapterCompatibility -match 'AMD|Advanced Micro|NVIDIA|Intel' -and $_.Name -notmatch 'Basic|Virtual' }) {
        $age = $null; try { $age = [int]((Get-Date) - $v.DriverDate).TotalDays } catch {}
        $url = switch -regex ($v.AdapterCompatibility + $v.Name) { 'NVIDIA' { 'https://www.nvidia.com/en-us/drivers/'; break } 'AMD|Advanced Micro|Radeon' { 'https://www.amd.com/en/support/download/drivers.html'; break } default { 'https://www.intel.com/content/www/us/en/support/detect.html' } }
        $when = if ($age -ne $null) { if ($age -lt 31) { "$age days old" } else { "$([math]::Floor($age / 30)) months old" } } else { '' }
        if ($age -gt 180) { Add-Check "gpu|$url" 'warn' "Graphics driver is old ($($v.Name))" $when 'New drivers often add big fixes and speed-ups for recent games.' $null 'Get latest driver' }
        else { Add-Check "gpu|$url" 'good' "Graphics driver ($($v.Name))" $when 'Recent enough.' $null $null }
    }

    $count = 0
    $approved = @{}
    foreach ($k in 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run', 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder') {
        $p = Get-ItemProperty $k; if ($p) { foreach ($pr in $p.PSObject.Properties) { if ($pr.Value -is [byte[]]) { $approved[$pr.Name] = ($pr.Value[0] % 2 -eq 0) } } }
    }
    foreach ($k in 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run', 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run', 'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run') {
        $p = Get-ItemProperty $k; if ($p) { foreach ($pr in $p.PSObject.Properties) { if ($pr.Name -notlike 'PS*' -and $approved[$pr.Name] -ne $false) { $count++ } } }
    }
    foreach ($f in Get-ChildItem "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Startup" -File) { if ($f.Name -ne 'desktop.ini' -and $approved[$f.Name] -ne $false) { $count++ } }
    if ($count -gt 15) { Add-Check 'startup' 'warn' 'Lots of apps start with Windows' "$count apps" 'Each one uses memory from the moment you log in - even if you never open it.' $null 'Manage startup apps' }
    else { Add-Check 'startup' 'good' 'Startup apps' "$count apps" 'A reasonable number.' $null $null }

    $up = (Get-Date) - (Get-CimInstance Win32_OperatingSystem).LastBootUpTime
    if ($up.TotalDays -gt 7) { Add-Check 'uptime' 'info' 'Your PC hasn''t restarted in a while' "$([math]::Floor($up.TotalDays)) days" 'A restart now and then clears out memory leaks and finishes pending updates. (Shutting down with Fast Startup on does not count.)' $null $null }

    $ms = (Get-ItemProperty 'HKCU:\Control Panel\Mouse').MouseSpeed
    if ($ms -eq '1') { Add-Check 'mouse' 'info' 'Mouse acceleration is on' '"Enhance pointer precision"' 'Most players turn it off so aiming feels the same at any hand speed.' $null 'Open mouse settings' }
    $r
}

$healthCol = & $NewCol
$ui.HealthList.ItemsSource = $healthCol
$hl = @{ job = $null }

function Set-HealthArc([double]$pct) {
    $pct = [math]::Max(0.001, [math]::Min(0.999, $pct))
    $r = 43.5; $cx = 48; $cy = 48; $a = 2 * [math]::PI * $pct - [math]::PI / 2
    $x = $cx + $r * [math]::Cos($a); $y = $cy + $r * [math]::Sin($a)
    $large = if ($pct -gt 0.5) { 1 } else { 0 }
    $ui.HealthArc.Data = [Windows.Media.Geometry]::Parse(("M {0},{1} A {2},{2} 0 {3} 1 {4},{5}" -f $cx, ($cy - $r), $r, $large, $x.ToString([Globalization.CultureInfo]::InvariantCulture), $y.ToString([Globalization.CultureInfo]::InvariantCulture)))
}

function Start-HealthScan {
    if ($hl.job) { return }
    $ui.HealthTitle.Text = 'Checking your PC...'
    $hl.job = Start-Worker $HealthScript $null
    $hlTimer.Start()
}
function Complete-HealthScan($res) {
    $healthCol.Clear()
    $score = 100; $bad = 0; $warn = 0
    $order = @{ bad = 0; warn = 1; info = 2; good = 3 }
    $hl.last = @($res | Where-Object { $_ }); $hideIds = @($script:Cfg.hiddenChecks | Where-Object { $_ } | ForEach-Object { [string]$_.id })
    foreach ($h in $hl.last | Where-Object { $hideIds -notcontains (Get-CheckId $_.Id $_.Title) } | Sort-Object { $order[$_.Status] }) {
        $look = switch ($h.Status) { 'bad' { @($C.Rose, [string][char]0xEA39) } 'warn' { @($C.Amber, $Gly.Warn) } 'info' { @($C.Sky, $Gly.Info) } default { @($C.Teal, $Gly.Check) } }
        if ($h.Status -eq 'bad') { $score -= 15; $bad++ } elseif ($h.Status -eq 'warn') { $score -= 7; $warn++ }
        $healthCol.Add((New-Item2 @{ Title = $h.Title; Extra = $h.Value; Sub = $h.Sub; Detail = $h.Detail; Action = $h.Action; Key = $h.Id; Brush = $look[0]; Glyph = $look[1] }))
    }
    $score = [math]::Max(0, $score)
    $ui.HealthScore.Text = "$score"; Set-HealthArc ($score / 100)
    $ui.HealthTitle.Text = if ($bad + $warn -eq 0) { 'Your PC is in great shape' } elseif ($bad) { "$($bad + $warn) things are holding your PC back" } else { "$warn small things to improve" }
    $ui.HealthSub.Text = 'Red items cost the most performance. Fixes marked "How to fix" happen outside Windows (in the BIOS), so Headroom can only explain them.'
    Update-HiddenChecks
    try { Save-HealthScore $score } catch { Write-ErrorLog $_ }
}
$hlTimer = New-Object Windows.Threading.DispatcherTimer
$hlTimer.Interval = [TimeSpan]::FromMilliseconds(250)
$hlTimer.Add_Tick({
    try {
        if (-not $hl.job -or -not $hl.job.Handle.IsCompleted) { return }
        $res = $null; try { $res = $hl.job.PS.EndInvoke($hl.job.Handle) } catch { Write-ErrorLog $_ }
        Stop-Worker $hl.job; $hl.job = $null; $hlTimer.Stop()
        Complete-HealthScan $res
    } catch { Write-ErrorLog $_ }
})
$ui.HealthList.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler] {
    param($s, $e)
    try {
        $it = $e.OriginalSource.Tag
        if ($it -isnot [Headroom.Item]) { return }
        if ($e.OriginalSource.CommandParameter -eq 'hide') { Set-CheckHidden (Get-CheckId $it.Key $it.Title) $it.Title $true; return }
        $id = $it.Key
        switch -regex ($id) {
            '^gamemode$' { New-Item 'HKCU:\Software\Microsoft\GameBar' -Force | Out-Null; Set-ItemProperty 'HKCU:\Software\Microsoft\GameBar' AutoGameModeEnabled 1 -Type DWord; Show-Toast 'Game Mode turned on' $Gly.Check; Start-HealthScan }
            '^dvr$' { Set-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR' HistoricalCaptureEnabled 0 -Type DWord; Show-Toast 'Background recording turned off' $Gly.Check; Start-HealthScan }
            '^hags$' { Open-Thing 'ms-settings:display-advancedgraphics' }
            '^power$' { Open-Thing 'ms-settings:powersleep' }
            '^disk$' { $ui.NavCleanup.IsChecked = $true }
            '^gpu\|(.+)$' { Open-Thing $Matches[1] }
            '^startup$' { Open-Thing 'ms-settings:startupapps' }
            '^mouse$' { Start-Process rundll32.exe 'shell32.dll,Control_RunDLL main.cpl,,2' }
        }
    } catch { Write-ErrorLog $_ }
})
$ui.BtnHealthScan.Add_Click({ Start-HealthScan })

# ================================================================== cleanup
function Get-JunkDefs {
    $L = $env:LOCALAPPDATA; $R = $env:APPDATA
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $defs = @(
        @{ Key = 'temp';  Title = 'Temporary files'; Sub = 'Leftovers apps were supposed to delete (only files older than a day)'; Glyph = [string][char]0xE7C3; Paths = @($env:TEMP); MinAgeHours = 24; On = $true }
        @{ Key = 'crash'; Title = 'Crash dumps and error reports'; Sub = 'Saved when programs crash - only useful to developers'; Glyph = [string][char]0xEA39; Paths = @("$L\CrashDumps", "$L\Microsoft\Windows\WER\ReportArchive", "$L\Microsoft\Windows\WER\ReportQueue"); On = $true }
        @{ Key = 'shader'; Title = 'Graphics shader caches'; Sub = 'DirectX, AMD and NVIDIA caches. Fixes some glitches, but games stutter a little until they rebuild it'; Glyph = [string][char]0xE7F4; Paths = @("$L\D3DSCache", "$L\AMD\DxCache", "$L\AMD\DxcCache", "$L\AMD\VkCache", "$L\AMD\GLCache", "$L\NVIDIA\DXCache", "$L\NVIDIA\GLCache", "$L\NVIDIA Corporation\NV_Cache"); On = $false; Badge = 'Games may stutter once' }
        @{ Key = 'steamweb'; Title = 'Steam web cache'; Sub = 'Store and community pages Steam saved'; Glyph = [string][char]0xE774; Paths = @("$L\Steam\htmlcache"); Proc = 'steam'; On = $true }
        @{ Key = 'discord'; Title = 'Discord cache'; Sub = 'Images and videos Discord saved from chats'; Glyph = [string][char]0xE8BD; Paths = @("$R\discord\Cache", "$R\discord\Code Cache", "$R\discord\GPUCache"); Proc = 'Discord'; On = $true }
    )
    $browsers = @(
        @('Chrome', "$L\Google\Chrome\User Data", 'chrome'), @('Edge', "$L\Microsoft\Edge\User Data", 'msedge'),
        @('Brave', "$L\BraveSoftware\Brave-Browser\User Data", 'brave'), @('Opera', "$L\Opera Software\Opera Stable", 'opera'),
        @('Opera GX', "$L\Opera Software\Opera GX Stable", 'opera'), @('Vivaldi', "$L\Vivaldi\User Data", 'vivaldi')
    )
    foreach ($b in $browsers) {
        if (-not (Test-Path $b[1])) { continue }
        $paths = @()
        foreach ($prof in @($b[1]) + @(Get-ChildItem $b[1] -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^(Default|Profile \d+)$' } | ForEach-Object FullName)) {
            foreach ($sub in 'Cache', 'Code Cache', 'GPUCache') { if (Test-Path (Join-Path $prof $sub)) { $paths += (Join-Path $prof $sub) } }
        }
        if ($paths) { $defs += @{ Key = "br-$($b[0])"; Title = "$($b[0]) cache"; Sub = 'Saved copies of websites. Logins and history are not touched'; Glyph = [string][char]0xE774; Paths = $paths; Proc = $b[2]; On = $true } }
    }
    $ff = @(Get-ChildItem "$L\Mozilla\Firefox\Profiles\*\cache2" -Directory -ErrorAction SilentlyContinue | ForEach-Object FullName)
    if ($ff) { $defs += @{ Key = 'br-firefox'; Title = 'Firefox cache'; Sub = 'Saved copies of websites. Logins and history are not touched'; Glyph = [string][char]0xE774; Paths = $ff; Proc = 'firefox'; On = $true } }
    $bins = @(foreach ($d in [IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -eq 'Fixed' -and $_.IsReady }) { Join-Path $d.RootDirectory "`$Recycle.Bin\$sid" })
    $defs += @{ Key = 'recycle'; Title = 'Recycle Bin'; Sub = 'Files you already deleted'; Glyph = [string][char]0xE74D; Paths = $bins; On = $false; Badge = "Can't be undone" }
    $defs
}

$JunkMeasureScript = {
    param($defs)
    $ErrorActionPreference = 'SilentlyContinue'
    foreach ($d in $defs) {
        $total = 0L; $count = 0
        $cut = if ($d.MinAgeHours) { (Get-Date).AddHours(-$d.MinAgeHours) } else { [datetime]::MaxValue }
        foreach ($p in $d.Paths) {
            if (-not (Test-Path -LiteralPath $p)) { continue }
            foreach ($f in Get-ChildItem -LiteralPath $p -Recurse -File -Force) {
                if ($d.Key -eq 'recycle' -and $f.Name -eq 'desktop.ini') { continue }
                if ($f.LastWriteTime -lt $cut) { $total += $f.Length; $count++ }
            }
        }
        [pscustomobject]@{ Key = $d.Key; Bytes = $total; Count = $count }
    }
}

$JunkCleanScript = {
    param($job)
    $ErrorActionPreference = 'SilentlyContinue'
    $freed = 0L
    foreach ($d in $job.defs) {
        $job.current = $d.Title
        if ($d.Key -eq 'recycle') { $before = $d.Bytes; Clear-RecycleBin -Force -ErrorAction SilentlyContinue; $freed += $before; continue }
        $cut = if ($d.MinAgeHours) { (Get-Date).AddHours(-$d.MinAgeHours) } else { [datetime]::MaxValue }
        foreach ($p in $d.Paths) {
            if (-not (Test-Path -LiteralPath $p)) { continue }
            foreach ($f in Get-ChildItem -LiteralPath $p -Recurse -File -Force) {
                if ($f.LastWriteTime -ge $cut) { continue }
                $len = $f.Length
                try { [IO.File]::Delete($f.FullName); $freed += $len } catch {}
            }
            # remove folders left empty (never the top folder itself)
            Get-ChildItem -LiteralPath $p -Recurse -Directory -Force | Sort-Object { $_.FullName.Length } -Descending | ForEach-Object { try { [IO.Directory]::Delete($_.FullName, $false) } catch {} }
        }
        $job.done++
    }
    $job.freed = $freed
    $job.finished = $true
}

$junkCol = & $NewCol; $ui.JunkList.ItemsSource = $junkCol
$driveCol = & $NewCol; $ui.DriveList.ItemsSource = $driveCol
$cl = @{ job = $null; mode = ''; defs = @(); sync = $null; folder = $env:USERPROFILE; tab = 'junk' }

function Update-Drives {
    $driveCol.Clear()
    foreach ($d in [IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -eq 'Fixed' -and $_.IsReady }) {
        $used = 1 - $d.AvailableFreeSpace / $d.TotalSize
        $br = if ($used -gt 0.9) { $C.GaugeHigh } elseif ($used -gt 0.8) { $C.GaugeMid } else { $C.GaugeOk }
        $label = if ($d.VolumeLabel) { "$($d.Name.TrimEnd('\')) $($d.VolumeLabel)" } else { $d.Name.TrimEnd('\') }
        $driveCol.Add((New-Item2 @{ Title = $label; Sub = "$(Format-Bytes $d.AvailableFreeSpace) free of $(Format-Bytes $d.TotalSize)"; Number = [math]::Round(250 * $used); Brush = $br }))
    }
}

function Update-JunkTotal {
    $sel = @($junkCol | Where-Object { $_.Selected })
    $sum = ($sel | Measure-Object Bytes -Sum).Sum
    $ui.JunkTotal.Text = if ($sel.Count) { "$(Format-Bytes $sum) selected" } else { 'Nothing selected' }
    $ui.BtnJunkClean.IsEnabled = ($sel.Count -gt 0) -and -not $cl.job
}

function Start-JunkScan {
    if ($cl.job) { return }
    $junkCol.Clear(); $ui.JunkLoading.Visibility = 'Visible'; $ui.JunkLoading.Text = 'Measuring junk files...'
    $cl.defs = @(Get-JunkDefs)
    $cl.mode = 'measure'; $cl.job = Start-Worker $JunkMeasureScript $cl.defs
    $clTimer.Start(); Update-JunkTotal
}

function Complete-JunkScan($res) {
    $sizes = @{}; foreach ($r in @($res)) { if ($r) { $sizes[$r.Key] = $r } }
    $running = @{}; foreach ($p in Get-SessionProcs) { $running[$p.ProcessName.ToLower()] = $true }
    foreach ($d in $cl.defs) {
        $sz = $sizes[$d.Key]; if (-not $sz -or $sz.Bytes -le 0) { continue }
        $busy = $d.Proc -and $running[$d.Proc.ToLower()]
        $badge = if ($busy) { "Close $(($d.Title -replace ' (web )?cache$', '')) first" } else { $d.Badge }
        $it = New-Item2 @{ Title = $d.Title; Sub = $d.Sub; Glyph = $d.Glyph; Brush = $C.Muted; Extra = (Format-Bytes $sz.Bytes); Bytes = $sz.Bytes; Key = $d.Key; Badge = $badge
                           Brush2 = $(if ($busy) { $C.Faint } elseif ($d.Badge) { $C.Amber } else { $C.Teal }); Flag = (-not $busy); Selected = ($d.On -and -not $busy) }
        $it.Data = $d
        $it.Add_PropertyChanged({ Update-JunkTotal })
        $junkCol.Add($it)
    }
    $ui.JunkLoading.Visibility = if ($junkCol.Count) { 'Collapsed' } else { 'Visible' }
    if (-not $junkCol.Count) { $ui.JunkLoading.Text = 'No junk found - nice and clean.' }
    Update-JunkTotal
}

function Start-JunkClean {
    $sel = @($junkCol | Where-Object { $_.Selected })
    if (-not $sel.Count) { return }
    $defs = @(foreach ($it in $sel) { $d = $it.Data.Clone(); $d.Bytes = $it.Bytes; $d })
    $sync = [hashtable]::Synchronized(@{ defs = $defs; done = 0; current = ''; freed = 0L; finished = $false })
    $cl.sync = $sync; $cl.mode = 'clean'
    $cl.job = Start-Worker $JunkCleanScript $sync
    $ui.JunkTotal.Text = 'Cleaning...'; $ui.BtnJunkClean.IsEnabled = $false
    $clTimer.Start()
}

# ---- large files and duplicates
# Files and folders Windows needs. They are never listed, so they can't be recycled by mistake.
$Protect = @{
    # whole folders skipped while scanning (matched against the folder's full path)
    dir  = '^[A-Za-z]:\\(\$[^\\]*|Windows|System Volume Information|Recovery|Boot|EFI|PerfLogs|Config\.Msi|OneDriveTemp)$|\\(Windows|WinSxS|WindowsApps|System32|SysWOW64|\$Recycle\.Bin|ProgramData\\Microsoft|ProgramData\\Packages|AppData\\Local\\Microsoft|AppData\\Local\\Packages|AppData\\Roaming\\Microsoft)$'
    # anywhere a path contains these, the file is off limits (used as a last check before recycling)
    path = '^[A-Za-z]:\\(\$[^\\]*|Windows|System Volume Information|Recovery|Boot|EFI)\\|\\(WinSxS|WindowsApps|System32|SysWOW64)\\'
    # system files by name: hibernation, page and swap files, boot files, your Windows profile
    name = '^(hiberfil|pagefile|swapfile)\.sys$|^dumpstack\.log(\.tmp)?$|^(bootmgr|bootnxt|bootsect\.bak)$|^ntuser\.(dat|ini|pol)|^usrclass\.dat|^desktop\.ini$|^(iconcache|thumbcache).*\.db$'
    # drivers and program libraries
    ext  = '\.(sys|dll|drv|efi|mui|ocx|cpl)$'
}
function Test-ProtectedFile([string]$path) {
    if ($path -match $Protect.path) { return $true }
    $nm = [IO.Path]::GetFileName($path)
    if ($nm -match $Protect.name -or $nm -match $Protect.ext) { return $true }
    try { if ([IO.File]::GetAttributes($path) -band [IO.FileAttributes]::System) { return $true } } catch {}
    $false
}

$FileScanScript = {
    param($job)
    $ErrorActionPreference = 'SilentlyContinue'
    $skipDir = $job.protect.dir
    # System files (hiberfil.sys, pagefile.sys ...) and cloud-only files that aren't really on this PC are skipped
    $skipAttr = 0x4 -bor 0x1000 -bor 0x400000   # System, Offline, RecallOnDataAccess
    $files = New-Object System.Collections.ArrayList
    $stack = New-Object System.Collections.Stack; $stack.Push($job.folder)
    $min = [long]$job.min
    while ($stack.Count) {
        if ($job.cancel) { break }
        $d = $stack.Pop(); $job.current = $d
        try {
            foreach ($f in (New-Object IO.DirectoryInfo($d)).EnumerateFiles()) {
                $job.scanned++
                if ([int]$f.Attributes -band $skipAttr) { continue }
                if ($f.Name -match $job.protect.name -or $f.Name -match $job.protect.ext) { continue }
                if ($f.Length -ge $min) { [void]$files.Add([pscustomobject]@{ Path = $f.FullName; Bytes = $f.Length; Modified = $f.LastWriteTime; Created = $f.CreationTime }) }
            }
        } catch {}
        try {
            foreach ($sd in (New-Object IO.DirectoryInfo($d)).EnumerateDirectories()) {
                if ($sd.Attributes -band ([IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::System)) { continue }
                if ($sd.FullName -match $skipDir) { continue }
                if ($job.mode -eq 'dupes' -and $sd.FullName -match '\\(steamapps|Epic Games|XboxGames|Riot Games|Program Files( \(x86\))?|ProgramData|AppData|node_modules|\.git)$') { continue }
                $stack.Push($sd.FullName)
            }
        } catch {}
    }
    if ($job.mode -eq 'large') { $job.result = @($files | Sort-Object Bytes -Descending | Select-Object -First 300); $job.finished = $true; return }

    # duplicates: same size -> same first 64 KB -> same full SHA-256
    $groups = @()
    $bySize = $files | Group-Object Bytes | Where-Object { $_.Count -gt 1 }
    $md5 = [Security.Cryptography.MD5]::Create(); $sha = [Security.Cryptography.SHA256]::Create()
    $n = 0; $todo = @($bySize).Count
    foreach ($sg in $bySize) {
        if ($job.cancel) { break }
        $n++; $job.current = "Comparing files ($n of $todo groups)"
        $byHead = @{}
        foreach ($f in $sg.Group) {
            try {
                $fs = [IO.File]::OpenRead($f.Path); $buf = New-Object byte[] 65536; $read = $fs.Read($buf, 0, 65536); $fs.Close()
                $h = [BitConverter]::ToString($md5.ComputeHash($buf, 0, $read)); if (-not $byHead[$h]) { $byHead[$h] = @() }; $byHead[$h] += $f
            } catch {}
        }
        foreach ($hg in $byHead.Values) {
            if (@($hg).Count -lt 2) { continue }
            $byFull = @{}
            foreach ($f in $hg) { try { $fs = [IO.File]::OpenRead($f.Path); $h = [BitConverter]::ToString($sha.ComputeHash($fs)); $fs.Close(); if (-not $byFull[$h]) { $byFull[$h] = @() }; $byFull[$h] += $f } catch {} }
            foreach ($fg in $byFull.Values) { if (@($fg).Count -gt 1) { $groups += , @($fg | Sort-Object Created) } }
        }
    }
    $job.result = @($groups | Sort-Object { $_[0].Bytes * ($_.Count - 1) } -Descending | Select-Object -First 200)
    $job.finished = $true
}

$largeCol = & $NewCol; $ui.LargeList.ItemsSource = $largeCol
$dupCol = & $NewCol; $ui.DupList.ItemsSource = $dupCol
$GamePathPattern = '\\(steamapps|Epic Games|XboxGames|Riot Games|GOG Games|EA Games|Ubisoft Game Launcher)\\'

function New-FileRow($f) {
    $name = [IO.Path]::GetFileName($f.Path); $dir = [IO.Path]::GetDirectoryName($f.Path)
    $lock = $null; $warn = $null
    if ($f.Path -match $GamePathPattern) { $lock = 'Game file' }
    elseif ($f.Path -match '\\(Program Files( \(x86\))?|ProgramData)\\') { $lock = 'Program file' }
    elseif ($f.Path -match '\\AppData\\') { $warn = 'App data' }
    $ext = [IO.Path]::GetExtension($name).ToLower()
    $glyph = switch -regex ($ext) { '\.(mp4|mkv|mov|avi|webm)$' { [string][char]0xE714 } '\.(zip|rar|7z|tar|gz)$' { [string][char]0xF012 } '\.(iso|img|vhdx?)$' { [string][char]0xE958 } '\.(exe|msi)$' { [string][char]0xE756 } '\.(png|jpe?g|psd|blend|fbx)$' { [string][char]0xEB9F } default { [string][char]0xE8A5 } }
    $it = New-Item2 @{ Title = $name; Sub = $dir; Extra = (Format-Bytes $f.Bytes); Bytes = $f.Bytes; Path = $f.Path; Glyph = $glyph; Brush = $C.Muted; Flag = (-not $lock); Action = 'reveal'
                       Badge = $(if ($lock) { $lock } elseif ($warn) { $warn } else { $f.Modified.ToString('MMM yyyy') }); Brush2 = $(if ($lock) { $C.Faint } elseif ($warn) { $C.Amber } else { $C.Muted }) }
    $it.Add_PropertyChanged({ param($s, $e) if ($e.PropertyName -eq 'Selected') { Update-FileTotal } })
    $it
}

function Get-FileRows { if ($cl.tab -eq 'large') { @($largeCol) } else { foreach ($grp in $dupCol) { $grp.Data } } }
function Update-FileTotal {
    $sel = @(Get-FileRows | Where-Object { $_.Selected })
    $sum = ($sel | Measure-Object Bytes -Sum).Sum
    $ui.FileTotal.Text = if ($sel.Count) { "$($sel.Count) files - $(Format-Bytes $sum) selected" } else { 'Nothing selected' }
    $ui.BtnFileRecycle.IsEnabled = ($sel.Count -gt 0) -and -not $cl.job
}

function Show-CleanTab([string]$tab) {
    $cl.tab = $tab
    $ui.JunkPanel.Visibility = if ($tab -eq 'junk') { 'Visible' } else { 'Collapsed' }
    $ui.ClipPanel.Visibility = if ($tab -eq 'clips') { 'Visible' } else { 'Collapsed' }
    if ($tab -eq 'clips') { $ui.FilePanel.Visibility = 'Collapsed'; if (-not $cp.ran) { Start-ClipScan }; return }
    $ui.FilePanel.Visibility = if ($tab -eq 'junk') { 'Collapsed' } else { 'Visible' }
    $ui.LargeList.Visibility = if ($tab -eq 'large') { 'Visible' } else { 'Collapsed' }
    $ui.DupList.Visibility = if ($tab -eq 'dupes') { 'Visible' } else { 'Collapsed' }
    $ui.MinSizeBox.Visibility = if ($tab -eq 'large') { 'Visible' } else { 'Collapsed' }
    $ui.BtnDupAuto.Visibility = if ($tab -eq 'dupes') { 'Visible' } else { 'Collapsed' }
    $ui.FileFolder.Text = $cl.folder
    if ($tab -eq 'large') { $ui.FileTitle.Text = 'Large files'; $ui.FileSub.Text = 'The biggest files in a folder. Windows system files (like hiberfil.sys and pagefile.sys) are never listed, and game and program files are locked so nothing breaks.' }
    if ($tab -eq 'dupes') { $ui.FileTitle.Text = 'Duplicate files'; $ui.FileSub.Text = 'Files that are exactly the same, byte for byte (1 MB and bigger). Windows, game, program and app folders are skipped.' }
    if (-not $cl.job) { $ui.FileStatus.Text = if (($tab -eq 'large' -and $largeCol.Count) -or ($tab -eq 'dupes' -and $dupCol.Count)) { '' } else { 'Pick a folder (or a whole drive) and press Scan.' } }
    Update-FileTotal
}

function Start-FileScan {
    if ($cl.job) { return }
    $mode = $cl.tab
    $min = if ($mode -eq 'dupes') { 1MB } elseif ($ui.Min250.IsChecked) { 250MB } elseif ($ui.Min5G.IsChecked) { 5GB } else { 1GB }
    $sync = [hashtable]::Synchronized(@{ folder = $cl.folder; mode = $mode; min = $min; scanned = 0; current = ''; cancel = $false; finished = $false; result = $null; protect = $Protect })
    $cl.sync = $sync; $cl.mode = $mode
    if ($mode -eq 'large') { $largeCol.Clear() } else { $dupCol.Clear() }
    $cl.job = Start-Worker $FileScanScript $sync
    $ui.BtnFileScan.Content = 'Stop'; $clTimer.Start(); Update-FileTotal
}

function Complete-FileScan {
    $res = @($cl.sync.result)
    $ui.BtnFileScan.Content = 'Scan'
    if ($cl.mode -eq 'large') {
        foreach ($f in $res) { if ($f) { $largeCol.Add((New-FileRow $f)) } }
        $ui.FileStatus.Text = if ($largeCol.Count) { "Checked $('{0:N0}' -f $cl.sync.scanned) files. Showing the $($largeCol.Count) biggest." } else { "Checked $('{0:N0}' -f $cl.sync.scanned) files - nothing that big here." }
    } else {
        $waste = 0L
        foreach ($grp in $res) {
            if (-not $grp) { continue }
            $rows = & $NewCol
            foreach ($f in $grp) { $rows.Add((New-FileRow $f)) }
            $waste += [long]$grp[0].Bytes * (@($grp).Count - 1)
            $gi = New-Item2 @{ Title = [IO.Path]::GetFileName($grp[0].Path); Sub = "$(@($grp).Count) copies - $(Format-Bytes $grp[0].Bytes) each" }
            $gi.Data = $rows
            $dupCol.Add($gi)
        }
        $ui.FileStatus.Text = if ($dupCol.Count) { "Checked $('{0:N0}' -f $cl.sync.scanned) files. Found $($dupCol.Count) sets of duplicates - removing the extra copies frees $(Format-Bytes $waste)." } else { "Checked $('{0:N0}' -f $cl.sync.scanned) files - no duplicates found." }
    }
    $cl.mode = ''; Update-FileTotal
}

function Invoke-RecycleSelected {
    $sel = @(Get-FileRows | Where-Object { $_.Selected -and $_.Flag })
    $ok = 0; $bytes = 0L; $kept = 0
    foreach ($it in $sel) {
        if (Test-ProtectedFile $it.Path) { $kept++; $it.Selected = $false; continue }
        try { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($it.Path, 'OnlyErrorDialogs', 'SendToRecycleBin'); $ok++; $bytes += $it.Bytes } catch { Write-ErrorLog $_ }
    }
    if ($cl.tab -eq 'large') { foreach ($it in $sel) { if (-not (Test-Path -LiteralPath $it.Path)) { [void]$largeCol.Remove($it) } } }
    else {
        foreach ($grp in @($dupCol)) {
            foreach ($it in @($grp.Data)) { if (-not (Test-Path -LiteralPath $it.Path)) { [void]$grp.Data.Remove($it) } }
            if ($grp.Data.Count -lt 2) { [void]$dupCol.Remove($grp) }
        }
    }
    $msg = "Moved $ok files ($(Format-Bytes $bytes)) to the Recycle Bin"
    if ($kept) { $msg += " - skipped $kept Windows file" + $(if ($kept -gt 1) { 's' } else { '' }) }
    Show-Toast $msg $Gly.Check
    Update-Drives; Update-FileTotal
}

$clTimer = New-Object Windows.Threading.DispatcherTimer
$clTimer.Interval = [TimeSpan]::FromMilliseconds(250)
$clTimer.Add_Tick({
    try {
        if ($cl.mode -in 'large', 'dupes' -and $cl.sync) { $ui.FileStatus.Text = "Scanning... $('{0:N0}' -f $cl.sync.scanned) files checked   $($cl.sync.current)" }
        if ($cl.mode -eq 'clean' -and $cl.sync) { $ui.JunkTotal.Text = "Cleaning $($cl.sync.current)..." }
        if (-not $cl.job -or -not $cl.job.Handle.IsCompleted) { return }
        $res = $null; try { $res = $cl.job.PS.EndInvoke($cl.job.Handle) } catch { Write-ErrorLog $_ }
        Stop-Worker $cl.job; $cl.job = $null; $clTimer.Stop()
        switch ($cl.mode) {
            'measure' { $cl.mode = ''; Complete-JunkScan $res }
            'clean' { $cl.mode = ''; Show-Toast "Cleaned up $(Format-Bytes $cl.sync.freed)" $Gly.Check; Update-Drives; Start-JunkScan }
            default { Complete-FileScan }
        }
    } catch { Write-ErrorLog $_ }
})

$ui.TabJunk.Add_Checked({ Show-CleanTab 'junk' })
$ui.TabClips.Add_Checked({ Show-CleanTab 'clips' })
$ui.TabLarge.Add_Checked({ Show-CleanTab 'large' })
$ui.TabDupes.Add_Checked({ Show-CleanTab 'dupes' })
$ui.BtnJunkScan.Add_Click({ Start-JunkScan })
$ui.BtnJunkClean.Add_Click({
    if (@($junkCol | Where-Object { $_.Selected -and $_.Key -eq 'recycle' }).Count) {
        Show-Confirm -Title 'Empty the Recycle Bin?' -Lead 'These will be cleaned up:' -Names @($junkCol | Where-Object { $_.Selected } | ForEach-Object Title) `
            -Foot "Files in the Recycle Bin are gone for good after this. Everything else here is rebuilt automatically." -HoldText 'Hold to clean' -OnConfirm { Start-JunkClean }
    } else { Start-JunkClean }
})
$ui.BtnWinCleanup.Add_Click({ Open-Thing 'cleanmgr.exe' })
$ui.BtnPickFolder.Add_Click({
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = 'Pick a folder or a whole drive to scan'; $dlg.SelectedPath = $cl.folder
    if ($dlg.ShowDialog() -eq 'OK') { $cl.folder = $dlg.SelectedPath; $ui.FileFolder.Text = $cl.folder }
})
$ui.BtnFileScan.Add_Click({ if ($cl.job -and $cl.sync) { $cl.sync.cancel = $true } else { Start-FileScan } })
$ui.BtnDupAuto.Add_Click({ foreach ($grp in $dupCol) { $first = $true; foreach ($it in $grp.Data) { if ($it.Flag) { $it.Selected = -not $first }; $first = $false } } })
$ui.BtnFileRecycle.Add_Click({
    $sel = @(Get-FileRows | Where-Object { $_.Selected -and $_.Flag })
    if (-not $sel.Count) { return }
    if ($cl.tab -eq 'dupes') {
        foreach ($grp in $dupCol) { if (@($grp.Data | Where-Object { -not $_.Selected }).Count -eq 0) { Show-Toast "Keep at least one copy of $($grp.Title)" $Gly.Warn; return } }
    }
    Show-Confirm -Title $(if ($sel.Count -eq 1) { "Recycle $($sel[0].Title)?" } else { "Recycle $($sel.Count) files?" }) -Lead "These go to the Recycle Bin ($(Format-Bytes (($sel | Measure-Object Bytes -Sum).Sum))):" `
        -Names @($sel | Select-Object -First 40 | ForEach-Object Title) -Foot 'Changed your mind? You can restore them from the Recycle Bin until you empty it.' -HoldText 'Hold to recycle' -OnConfirm { Invoke-RecycleSelected }
})
$ui.LargeList.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler] { param($s, $e) $it = $e.OriginalSource.Tag; if ($it -is [Headroom.Item] -and $it.Path) { Start-Process explorer.exe "/select,`"$($it.Path)`"" } })
$ui.DupList.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler] { param($s, $e) $it = $e.OriginalSource.Tag; if ($it -is [Headroom.Item] -and $it.Path) { Start-Process explorer.exe "/select,`"$($it.Path)`"" } })

# ================================================================== in-game overlay
$OverlayXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent" Topmost="True" ShowInTaskbar="False" ShowActivated="False"
        SizeToContent="WidthAndHeight" ResizeMode="NoResize" Focusable="False" FontFamily="Segoe UI Variable Text, Segoe UI" FontSize="13">
  <Border x:Name="OvBox" CornerRadius="11" Background="#C40A0E18" BorderBrush="#30FFFFFF" BorderThickness="1" Padding="12,7,2,8">
    <StackPanel x:Name="OvStack" Orientation="Horizontal"/>
  </Border>
</Window>
'@
$ov = @{ gpu = @(); vram = @(); refreshed = [datetime]::MinValue; auto = $false; vals = [ordered]@{}; moving = $false; busy = $false }

function Get-OverlayWindow {
    if ($script:OverlayWin) { return $script:OverlayWin }
    $w = [Windows.Markup.XamlReader]::Parse($OverlayXaml)
    $w.Resources['Accent'] = $win.Resources['Accent'].PSObject.BaseObject
    $w.Add_SourceInitialized({ param($s, $e) [Headroom.Overlay]::MakeClickThrough((New-Object Windows.Interop.WindowInteropHelper($s)).Handle) })
    $w.Add_SizeChanged({ if (-not $ov.moving) { Set-OverlayPosition } })
    $w.Add_MouseLeftButtonDown({ try { if ($ov.moving) { $script:OverlayWin.DragMove(); Save-OverlaySpot } } catch { Write-ErrorLog $_ } })
    $script:OverlayWin = $w
    Update-OverlayLook
    $w
}
function Set-OverlayPosition {
    $w = $script:OverlayWin; if (-not $w) { return }
    $wa = [Windows.SystemParameters]::WorkArea; $m = 14
    if ([double]$script:Cfg.ovX -ge 0) {
        # a spot you picked yourself: kept as a fraction of the screen, and never off the edge
        $w.Left = [math]::Max($wa.Left, [math]::Min($wa.Right - $w.ActualWidth, $wa.Left + $wa.Width * [double]$script:Cfg.ovX - $w.ActualWidth / 2))
        $w.Top = [math]::Max($wa.Top, [math]::Min($wa.Bottom - $w.ActualHeight, $wa.Top + $wa.Height * [double]$script:Cfg.ovY - $w.ActualHeight / 2))
        return
    }
    $pos = [string]$script:Cfg.overlayCorner
    $w.Left = if ($pos -like '*L') { $wa.Left + $m } else { $wa.Right - $w.ActualWidth - $m }
    $w.Top = if ($pos -like 'T*') { $wa.Top + $m } else { $wa.Bottom - $w.ActualHeight - $m }
}
function Update-GpuCounters {
    try {
        $cat = New-Object Diagnostics.PerformanceCounterCategory('GPU Engine')
        $ov.gpu = @($cat.GetInstanceNames() | Where-Object { $_ -like '*engtype_3D' } | ForEach-Object { $pc = New-Object Diagnostics.PerformanceCounter('GPU Engine', 'Utilization Percentage', $_, $true); [void]$pc.NextValue(); $pc })
        $cat2 = New-Object Diagnostics.PerformanceCounterCategory('GPU Adapter Memory')
        $ov.vram = @($cat2.GetInstanceNames() | ForEach-Object { New-Object Diagnostics.PerformanceCounter('GPU Adapter Memory', 'Dedicated Usage', $_, $true) })
    } catch { $ov.gpu = @(); $ov.vram = @() }
    $ov.refreshed = Get-Date
}
function Set-OvText($tb, [double]$pct) {
    $tb.Text = '{0:0}%' -f $pct
    $tb.Foreground = if ($pct -ge 90) { $C.Rose } elseif ($pct -ge 75) { $C.Amber } else { [Windows.Media.Brushes]::White }
}
function Update-Overlay {
    $w = $script:OverlayWin; if (-not $w -or -not $w.IsVisible) { return }
    if (((Get-Date) - $ov.refreshed).TotalSeconds -gt 15) { Update-GpuCounters }
    $g3d = 0.0; foreach ($pc in $ov.gpu) { try { $g3d += $pc.NextValue() } catch {} }
    $vr = 0.0; foreach ($pc in $ov.vram) { try { $vr = [math]::Max($vr, $pc.NextValue()) } catch {} }
    foreach ($k in @($ov.vals.Keys)) {
        $tb = $ov.vals[$k]
        switch ($k) {
            'cpu' { Set-OvText $tb $st.cpuT }
            'ram' { Set-OvText $tb $st.ramT }
            'gpu' { Set-OvText $tb ([math]::Min(100, $g3d)) }
            'vram' { $tb.Text = '{0:0.0} GB' -f ($vr / 1GB) }
            'clock' { $tb.Text = (Get-Date).ToString('t') }
            'played' { $tb.Text = if ($st.playPath -and $st.playStart) { $sp = (Get-Date) - $st.playStart; '{0}:{1:00}' -f [math]::Floor($sp.TotalHours), $sp.Minutes } else { '0:00' } }
        }
    }
}
function Show-Overlay([bool]$show) {
    $w = Get-OverlayWindow
    if ($show) { Update-GpuCounters; $w.Show(); Set-OverlayPosition; Update-Overlay; $ovTimer.Start() }
    else { if ($ov.moving) { Set-OverlayMoving $false }; $w.Hide(); $ovTimer.Stop(); $ov.gpu = @(); $ov.vram = @() }
}
function Switch-Overlay { $w = Get-OverlayWindow; Show-Overlay (-not $w.IsVisible); $ov.auto = $false }

$ovTimer = New-Object Windows.Threading.DispatcherTimer
$ovTimer.Interval = [TimeSpan]::FromSeconds(1)
$ovTimer.Add_Tick({
    try {
        # the gauges normally sample only while the main window is visible
        if (-not ($win.IsVisible -and $win.WindowState -ne 'Minimized')) {
            $st.ramT = 100 * (1 - [double]$ci.AvailablePhysicalMemory / [double]$ci.TotalPhysicalMemory)
            if ($cpuCounter) { try { $st.cpuT = [math]::Min(100, $cpuCounter.NextValue()) } catch {} }
        }
        Update-Overlay
    } catch { Write-ErrorLog $_ }
})

# Ctrl+Shift+H, through the main window's message loop
try {
$hk = (New-Object Windows.Interop.WindowInteropHelper($win)).EnsureHandle()
$hwndSrc = [Windows.Interop.HwndSource]::FromHwnd($hk)
$hwndSrc.AddHook([Windows.Interop.HwndSourceHook] {
    param([IntPtr]$hwnd, [int]$msg, [IntPtr]$wParam, [IntPtr]$lParam, [ref]$handled)
    if ($msg -eq 0x0312 -and $wParam.ToInt32() -eq 0x4852) { try { Switch-Overlay } catch { Write-ErrorLog $_ }; $handled.Value = $true }
    [IntPtr]::Zero
})
$script:HotkeyOk = [Headroom.Hotkey]::RegisterHotKey($hk, 0x4852, 0x2 -bor 0x4 -bor 0x4000, 0x48)
$script:HotkeyHwnd = $hk
} catch { Write-ErrorLog $_ }

function Register-OverlayGame([bool]$running) {
    if ($running -and (Test-GameRule 'overlay')) { $ov.auto = $true; Show-Overlay $true }
    elseif (-not $running -and $ov.auto) { $ov.auto = $false; Show-Overlay $false }
}

$ui.SetOverlay.IsChecked = [bool]$script:Cfg.overlayAuto
$ui.SetOverlay.Add_Click({ $script:Cfg.overlayAuto = [bool]$ui.SetOverlay.IsChecked; Save-Config })
$ui.BtnOverlayReset.Add_Click({
    try {
        $script:Cfg.overlayAuto = [bool]$ConfigDefaults.overlayAuto; $ui.SetOverlay.IsChecked = $script:Cfg.overlayAuto
        $script:Cfg.overlayCorner = $ConfigDefaults.overlayCorner; $ui.OvTR.IsChecked = $true
        Reset-OverlayDesign; Save-Config; Set-OverlayPosition
        Show-Toast 'Overlay is back to normal' $Gly.Undo
    } catch { Write-ErrorLog $_ }
})
foreach ($n in 'OvTL', 'OvTR', 'OvBL', 'OvBR') {
    if ($ui[$n].Tag -eq $script:Cfg.overlayCorner -and [double]$script:Cfg.ovX -lt 0) { $ui[$n].IsChecked = $true }
    $ui[$n].Add_Checked({ $script:Cfg.overlayCorner = [string]$this.Tag; $script:Cfg.ovX = -1.0; $script:Cfg.ovY = -1.0; Save-Config; Set-OverlayPosition })
}
$ui.BtnOverlayTest.Add_Click({ Switch-Overlay })

# ================================================================== updates (GitHub Releases)
$UpdateCheckScript = {
    param($repo)
    $ErrorActionPreference = 'Stop'
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    try {
        $r = Invoke-RestMethod "https://api.github.com/repos/$repo/releases/latest" -Headers @{ 'User-Agent' = 'Headroom-Updater'; Accept = 'application/vnd.github+json' } -TimeoutSec 20
        $asset = @($r.assets | Where-Object { $_.name -eq 'Headroom.exe' })[0]
        # Release notes must stay empty (Headroom 2.1 crashes on them), so the real notes live in whats-new.txt next to the source of that version.
        $notes = $r.body
        if (-not $notes) {
            try { $notes = [string](Invoke-WebRequest "https://raw.githubusercontent.com/$repo/$($r.tag_name)/whats-new.txt" -Headers @{ 'User-Agent' = 'Headroom-Updater' } -UseBasicParsing -TimeoutSec 10).Content } catch { $notes = '' }
        }
        [pscustomobject]@{ Ok = $true; Tag = $r.tag_name; Name = $r.name; Notes = $notes; Page = $r.html_url; Url = $asset.browser_download_url; Size = [long]$asset.size; Digest = $asset.digest }
    } catch {
        $code = 0; try { $code = [int]$_.Exception.Response.StatusCode } catch {}
        [pscustomobject]@{ Ok = $false; NoRelease = ($code -eq 404); Error = $_.Exception.Message }
    }
}
$UpdateDownloadScript = {
    param($job)
    $ErrorActionPreference = 'Stop'
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    try {
        New-Item -ItemType Directory -Force (Split-Path $job.target) | Out-Null
        Invoke-WebRequest $job.url -OutFile $job.target -Headers @{ 'User-Agent' = 'Headroom-Updater' } -UseBasicParsing -TimeoutSec 300
        $f = Get-Item $job.target
        if ($job.size -and $f.Length -ne $job.size) { throw "Download was incomplete ($($f.Length) of $($job.size) bytes)" }
        if ($job.digest -match '^sha256:([0-9a-fA-F]{64})$') {
            if ((Get-FileHash $job.target -Algorithm SHA256).Hash -ne $Matches[1].ToUpper()) { throw "Downloaded file didn't match GitHub's checksum" }
        }
        $job.ok = $true
    } catch { $job.ok = $false; $job.error = $_.Exception.Message }
    $job.finished = $true
}

$up = @{ job = $null; mode = ''; info = $null; manual = $false; sync = $null }
$ui.AboutVersion.Text = if ($isExe) { "Headroom $AppVersion  -  updates come from github.com/$UpdateRepo" } else { "Headroom (running from the script - updates only work in Headroom.exe)" }
$ui.SetAutoUpdate.IsChecked = [bool]$script:Cfg.autoUpdate
$ui.SetAutoUpdate.Add_Click({ $script:Cfg.autoUpdate = [bool]$ui.SetAutoUpdate.IsChecked; Save-Config })

# Shows simple notes text: "# Heading" lines in bold, "- " lines as bullets, **words** in bold.
function Set-NotesText($tb, [string]$text) {
    $tb.Inlines.Clear()
    $white = New-Brush '#F1F4FA'
    $first = $true
    foreach ($raw in (($text -replace "`r", '') -split "`n")) {
        $line = $raw.Trim()
        if (-not $line) { continue }
        if (-not $first) { $tb.Inlines.Add((New-Object Windows.Documents.LineBreak)); $tb.Inlines.Add((New-Object Windows.Documents.LineBreak)) }
        $first = $false
        if ($line -match '^#+\s*(.+)$') {
            $run = New-Object Windows.Documents.Run(($Matches[1] -replace '\*\*', ''))
            $run.FontWeight = [Windows.FontWeights]::SemiBold; $run.Foreground = $white; $run.FontSize = 14.5
            $tb.Inlines.Add($run); continue
        }
        if ($line -match '^[-*]\s+(.+)$') { $line = $Matches[1]; $tb.Inlines.Add((New-Object Windows.Documents.Run(([string][char]0x2022 + '  ')))) }
        $parts = [regex]::Split($line, '\*\*')
        for ($i = 0; $i -lt $parts.Count; $i++) {
            if (-not $parts[$i]) { continue }
            $run = New-Object Windows.Documents.Run($parts[$i])
            if ($i % 2) { $run.FontWeight = [Windows.FontWeights]::SemiBold; $run.Foreground = $white }
            $tb.Inlines.Add($run)
        }
    }
}
function Test-Newer([string]$tag) {
    try { return ([version](($tag -replace '^[vV]', '') -replace '[^0-9.].*$', '')) -gt ([version]$AppVersion) } catch { return $false }
}
function Start-UpdateCheck([bool]$manual) {
    if ($up.job) { return }
    $up.manual = $manual; $up.mode = 'check'
    $ui.UpdateStatus.Text = 'Checking...'
    $up.job = Start-Worker $UpdateCheckScript $UpdateRepo
    $upTimer.Start()
}
function Complete-UpdateCheck($r) {
    $script:Cfg.lastUpdateCheck = (Get-Date).ToString('o'); Save-Config
    if (-not $r -or -not $r.Ok) {
        $ui.UpdateStatus.Text = if ($r -and $r.NoRelease) { 'No releases published yet.' } else { "Couldn't reach GitHub." }
        if ($r -and -not $r.NoRelease) { Write-ErrorLog ("Update check: " + $r.Error) }
        return
    }
    if (-not (Test-Newer $r.Tag)) { $ui.UpdateStatus.Text = "You're up to date ($AppVersion)."; if ($up.manual) { Show-Toast "Headroom is up to date" $Gly.Check }; return }
    $ui.UpdateStatus.Text = "Version $($r.Tag -replace '^v', '') is available."
    $ui.BtnCheckUpdate.Content = 'Update now'
    if (-not $up.manual -and $script:Cfg.skipVersion -eq $r.Tag) { return }
    $up.info = $r
    $ui.UpdTitle.Text = if ([string]$r.Name -match '^Headroom .+ - .+$') { [string]$r.Name } else { "Headroom $($r.Tag -replace '^v', '') is here" }
    $ui.UpdSub.Text = "Version $($r.Tag -replace '^v', '') is ready (you have $AppVersion). Here's what's in it:"
    Set-NotesText $ui.UpdNotes $(if ([string]$r.Notes -match '\S') { [string]$r.Notes } else { 'Bug fixes and improvements.' })
    $ui.UpdProgress.Visibility = 'Collapsed'; $ui.BtnUpdNow.IsEnabled = $true; $ui.BtnUpdLater.IsEnabled = $true
    if (-not $r.Url) { $ui.BtnUpdNow.Content = 'Open download page' } else { $ui.BtnUpdNow.Content = 'Update now' }
    $ui.UpdateOverlay.Visibility = 'Visible'
    if (-not $win.IsVisible) { $script:TrayIcon.ShowBalloonTip(5000, 'Headroom update available', "Version $($r.Tag -replace '^v', '') is ready. Click to see what's new.", 'Info') }
}
function Start-UpdateInstall {
    $r = $up.info
    if (-not $r.Url -or -not $isExe) { Open-Thing $r.Page; $ui.UpdateOverlay.Visibility = 'Collapsed'; return }
    $target = Join-Path $Here 'update\Headroom.exe'
    $up.sync = [hashtable]::Synchronized(@{ url = $r.Url; size = $r.Size; digest = $r.Digest; target = $target; ok = $false; error = ''; finished = $false })
    $up.mode = 'download'
    $ui.UpdProgress.Text = 'Downloading...'; $ui.UpdProgress.Visibility = 'Visible'; $ui.BtnUpdNow.IsEnabled = $false; $ui.BtnUpdLater.IsEnabled = $false
    $up.job = Start-Worker $UpdateDownloadScript $up.sync
    $upTimer.Start()
}
function Complete-UpdateInstall {
    if (-not $up.sync.ok) {
        $ui.UpdProgress.Text = "Update failed: $($up.sync.error)"; $ui.BtnUpdLater.IsEnabled = $true; $ui.BtnUpdNow.IsEnabled = $true
        Write-ErrorLog ("Update download: " + $up.sync.error); return
    }
    $exe = $env:HEADROOM_EXE
    try {
        # Windows lets a running program be renamed, so swap the files, start the new one, and quit.
        $old = "$exe.old"
        if (Test-Path $old) { Remove-Item $old -Force }
        Rename-Item -LiteralPath $exe -NewName ([IO.Path]::GetFileName($old))
        Copy-Item $up.sync.target $exe
        Start-Process -FilePath $exe -ArgumentList '--updated'
        Exit-Headroom
    } catch {
        Write-ErrorLog $_
        if (-not (Test-Path $exe) -and (Test-Path "$exe.old")) { Rename-Item -LiteralPath "$exe.old" -NewName ([IO.Path]::GetFileName($exe)) }
        $ui.UpdProgress.Text = "Couldn't replace Headroom.exe (is it in a protected folder?). Opening the download page instead."
        Open-Thing $up.info.Page
        $ui.BtnUpdLater.IsEnabled = $true
    }
}
$upTimer = New-Object Windows.Threading.DispatcherTimer
$upTimer.Interval = [TimeSpan]::FromMilliseconds(300)
$upTimer.Add_Tick({
    try {
        if (-not $up.job -or -not $up.job.Handle.IsCompleted) { return }
        $res = $null; try { $res = $up.job.PS.EndInvoke($up.job.Handle) } catch { Write-ErrorLog $_ }
        Stop-Worker $up.job; $up.job = $null; $upTimer.Stop()
        if ($up.mode -eq 'check') { Complete-UpdateCheck (@($res)[0]) } else { Complete-UpdateInstall }
    } catch { Write-ErrorLog $_ }
})
$ui.BtnCheckUpdate.Add_Click({ Start-UpdateCheck $true })
$ui.BtnUpdLater.Add_Click({ $ui.UpdateOverlay.Visibility = 'Collapsed'; if ($up.info) { $script:Cfg.skipVersion = $up.info.Tag; Save-Config } })
$ui.BtnUpdNow.Add_Click({ Start-UpdateInstall })

# check once a day, starting a little after launch
$updDaily = New-Object Windows.Threading.DispatcherTimer
$updDaily.Interval = [TimeSpan]::FromSeconds(25)
$updDaily.Add_Tick({
    try {
        $updDaily.Interval = [TimeSpan]::FromHours(1)
        if (-not $isExe -or -not $script:Cfg.autoUpdate) { return }
        $last = [datetime]::MinValue; try { $last = [datetime]$script:Cfg.lastUpdateCheck } catch {}
        if (((Get-Date) - $last).TotalHours -ge 24) { Start-UpdateCheck $false }
    } catch { Write-ErrorLog $_ }
})
$updDaily.Start()
try { Remove-Item (Join-Path $Here 'update') -Recurse -Force -ErrorAction SilentlyContinue } catch {}

# ================================================================== ping and network check
# Runs in a worker: pings Cloudflare and Google, then lists apps with open internet connections.
$NetScript = {
    $ErrorActionPreference = 'SilentlyContinue'
    $targets = @('1.1.1.1', '8.8.8.8')
    $times = @{}; foreach ($t in $targets) { $times[$t] = New-Object System.Collections.ArrayList }
    $sent = 0; $okCount = 0
    $pinger = New-Object System.Net.NetworkInformation.Ping
    for ($i = 1; $i -le 20; $i++) {
        foreach ($t in $targets) {
            $sent++
            try { $rep = $pinger.Send($t, 1000); if ($rep -and $rep.Status -eq 'Success') { [void]$times[$t].Add([double]$rep.RoundtripTime); $okCount++ } } catch {}
        }
        if ($i -eq 3 -and $okCount -eq 0) { break }
        Start-Sleep -Milliseconds 60
    }
    $all = @(); foreach ($t in $targets) { $all += @($times[$t]) }
    $avg = if ($all.Count) { ($all | Measure-Object -Average).Average } else { 0 }
    $jits = @()
    foreach ($t in $targets) {
        $arr = @($times[$t])
        if ($arr.Count -ge 2) { $sum = 0.0; for ($k = 1; $k -lt $arr.Count; $k++) { $sum += [math]::Abs($arr[$k] - $arr[$k - 1]) }; $jits += $sum / ($arr.Count - 1) }
    }
    $jitter = if ($jits.Count) { ($jits | Measure-Object -Average).Average } else { 0 }
    $loss = if ($sent) { 100.0 * ($sent - $okCount) / $sent } else { 100 }

    # open connections, grouped by process
    $pids = @{}
    $conns = $null
    try { $conns = @(Get-NetTCPConnection -State Established -ErrorAction Stop | Where-Object { $_.RemoteAddress -notmatch '^(127\.|::1$|0\.0\.0\.0)' } | ForEach-Object { [int]$_.OwningProcess }) } catch { $conns = $null }
    if ($null -eq $conns) {
        $conns = @(netstat -ano -p TCP | ForEach-Object { if ($_ -match '^\s*TCP\s+\S+\s+(\S+)\s+ESTABLISHED\s+(\d+)') { if ($Matches[1] -notmatch '^(127\.|\[::1\])') { [int]$Matches[2] } } })
    }
    foreach ($p in $conns) { if ($p -gt 0) { $pids[$p] = 1 + [int]$pids[$p] } }
    $byName = @{}
    foreach ($p in $pids.Keys) {
        $proc = Get-Process -Id $p -ErrorAction SilentlyContinue
        if (-not $proc) { continue }
        $n = $proc.ProcessName
        if (-not $byName[$n]) {
            $desc = $null; $path = $null
            try { $path = $proc.Path } catch {}
            try { $desc = $proc.Description } catch {}
            if (-not $desc) { $desc = $n }
            $byName[$n] = [pscustomobject]@{ Name = $n; Title = $desc; Path = $path; Count = 0; Flag = $null }
        }
        $byName[$n].Count += $pids[$p]
    }

    # background downloaders
    $flags = [ordered]@{
        '^onedrive$' = @('OneDrive', 'syncing'); '^googledrivefs$' = @('Google Drive', 'syncing'); '^dropbox$' = @('Dropbox', 'syncing')
        '^epicgameslauncher$' = @('Epic Games Launcher', 'may be downloading'); '^battle\.net$' = @('Battle.net', 'may be downloading')
        '^(eadesktop|eabackgroundservice)$' = @('EA app', 'may be downloading'); '^(ubisoftconnect|upc)$' = @('Ubisoft Connect', 'may be downloading')
        '^(qbittorrent|utorrent|bittorrent|transmission-qt|transmission-daemon|deluge|tixati|biglybt|azureus)$' = @('Torrent app', 'torrent')
    }
    $busy = New-Object System.Collections.ArrayList
    foreach ($a in $byName.Values) {
        foreach ($rx in $flags.Keys) { if ($a.Name -match $rx) { $a.Flag = $flags[$rx][1]; if ($a.Title -eq $a.Name) { $a.Title = $flags[$rx][0] }; [void]$busy.Add($flags[$rx][0]) } }
    }
    # Steam only counts when a game download is really being written
    $steamApp = @($byName.Values | Where-Object { $_.Name -eq 'steam' })[0]
    if ($steamApp -or (Get-Process steam -ErrorAction SilentlyContinue)) {
        $libs = New-Object System.Collections.ArrayList
        $root = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamPath
        if ($root) {
            [void]$libs.Add($root)
            $vdf = Join-Path $root 'steamapps\libraryfolders.vdf'
            if (Test-Path $vdf) { foreach ($m in [regex]::Matches((Get-Content $vdf -Raw), '"path"\s+"([^"]+)"')) { [void]$libs.Add(($m.Groups[1].Value -replace '\\\\', '\')) } }
        }
        $since = (Get-Date).AddMinutes(-3); $dl = $false
        foreach ($lib in ($libs | Select-Object -Unique)) {
            $dir = Join-Path $lib 'steamapps\downloading'
            if ((Test-Path $dir) -and (Get-ChildItem $dir -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -gt $since } | Select-Object -First 1)) { $dl = $true; break }
        }
        if ($dl) {
            if (-not $steamApp) { $steamApp = [pscustomobject]@{ Name = 'steam'; Title = 'Steam'; Path = $null; Count = 0; Flag = $null }; $byName['steam'] = $steamApp }
            $steamApp.Flag = 'downloading a game'; [void]$busy.Add('Steam')
        }
    }
    $wu = @(Get-Process MoUsoCoreWorker, TiWorker, wuauclt -ErrorAction SilentlyContinue).Count -gt 0
    if ($wu) { [void]$busy.Add('Windows Update') }

    [pscustomobject]@{ Sent = $sent; Ok = $okCount; Avg = $avg; Jitter = $jitter; Loss = $loss; Apps = @($byName.Values); Busy = @($busy | Select-Object -Unique); WinUpdate = $wu }
}

$nt = @{ job = $null; ran = $false; prevDown = -1.0; prevUp = -1.0; prevAt = [datetime]::MinValue }
$netAppsCol = & $NewCol
$ui.NetApps.ItemsSource = $netAppsCol
$netLook = @{
    good = @('Great', '#2634D399', $C.Green); ok = @('OK', '#26FBBF24', $C.Amber); bad = @('Laggy', '#26FB7185', $C.Rose)
    off = @('Offline', '#26FB7185', $C.Rose); wait = @('Testing...', '#1B2440', (New-Brush '#C9D1E2'))
}
function Set-NetGrade([string]$kind) {
    $lk = $netLook[$kind]
    $ui.NetGrade.Text = $lk[0]; $ui.NetGradeBox.Background = New-Brush $lk[1]; $ui.NetGrade.Foreground = $lk[2]
}
function Start-NetTest {
    if ($nt.job) { return }
    $nt.ran = $true
    Set-NetGrade 'wait'
    $ui.NetSub.Text = 'Pinging 1.1.1.1 (Cloudflare) and 8.8.8.8 (Google) twenty times each...'
    $ui.BtnNetTest.IsEnabled = $false
    $nt.job = Start-Worker $NetScript $null
    $ntTimer.Start()
}
function Complete-NetTest($res) {
    $ui.BtnNetTest.IsEnabled = $true
    if (-not $res) { Set-NetGrade 'off'; $ui.NetSub.Text = "Couldn't run the test."; return }
    if ($res.Ok -eq 0) {
        Set-NetGrade 'off'; $ui.NetPing.Text = '-'; $ui.NetJitter.Text = '-'; $ui.NetLoss.Text = '100%'
        $ui.NetSub.Text = "No replies from the internet. Check your cable or Wi-Fi (some networks block ping)."
    } else {
        $avg = [double]$res.Avg; $jit = [double]$res.Jitter; $loss = [double]$res.Loss
        $ui.NetPing.Text = '{0:0} ms' -f $avg; $ui.NetJitter.Text = '{0:0} ms' -f $jit; $ui.NetLoss.Text = '{0:0.#}%' -f $loss
        if ($avg -le 40 -and $jit -le 8 -and $loss -eq 0) { Set-NetGrade 'good'; $ui.NetSub.Text = 'Great for online games - your connection is quick and steady.' }
        elseif ($avg -le 90 -and $jit -le 20 -and $loss -le 2) { Set-NetGrade 'ok'; $ui.NetSub.Text = 'Fine for most games. Fast shooters may feel a little delay.' }
        else {
            Set-NetGrade 'bad'
            $ui.NetSub.Text = if ($loss -gt 2) { 'Some data is getting lost on the way, so games may rubber-band. A cable instead of Wi-Fi, or restarting the router, usually helps.' }
                              elseif ($jit -gt 20) { 'Your ping jumps around a lot, so online games may stutter. Something may be using your internet (see below), or the Wi-Fi signal is weak.' }
                              else { 'High ping - online games will feel delayed. A cable instead of Wi-Fi helps, and so does pausing big downloads.' }
        }
    }
    $netAppsCol.Clear()
    $border = New-Brush '#232D46'
    foreach ($a in @($res.Apps | Where-Object { $_ } | Sort-Object @{ e = { [bool]$_.Flag }; Descending = $true }, @{ e = { [int]$_.Count }; Descending = $true } | Select-Object -First 16)) {
        $cnt = [int]$a.Count
        $extra = if ($cnt -eq 1) { '1 connection' } elseif ($cnt -gt 1) { "$cnt connections" } else { '' }
        $tip = if ($a.Flag) { "$($a.Title) is $($a.Flag) - it can slow down online games" } else { "$($a.Title) ($($a.Name).exe)" }
        $netAppsCol.Add((New-Item2 @{ Title = [string]$a.Title; Extra = $extra; Badge = [string]$a.Flag; Brush2 = $(if ($a.Flag) { $C.Amber } else { $border }); Image = (Get-IconSource ([string]$a.Path)); Detail = $tip; Key = [string]$a.Name }))
    }
    $busy = @($res.Busy | Where-Object { $_ })
    if ($busy.Count) {
        $names = if ($busy.Count -eq 1) { $busy[0] } else { ($busy[0..($busy.Count - 2)] -join ', ') + ' and ' + $busy[-1] }
        $verb = if ($busy.Count -eq 1) { 'is' } else { 'are' }
        $ui.NetWarn.Text = "$names $verb using your internet in the background. Pause or close $(if ($busy.Count -eq 1) { 'it' } else { 'them' }) before playing online for a steadier ping."
        $ui.NetWarn.Visibility = 'Visible'
    } else { $ui.NetWarn.Visibility = 'Collapsed' }
}
$ntTimer = New-Object Windows.Threading.DispatcherTimer
$ntTimer.Interval = [TimeSpan]::FromMilliseconds(300)
$ntTimer.Add_Tick({
    try {
        if (-not $nt.job -or -not $nt.job.Handle.IsCompleted) { return }
        $res = $null; try { $res = @($nt.job.PS.EndInvoke($nt.job.Handle))[0] } catch { Write-ErrorLog $_ }
        Stop-Worker $nt.job; $nt.job = $null; $ntTimer.Stop()
        Complete-NetTest $res
    } catch { Write-ErrorLog $_ }
})
$ui.BtnNetTest.Add_Click({ try { Start-NetTest } catch { Write-ErrorLog $_ } })

# live download / upload speed from the network adapters (no perf counters: their names change with the Windows language)
function Get-NetBytes {
    $down = 0.0; $upB = 0.0
    foreach ($nic in [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
        try {
            if ($nic.OperationalStatus -ne 'Up' -or $nic.NetworkInterfaceType -in 'Loopback', 'Tunnel') { continue }
            if ($nic.Description -match 'Hyper-V|VMware|VirtualBox|WAN Miniport|Loopback') { continue }
            $s = $nic.GetIPStatistics(); $down += $s.BytesReceived; $upB += $s.BytesSent
        } catch {}
    }
    @($down, $upB)
}
function Format-Rate([double]$bps) { if ($bps -ge 1MB) { '{0:0.0} MB/s' -f ($bps / 1MB) } elseif ($bps -ge 1KB) { '{0:0} KB/s' -f ($bps / 1KB) } else { '0 KB/s' } }
$netRateTimer = New-Object Windows.Threading.DispatcherTimer
$netRateTimer.Interval = [TimeSpan]::FromSeconds(1)
$netRateTimer.Add_Tick({
    try {
        if ($ui.HealthPage.Visibility -ne 'Visible' -or -not $win.IsVisible) { $netRateTimer.Stop(); return }
        $b = Get-NetBytes; $now = Get-Date
        if ($nt.prevDown -ge 0) {
            $secs = [math]::Max(0.2, ($now - $nt.prevAt).TotalSeconds)
            $ui.NetDown.Text = Format-Rate ([math]::Max(0.0, ($b[0] - $nt.prevDown) / $secs))
            $ui.NetUp.Text = Format-Rate ([math]::Max(0.0, ($b[1] - $nt.prevUp) / $secs))
        }
        $nt.prevDown = $b[0]; $nt.prevUp = $b[1]; $nt.prevAt = $now
    } catch { Write-ErrorLog $_; $netRateTimer.Stop() }
})
function Start-NetRates {
    $b = Get-NetBytes; $nt.prevDown = $b[0]; $nt.prevUp = $b[1]; $nt.prevAt = Get-Date
    $netRateTimer.Stop(); $netRateTimer.Start()
}

# ================================================================== health score history
$HealthHistPath = Join-Path $Here 'health-history.json'
function Read-HealthHistory {
    if (Test-Path $HealthHistPath) { try { return @((Get-Content $HealthHistPath -Raw | ConvertFrom-Json) | ForEach-Object { $_ } | Where-Object { $_.date }) } catch { Write-ErrorLog $_ } }
    @()
}
function Save-HealthScore([int]$score) {
    $today = (Get-Date).ToString('yyyy-MM-dd')
    $list = @(Read-HealthHistory | Where-Object { [string]$_.date -ne $today })
    $list += [pscustomobject]@{ date = $today; score = $score }
    $list = @($list | Sort-Object { [string]$_.date } | Select-Object -Last 90)
    ConvertTo-Json -InputObject @($list) | Set-Content $HealthHistPath -Encoding UTF8
    Update-HealthChart $list
}
function Update-HealthChart($list) {
    $list = @($list)
    $cv = $ui.HealthChart
    $cv.Children.Clear()
    if ($list.Count -lt 2) { $ui.HealthChartBox.Visibility = 'Collapsed'; return }
    $ui.HealthChartBox.Visibility = 'Visible'
    $w = $cv.Width; $h = $cv.Height
    $scores = @($list | ForEach-Object { [double]$_.score })
    $lo = [math]::Max(0, ($scores | Measure-Object -Minimum).Minimum - 10); $hi = [math]::Min(100, ($scores | Measure-Object -Maximum).Maximum + 10)
    if ($hi - $lo -lt 1) { $hi = $lo + 1 }
    $pts = New-Object Windows.Media.PointCollection
    for ($i = 0; $i -lt $scores.Count; $i++) {
        $x = 4 + $i * ($w - 8) / ($scores.Count - 1)
        $y = $h - 4 - ($scores[$i] - $lo) / ($hi - $lo) * ($h - 8)
        $pts.Add((New-Object Windows.Point($x, $y)))
    }
    $fillPts = New-Object Windows.Media.PointCollection
    foreach ($p in $pts) { $fillPts.Add($p) }
    $fillPts.Add((New-Object Windows.Point(($w - 4), $h))); $fillPts.Add((New-Object Windows.Point(4, $h)))
    $area = New-Object Windows.Shapes.Polygon
    $area.Points = $fillPts; $area.Opacity = 0.16
    $area.SetResourceReference([Windows.Shapes.Shape]::FillProperty, 'Accent')
    [void]$cv.Children.Add($area)
    $line = New-Object Windows.Shapes.Polyline
    $line.Points = $pts; $line.StrokeThickness = 2.2; $line.StrokeLineJoin = 'Round'; $line.StrokeStartLineCap = 'Round'; $line.StrokeEndLineCap = 'Round'
    $line.SetResourceReference([Windows.Shapes.Shape]::StrokeProperty, 'Accent')
    [void]$cv.Children.Add($line)
    $last = $pts[$pts.Count - 1]
    $dot = New-Object Windows.Shapes.Ellipse
    $dot.Width = 8; $dot.Height = 8
    $dot.SetResourceReference([Windows.Shapes.Shape]::FillProperty, 'Accent')
    [Windows.Controls.Canvas]::SetLeft($dot, $last.X - 4); [Windows.Controls.Canvas]::SetTop($dot, $last.Y - 4)
    [void]$cv.Children.Add($dot)
    $diff = [int]($scores[-1] - $scores[0])
    $since = ([datetime][string]$list[0].date).ToString('MMM d', [Globalization.CultureInfo]::InvariantCulture)
    $ui.HealthChartCap.Text = if ($diff -gt 0) { "Up $diff points since $since" } elseif ($diff -lt 0) { "Down $(-$diff) points since $since" } else { "Steady since $since" }
}
try { Update-HealthChart (Read-HealthHistory) } catch { Write-ErrorLog $_ }

# ================================================================== restart reminder
function Invoke-RestartReminder([bool]$force) {
    $today = (Get-Date).ToString('yyyy-MM-dd')
    if (-not $force) {
        if (-not $script:Cfg.restartReminder -or $st.gameName -or $script:Cfg.lastRestartRemind -eq $today) { return }
    }
    $days = [math]::Floor(((Get-Date) - (Get-CimInstance Win32_OperatingSystem).LastBootUpTime).TotalDays)
    if ($force -and $days -lt 7) { $days = 9 }
    if ($days -lt 7) { return }
    $script:Cfg.lastRestartRemind = $today; Save-Config
    if ($win.IsVisible -and ($win.IsActive -or $force)) { Show-Toast "Your PC has been on for $days days - a restart can make games smoother" ([string][char]0xE777) }
    elseif ($script:TrayIcon) { $script:TrayIcon.ShowBalloonTip(6000, 'Time for a restart?', "Your PC has been on for $days days. A restart clears out memory and finishes updates, so games often run smoother.", 'Info') }
}
$restartTimer = New-Object Windows.Threading.DispatcherTimer
$restartTimer.Interval = [TimeSpan]::FromSeconds(30)
$restartTimer.Add_Tick({
    try { $restartTimer.Interval = [TimeSpan]::FromMinutes(30); Invoke-RestartReminder $false } catch { Write-ErrorLog $_ }
})
if (-not $env:HEADROOM_SNAPSHOT) { $restartTimer.Start() }

# ================================================================== what's new
# Newest first. Keys are full versions; the card title uses major.minor plus the update's name.
$Changelog = [ordered]@{
    '3.3.0' = @{ Name = 'Top Shelf'; Notes = @(
        'Favorites. Point at a game and click the star. Favorites sit at the top of the Games tab.'
        'Start your favorites from the tray icon next to the clock. Right-click it.'
        'Add your own games. If Headroom missed one, press Add on the Games tab and pick its .exe.'
        'Rename games and give them your own cover. Point at a game and click the pencil.'
    ) }
    '3.2.0' = @{ Name = 'Game Time'; Notes = @(
        'Game time. A new view on the Games tab that shows how long you played each day and which games got the most time.'
        'Break reminders. Pick 1, 2 or 3 hours in Settings and Headroom shows a small message on top of your game.'
        'Pick for me. Can''t decide what to play? Headroom picks one of your games.'
        'When you close a game, Headroom tells you how long you played.'
        'Play time is saved while you play now, so a crash doesn''t lose it. Time your PC spends asleep doesn''t count.'
    ) }
    '3.1.0' = @{ Name = 'Every Word'; Notes = @(
        'Tips, the tour, app descriptions and pop-up messages are now in Spanish, Portuguese, French and German too.'
        'These notes are still in English.'
    ) }
    '3.0.0' = @{ Name = 'Hello World'; Notes = @(
        'Headroom now speaks Spanish, Portuguese, French and German too. Pick one in Settings > Language.'
        'Tips, the tour and these notes are still in English.'
    ) }
    '2.9.0' = @{ Name = 'Lights Out'; Notes = @(
        'Light mode. Pick dark, light, or let it follow Windows.'
        'Presets. One click for Max FPS, Laptop or Streamer settings, and you can save your own.'
        'Settings backup. Save your settings to a file and load them on another PC or after a reinstall.'
    ) }
    '2.8.0' = @{ Name = 'Mood'; Notes = @(
        'Backgrounds. Choose the glow (still or slowly moving), a plain background, your own picture, or see-through glass on Windows 11.'
        'Screenshots and clips. A new part of Cleanup that finds old screenshots and recordings from Windows, Steam, Medal, OBS, AMD and more. You choose what goes to the Recycle Bin.'
    ) }
    '2.7.0' = @{ Name = 'Heads Up'; Notes = @(
        'Design your own overlay. Pick what it shows and in what order, lay it out in a row or a column, and change its size and background.'
        'Put the overlay anywhere. Click "Move it" in Settings, drag it where you want, done.'
        'A timer for how long you''ve been playing. Switch it on in the overlay list.'
        'Headroom sounds: small sounds when you optimize, restore or start a game. Off until you pick a style.'
        'Hide PC health checks you don''t care about. They stop counting towards your score.'
    ) }
    '2.6.0' = @{ Name = 'Your Rules'; Notes = @(
        'Rules for each game. Point at a game on the Games tab and click the sliders button, then choose what Headroom does for just that game: priority, power plan, overlay, closing apps, and which apps to leave open.'
        'FPS cap tip. The same window tells you what to cap your FPS at, based on your screen.'
        'Rename apps. Point at an app on the Apps page and click the pencil.'
        'App groups. Put apps in groups like Chat or Music, then switch a whole group on or off.'
        'Search and sort your running apps by memory, CPU or name.'
    ) }
    '2.5.2' = @{ Name = 'Rearranged'; Notes = @(
        'After a restart, Headroom no longer says "Restore 15 apps" for things it closed last time.'
        'If you open a closed app again yourself, it drops off the Restore count. The number only includes apps Restore will actually reopen.'
        'Fixed Restore sometimes opening the wrong app.'
    ) }
    '2.5.1' = @{ Name = 'Rearranged'; Notes = @(
        'If you moved Headroom.exe to another folder, "Start with Windows" stopped working. Headroom now fixes that by itself when you open it.'
        'Fixed a rare crash in the network speed readout on the PC health page.'
    ) }
    '2.5.0' = @{ Name = 'Rearranged'; Notes = @(
        'Move the tabs at the top around, or hide the ones you never use. Settings > Tabs. Settings itself always stays.'
        'Pick which page Headroom opens on.'
        'Game cards come in three sizes: Compact, Normal and Big covers.'
        'Hide games you don''t want on the Games tab (point at one and click the eye). Bring them back in Settings > Games tab.'
        'A search box at the top of Settings, and reset buttons for the tabs, the Games tab, Game boost and the overlay.'
        'Headroom now shows up when you type "headroom" in Windows search.'
    ) }
    '2.4.1' = @{ Name = 'Fresh Paint'; Notes = @(
        'When an update is ready, Headroom now shows what''s in it instead of just saying "Bug fixes and improvements".'
        'Update notes have headings and bold bits, so they''re quicker to read.'
    ) }
    '2.4.0' = @{ Name = 'Fresh Paint'; Notes = @(
        'Theme maker: pick 3 colours and make your own theme. Headroom changes as you pick, so you see it straight away. Find it in Settings > Look.'
        'Theme codes: copy a short code for any theme and send it to a friend. They paste it in Settings > Look to get the same colours.'
        'Corners: make everything square, slightly round, normal or extra round.'
        'Text size and font: four text sizes, and four fonts - Clean, Sporty, Techy and Comic.'
        'Animation speed (Off, Calm, Normal or Snappy) and three gauge styles: Ring, Thin ring and Speedometer.'
    ) }
    '2.3.0' = @{ Name = 'Show & Tell'; Notes = @(
        'Share my PC: a picture of your processor, graphics card, memory, health score and ping, ready to paste in Discord. Find it on the PC health page.'
        'Benchmark score: a 15-second speed test of your processor and memory. Your score goes on the Share my PC picture so you can compare with friends.'
        'A quick tour of Headroom for new users. You can take it again any time from Settings > Help.'
        'Set a nickname in Settings > Look and Headroom greets you by name.'
        'Tip of the day on the Apps page, with a new gaming or PC tip every day. You can switch it off in Settings.'
    ) }
    '2.2.1' = @{ Name = 'Fast Lane'; Notes = @(
        'Games are now grouped by the disk they are installed on. Each disk shows how much space is free, how many games are on it and how much space they take.'
        'Search and sorting still work inside each disk group.'
    ) }
    '2.2.0' = @{ Name = 'Fast Lane'; Notes = @(
        'Ping and network check on the PC health page: your ping, jitter (how much it wobbles) and packet loss, graded Great / OK / Laggy.'
        'Live download and upload speed, plus which apps are using the internet right now. Headroom warns you when OneDrive, a game launcher, a torrent app, Steam or Windows Update is downloading in the background.'
        'Health score chart: Headroom remembers your PC health score each day and draws a little chart of how it changes.'
        'Restart reminder: if your PC has been on for more than a week, Headroom suggests a restart - at most once a day, and never while you play. You can switch it off in Settings.'
        'Safer Cleanup: the large files and duplicates scan now skips Windows system files, so they can never be picked by mistake.'
        'This What''s new card. You can open it again any time from Settings > Help.'
    ) }
}
function Get-NewsAction([string[]]$keysBefore, [string]$lastSeen, [string]$ver) {
    if ($ver -eq '0.0.0') { return 'none' }
    if ($keysBefore -notcontains 'lastSeenVersion') { return 'upgrade' }
    if (-not $lastSeen) { return 'fresh' }
    try { if ([version]$lastSeen -lt [version]$ver) { return 'show' } } catch { return 'show' }
    'none'
}
function Show-News([string]$ver, [bool]$justUpdated) {
    if (-not $Changelog.Contains($ver)) { $ver = @($Changelog.Keys)[0] }
    $entry = $Changelog[$ver]
    $mm = (($ver -split '\.')[0..1]) -join '.'
    $ui.NewsTitle.Text = "What's new in Headroom $mm - $($entry.Name)"
    $ui.NewsSub.Text = if ($justUpdated) { "Headroom just updated to $ver. Here's what changed:" } else { "Here's what came in version ${ver}:" }
    $dotStr = [string][char]0x2022
    $ui.NewsNotes.Text = (@($entry.Notes) | ForEach-Object { "$dotStr  $_" }) -join "`n`n"
    $ui.NewsOverlay.Visibility = 'Visible'
}
$ui.BtnNewsOk.Add_Click({ $ui.NewsOverlay.Visibility = 'Collapsed' })
$ui.BtnWhatsNew.Add_Click({ try { Show-News $AppVersion $false } catch { Write-ErrorLog $_ } })
$win.Add_ContentRendered({
    try {
        if ($env:HEADROOM_SNAPSHOT) { return }
        $act = Get-NewsAction $script:CfgKeysBefore ([string]$script:Cfg.lastSeenVersion) $AppVersion
        if ($act -ne 'none') {
            if ($act -eq 'upgrade') { $script:Cfg.tourDone = $true }
            $script:Cfg.lastSeenVersion = $AppVersion; Save-Config
        }
        $news = $act -in 'upgrade', 'show'
        if ($AppVersion -ne '0.0.0' -and -not $script:Cfg.tourDone) { $tr.afterNews = $news; Start-Tour }
        elseif ($news) { Show-News $AppVersion $true }
    } catch { Write-ErrorLog $_ }
})

# ================================================================== navigation for the new pages
$ui.NavGames.Add_Checked({ Show-Page 'GamesPage'; if (-not $gm.all.Count) { Start-GamesScan } })
$ui.NavCleanup.Add_Checked({ Show-Page 'CleanupPage'; Update-Drives; Show-CleanTab $cl.tab; if (-not $junkCol.Count -and -not $cl.job) { Start-JunkScan } })
$ui.NavHealth.Add_Checked({
    Show-Page 'HealthPage'
    if (-not $healthCol.Count) { Start-HealthScan }
    try { if (-not $nt.ran) { Start-NetTest }; Start-NetRates } catch { Write-ErrorLog $_ }
})

# ================================================================== Share my PC + benchmark
$SpecsScript = {
    $ErrorActionPreference = 'SilentlyContinue'
    $o = @{}
    $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    $cn = ($cpu.Name -replace '\((R|TM|tm)\)', '' -replace '\s+\d+-Core Processor', '' -replace '\s+Processor\s*$', '' -replace '\s+CPU\s+@.*$', '' -replace '\s+', ' ').Trim()
    $o.Cpu = "$cn  ($($cpu.NumberOfCores) cores / $($cpu.NumberOfLogicalProcessors) threads)"
    # the graphics card with the most memory (a Ryzen CPU also shows up as an "AMD Radeon" GPU)
    $best = $null; $bestMem = -1L
    foreach ($k in Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}') {
        if ($k.PSChildName -notmatch '^\d{4}$') { continue }
        $p = Get-ItemProperty $k.PSPath
        if (-not $p.DriverDesc -or $p.DriverDesc -match 'Basic|Virtual|Remote|Parsec|Mirage|Meta') { continue }
        $mem = 0L; $q = $p.'HardwareInformation.qwMemorySize'
        if ($q) { $mem = [long]$q } else { $m = $p.'HardwareInformation.MemorySize'; if ($m -is [byte[]]) { $mem = [long][BitConverter]::ToUInt32($m, 0) } elseif ($m) { $mem = [long]$m } }
        if ($mem -gt $bestMem) { $bestMem = $mem; $best = [string]$p.DriverDesc }
    }
    if (-not $best) { $best = [string](Get-CimInstance Win32_VideoController | Select-Object -First 1).Name }
    $o.Gpu = if ($bestMem -ge 1GB) { "$best  ($([math]::Round($bestMem / 1GB)) GB)" } else { $best }
    $mods = @(Get-CimInstance Win32_PhysicalMemory)
    $ramGb = [math]::Round((($mods | Measure-Object Capacity -Sum).Sum) / 1GB)
    $kind = switch ([int]$mods[0].SMBIOSMemoryType) { 34 { ' DDR5' } 26 { ' DDR4' } 24 { ' DDR3' } default { '' } }
    $spd = [int]$mods[0].ConfiguredClockSpeed
    $o.Ram = "$ramGb GB$kind" + $(if ($spd -gt 0) { " at $spd MT/s" } else { '' })
    $total = 0L; $n = 0
    foreach ($d in [IO.DriveInfo]::GetDrives()) { if ($d.DriveType -eq 'Fixed' -and $d.IsReady) { $total += $d.TotalSize; $n++ } }
    $size = if ($total -ge 1TB) { '{0:0.#} TB' -f ($total / 1TB) } else { '{0:0} GB' -f ($total / 1GB) }
    $o.Disk = "$size on $n " + $(if ($n -eq 1) { 'drive' } else { 'drives' })
    $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $pn = [string]$cv.ProductName; if ([int]$cv.CurrentBuild -ge 22000) { $pn = $pn -replace 'Windows 10', 'Windows 11' }
    $o.Os = ("$pn " + [string]$cv.DisplayVersion).Trim()
    [pscustomobject]$o
}

$BenchScript = {
    param($sync)
    try {
        $sync.stage = 'Testing one processor core'
        $sync.single = [Headroom.Bench]::CpuSingle(4000)
        $sync.stage = 'Testing all processor cores'
        $sync.multi = [Headroom.Bench]::CpuMulti(6000)
        $sync.stage = 'Testing memory speed'
        $sync.mem = [Headroom.Bench]::Memory(4000)
    } catch { $sync.err = "$_" }
    $sync.done = $true
}

$sh = @{ specs = $null; specsJob = $null; job = $null; sync = $null; started = [datetime]::MinValue }

function Update-ShareCard {
    $nick = ([string]$script:Cfg.nickname).Trim()
    $ui.ShareTitle.Text = if ($nick) { "$nick's gaming PC" } else { 'My gaming PC' }
    $ui.ShareDate.Text = 'Headroom PC card  -  ' + (Get-Date).ToString('MMMM d, yyyy', [Globalization.CultureInfo]::InvariantCulture)
    $sp = $sh.specs
    foreach ($f in 'Cpu', 'Gpu', 'Ram', 'Disk', 'Os') { $ui["Share$f"].Text = if ($sp -and $sp.$f) { [string]$sp.$f } else { 'Checking...' } }
    $score = [string]$ui.HealthScore.Text
    if ($score -notmatch '^\d+$') { $last = @(Read-HealthHistory) | Select-Object -Last 1; $score = if ($last) { [string]$last.score } else { '-' } }
    $ui.ShareHealth.Text = $score
    $ui.SharePing.Text = if ([string]$ui.NetPing.Text -match '^(\d+) ms') { $Matches[1] } else { '-' }
    if ([int]$script:Cfg.benchScore -gt 0) {
        $ui.ShareBench.Text = '{0:N0}' -f [int]$script:Cfg.benchScore
        $ui.ShareBenchSub.Text = [string]$script:Cfg.benchParts
    } else { $ui.ShareBench.Text = '-'; $ui.ShareBenchSub.Text = 'Not tested yet' }
}

function Show-Share {
    $ui.ShareOverlay.Visibility = 'Visible'
    if (-not $sh.specs -and -not $sh.specsJob) { $sh.specsJob = Start-Worker $SpecsScript $null; $shTimer.Start() }
    if ([int]$script:Cfg.benchScore -gt 0 -and -not $sh.job) { $ui.BenchStatus.Text = "Last tested $([string]$script:Cfg.benchDate). Run it again any time - close your game first for the best score." }
    Update-ShareCard
}

function Start-Bench {
    if ($sh.job) { return }
    if ($script:GameRunning) { Show-Toast 'Close your game first, then run the benchmark' $Gly.Info; return }
    $sh.sync = [hashtable]::Synchronized(@{ stage = 'Starting'; done = $false })
    $sh.started = Get-Date
    $ui.BtnBench.IsEnabled = $false; $ui.BtnBench.Content = 'Testing...'
    $sh.job = Start-Worker $BenchScript $sh.sync
    $shTimer.Start()
}

function Complete-Bench {
    $y = $sh.sync
    $ui.BtnBench.IsEnabled = $true; $ui.BtnBench.Content = 'Run again'
    if ($y.err -or -not $y.mem) { $ui.BenchStatus.Text = "The benchmark couldn't finish. Try again in a moment."; if ($y.err) { Write-ErrorLog $y.err }; return }
    $one = [math]::Round([double]$y.single * 2); $all = [math]::Round([double]$y.multi / 4); $memScore = [math]::Round([double]$y.mem * 50)
    $script:Cfg.benchScore = [int]($one + $all + $memScore)
    $script:Cfg.benchParts = "Single $one - Multi $all - RAM $memScore"
    $script:Cfg.benchDate = (Get-Date).ToString('MMMM d, yyyy', [Globalization.CultureInfo]::InvariantCulture)
    Save-Config
    $ui.BenchStatus.Text = "Your score: $('{0:N0}' -f $script:Cfg.benchScore). Higher is faster. Compare it with friends who use Headroom too."
    Update-ShareCard
    Show-Toast "Benchmark done: $('{0:N0}' -f $script:Cfg.benchScore) points" $Gly.Check
}

$shTimer = New-Object Windows.Threading.DispatcherTimer
$shTimer.Interval = [TimeSpan]::FromMilliseconds(250)
$shTimer.Add_Tick({
    try {
        if ($sh.specsJob -and $sh.specsJob.Handle.IsCompleted) {
            $res = $null; try { $res = @($sh.specsJob.PS.EndInvoke($sh.specsJob.Handle))[0] } catch { Write-ErrorLog $_ }
            Stop-Worker $sh.specsJob; $sh.specsJob = $null; $sh.specs = $res
            Update-ShareCard
        }
        if ($sh.job) {
            if ($sh.sync.done) { Stop-Worker $sh.job; $sh.job = $null; Complete-Bench }
            else { $ui.BenchStatus.Text = "$($sh.sync.stage)...  $([int]((Get-Date) - $sh.started).TotalSeconds) s  (keep your PC quiet for the best score)" }
        }
        if (-not $sh.specsJob -and -not $sh.job) { $shTimer.Stop() }
    } catch { Write-ErrorLog $_ }
})

function Save-SharePicture {
    Update-ShareCard
    $el = $ui.ShareCard; $el.UpdateLayout()
    $cw = $el.ActualWidth; $ch = $el.ActualHeight
    $dv = New-Object Windows.Media.DrawingVisual
    $dc = $dv.RenderOpen()
    $dc.DrawRectangle((New-Object Windows.Media.VisualBrush($el)), $null, (New-Object Windows.Rect(0, 0, $cw, $ch)))
    $dc.Close()
    $bmp = New-Object Windows.Media.Imaging.RenderTargetBitmap([int]($cw * 2), [int]($ch * 2), 192, 192, [Windows.Media.PixelFormats]::Pbgra32)
    $bmp.Render($dv); $bmp.Freeze()
    $dir = if ($env:HEADROOM_SNAPSHOT) { $env:HEADROOM_SNAPSHOT } else { [Environment]::GetFolderPath('MyPictures') }
    if (-not $dir -or -not (Test-Path $dir)) { $dir = $env:USERPROFILE }
    $file = Join-Path $dir 'Headroom-my-pc.png'
    $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder; $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bmp))
    $fs = [IO.File]::Create($file); try { $enc.Save($fs) } finally { $fs.Close() }
    @{ File = $file; Image = $bmp }
}

$ui.BtnSharePc.Add_Click({ try { Show-Share } catch { Write-ErrorLog $_ } })
$ui.BtnShareClose.Add_Click({ $ui.ShareOverlay.Visibility = 'Collapsed' })
$ui.BtnBench.Add_Click({ try { Start-Bench } catch { Write-ErrorLog $_ } })
$ui.BtnShareSave.Add_Click({
    try {
        $pic = Save-SharePicture
        if (-not $env:HEADROOM_SNAPSHOT) { Start-Process explorer.exe "/select,`"$($pic.File)`"" }
        Show-Toast 'Saved as Headroom-my-pc.png in your Pictures folder' $Gly.Check
    } catch { Write-ErrorLog $_; Show-Toast "Couldn't save the picture" $Gly.Info }
})
$ui.BtnShareCopy.Add_Click({
    try {
        $pic = Save-SharePicture
        if (-not $env:HEADROOM_SNAPSHOT) {
            $data = New-Object Windows.DataObject
            $data.SetImage($pic.Image)
            $files = New-Object Collections.Specialized.StringCollection; [void]$files.Add($pic.File)
            $data.SetFileDropList($files)
            [Windows.Clipboard]::SetDataObject($data, $true)
        }
        Show-Toast 'Copied! Paste it in Discord with Ctrl+V' $Gly.Check
    } catch { Write-ErrorLog $_; Show-Toast "Couldn't copy the picture - try again" $Gly.Info }
})

# ================================================================== first-run tour
$TourSteps = @(
    @{ T = $null; G = 0xE70E; Title = 'Welcome to Headroom'; Body = 'Headroom makes room for your games: it closes apps you don''t need while you play, cleans up junk and checks your PC. This quick tour shows you around - it takes about a minute.' }
    @{ T = 'BtnOptimize'; G = 0xE945; Title = 'One button to free up memory'; Body = 'Optimize closes the apps you switched on in the list, so your game gets more memory. Restore brings them back quietly when you are done.' }
    @{ T = 'AppsPage'; G = 0xE71D; Title = 'Your running apps'; Body = 'Switched on = closed when you press Optimize. Apps you might be using, like Discord or Spotify, stay open unless you say so.' }
    @{ T = 'GameCard'; G = 0xE7FC; Title = 'Game boost'; Body = 'When a game starts, Headroom notices it by itself, gives it priority and switches to the fast power plan. Everything goes back to normal when you quit.' }
    @{ T = 'NavGames'; G = 0xE7FC; Title = 'Your games'; Body = 'Every game installed from Steam, Epic, Xbox and more, grouped by disk. See which ones you haven''t played in ages and how much space they take.' }
    @{ T = 'NavCleanup'; G = 0xE74D; Title = 'Cleanup'; Body = 'Get disk space back from junk files, huge forgotten files and duplicate copies. Files you delete go to the Recycle Bin first.' }
    @{ T = 'NavHealth'; G = 0xE95E; Title = 'PC health'; Body = 'Checks the settings that slow games down and tests your ping. Share my PC makes a picture of your specs and benchmark score for your friends.' }
    @{ T = 'NavSettings'; G = 0xE713; Title = 'Make it yours'; Body = 'Pick or make a colour theme, move or hide these tabs, set your nickname and choose what Headroom does by itself when a game starts. The search box at the top finds any setting.' }
    @{ T = 'NavDanger'; G = 0xE7BA; Title = 'Danger zone'; Body = 'Removes Windows apps you never use. You hold the button to confirm, so nothing happens by accident.' }
    @{ T = $null; G = 0xE7F4; Hot = $true; Title = 'In-game overlay'; Body = 'Press these keys in a game to show or hide a small CPU, RAM and GPU readout in the corner of your screen.' }
    @{ T = 'BtnClose'; G = 0xE8BB; Title = 'Closing keeps it running'; Body = 'The X sends Headroom to the tray next to the clock, where it keeps watching for games. Right-click the tray icon to quit.' }
)
$tr = @{ i = 0; afterNews = $false; steps = $TourSteps }

function Show-TourStep {
    $step = $tr.steps[$tr.i]; $cnt = $tr.steps.Count
    $ui.TourTitle.Text = $step.Title; $ui.TourBody.Text = $step.Body; $ui.TourGlyph.Text = [string][char]$step.G
    $ui.TourCount.Text = "$($tr.i + 1) of $cnt"
    $ui.TourKeys.Visibility = if ($step.Hot) { 'Visible' } else { 'Collapsed' }
    $ui.BtnTourBack.Visibility = if ($tr.i -gt 0) { 'Visible' } else { 'Collapsed' }
    $ui.BtnTourSkip.Visibility = if ($tr.i -lt $cnt - 1) { 'Visible' } else { 'Hidden' }
    $ui.BtnTourNext.Content = if ($tr.i -eq $cnt - 1) { "Let's go" } elseif ($tr.i -eq 0) { 'Show me' } else { 'Next' }
    $ui.TourDots.Children.Clear()
    for ($k = 0; $k -lt $cnt; $k++) {
        $dot = New-Object Windows.Controls.Border
        $dot.Height = 6; $dot.Width = if ($k -eq $tr.i) { 18 } else { 6 }; $dot.CornerRadius = New-Object Windows.CornerRadius(3)
        $dot.Margin = New-Object Windows.Thickness(0, 0, 5, 0)
        if ($k -eq $tr.i) { $dot.SetResourceReference([Windows.Controls.Border]::BackgroundProperty, 'Accent') } else { $dot.Background = $C.Faint }
        [void]$ui.TourDots.Children.Add($dot)
    }
    $ui.TourOverlay.UpdateLayout()
    $ow = $ui.TourOverlay.ActualWidth; $oh = $ui.TourOverlay.ActualHeight
    $full = New-Object Windows.Media.RectangleGeometry((New-Object Windows.Rect(0, 0, $ow, $oh)))
    $el = if ($step.T) { $ui[$step.T] } else { $null }
    $place = 'Center'
    if ($el -and $el.IsVisible) {
        $pad = 6
        $pt = $el.TransformToVisual($ui.TourOverlay).Transform((New-Object Windows.Point(0, 0)))
        $x1 = [math]::Max(2, $pt.X - $pad); $y1 = [math]::Max(2, $pt.Y - $pad)
        $x2 = [math]::Min($ow - 2, $pt.X + $el.ActualWidth + $pad); $y2 = [math]::Min($oh - 2, $pt.Y + $el.ActualHeight + $pad)
        $hole = New-Object Windows.Rect($x1, $y1, ([math]::Max(1, $x2 - $x1)), ([math]::Max(1, $y2 - $y1)))
        $ui.TourDim.Data = New-Object Windows.Media.CombinedGeometry([Windows.Media.GeometryCombineMode]::Exclude, $full, (New-Object Windows.Media.RectangleGeometry($hole, 13, 13)))
        $ui.TourRing.Margin = New-Object Windows.Thickness($hole.X, $hole.Y, 0, 0); $ui.TourRing.Width = $hole.Width; $ui.TourRing.Height = $hole.Height
        $ui.TourRing.Visibility = 'Visible'
        $place = if (($hole.Y + $hole.Height / 2) -gt $oh / 2) { 'Top' } else { 'Bottom' }
    } else { $ui.TourDim.Data = $full; $ui.TourRing.Visibility = 'Collapsed' }
    $ui.TourCard.VerticalAlignment = $place
    $ui.TourCard.Margin = switch ($place) { 'Top' { New-Object Windows.Thickness(0, 70, 0, 0) } 'Bottom' { New-Object Windows.Thickness(0, 0, 0, 54) } default { New-Object Windows.Thickness(0) } }
}
function Start-Tour {
    # skip the steps for tabs you've hidden
    $tr.steps = @($TourSteps | Where-Object { -not $_.T -or $_.T -notlike 'Nav*' -or $ui[$_.T].Visibility -eq 'Visible' })
    $ui.NavApps.IsChecked = $true
    $tr.i = 0; $ui.TourOverlay.Visibility = 'Visible'
    Show-TourStep
}
function Stop-Tour {
    $ui.TourOverlay.Visibility = 'Collapsed'
    $script:Cfg.tourDone = $true; Save-Config
    if (-not (Test-TabShown 'apps')) { Open-StartPage }
    if ($tr.afterNews) { $tr.afterNews = $false; Show-News $AppVersion $true }
}
function Move-Tour([int]$by) {
    $tr.i += $by
    if ($tr.i -ge $tr.steps.Count) { Stop-Tour } else { if ($tr.i -lt 0) { $tr.i = 0 }; Show-TourStep }
}
$ui.BtnTourNext.Add_Click({ try { Move-Tour 1 } catch { Write-ErrorLog $_ } })
$ui.BtnTourBack.Add_Click({ try { Move-Tour -1 } catch { Write-ErrorLog $_ } })
$ui.BtnTourSkip.Add_Click({ try { Stop-Tour } catch { Write-ErrorLog $_ } })
$ui.BtnTourAgain.Add_Click({ try { $tr.afterNews = $false; Start-Tour } catch { Write-ErrorLog $_ } })
$ui.TourOverlay.Add_SizeChanged({ try { if ($ui.TourOverlay.IsVisible) { Show-TourStep } } catch { Write-ErrorLog $_ } })
$win.Add_PreviewKeyDown({
    param($s, $e)
    try {
        if ($ui.TourOverlay.Visibility -ne 'Visible') { return }
        switch ([string]$e.Key) {
            { $_ -in 'Right', 'Return', 'Space' } { Move-Tour 1; $e.Handled = $true }
            'Left' { Move-Tour -1; $e.Handled = $true }
            'Escape' { Stop-Tour; $e.Handled = $true }
        }
    } catch { Write-ErrorLog $_ }
})

# ================================================================== nickname greeting + daily tip
function Update-Greeting {
    $nick = ([string]$script:Cfg.nickname).Trim()
    if (-not $nick) { $ui.Greeting.Visibility = 'Collapsed'; return }
    $hr = (Get-Date).Hour
    $ui.Greeting.Text = if ($hr -lt 5) { "Up late, $nick?" } elseif ($hr -lt 12) { "Good morning, $nick" } elseif ($hr -lt 18) { "Good afternoon, $nick" } elseif ($hr -lt 22) { "Good evening, $nick" } else { "Late game, $nick?" }
    $ui.Greeting.Visibility = 'Visible'
}
function Save-Nickname {
    $nick = (([string]$ui.SetNickname.Text) -replace '[\x00-\x1F]', '').Trim()
    if ($nick.Length -gt 20) { $nick = $nick.Substring(0, 20) }
    $ui.SetNickname.Text = $nick
    $script:Cfg.nickname = $nick; Save-Config
    Update-Greeting
    if ($nick) { Show-Toast "Nice to meet you, $nick!" $Gly.Check } else { Show-Toast 'Nickname removed' $Gly.Check }
}
$ui.SetNickname.Text = [string]$script:Cfg.nickname
$ui.BtnSaveNickname.Add_Click({ try { Save-Nickname } catch { Write-ErrorLog $_ } })
$ui.SetNickname.Add_KeyDown({ param($s, $e) try { if ($e.Key -eq 'Return') { Save-Nickname } } catch { Write-ErrorLog $_ } })

$Tips = @(
    'Press Ctrl+Shift+H in a game to show or hide the Headroom overlay.'
    'A wired (Ethernet) cable to your router usually gives lower and steadier ping than Wi-Fi.'
    'Close your browser before playing. A handful of tabs can easily use 1-2 GB of memory.'
    'Check that your monitor runs at its full refresh rate: Windows Settings > System > Display > Advanced display. A 144 Hz screen stuck at 60 Hz is very common.'
    'Update your graphics driver every few months. New drivers often fix bugs and speed up recent games.'
    'Restart your PC every few days. It clears out memory leaks and finishes pending updates.'
    'If your RAM box says something like DDR5-6000, turn on EXPO or XMP in the BIOS so it actually runs that fast.'
    'Steam can move a game to another disk without downloading it again: right-click it > Properties > Installed Files > Move install folder.'
    'Keep at least 15% of your system drive free so Windows and game updates have room to work.'
    'Downloads in the background (Steam, Windows Update, OneDrive) raise your ping. PC health shows what is using the internet.'
    'Playing on a laptop? Plug in the charger. On battery, the processor and graphics card slow down to save power.'
    'Pick the game server region closest to you - distance adds ping that no setting can remove.'
    'Turn off "Enhance pointer precision" in Windows mouse settings so your aim feels the same at any hand speed.'
    'Turn off in-game overlays you never use (Steam, Discord, GeForce Experience) if a game stutters.'
    'Games you haven''t played in 6 months show up in red on the Games tab - uninstalling them frees space fast.'
    'Right-click the Headroom icon next to the clock to Optimize without opening the window.'
    'Share my PC on the PC health page makes a picture of your specs to paste in Discord.'
    'Capping your FPS a little below your monitor''s refresh rate (like 141 on a 144 Hz screen) can make games feel smoother.'
    'Fullscreen mode usually has a bit less input delay than windowed mode.'
    'Dust makes your PC hotter and slower. Clean the fans every few months - with the PC turned off and unplugged.'
    'Cleanup > Large files finds huge files you forgot about, like old videos and installers.'
    'Compare benchmark scores with friends: the Share my PC card shows yours.'
)
$tipState = @{ shift = 0 }
function Update-Tip {
    $ui.TipBar.Visibility = if ($script:Cfg.showTips) { 'Visible' } else { 'Collapsed' }
    $ui.TipText.Text = $Tips[((Get-Date).DayOfYear + $tipState.shift) % $Tips.Count]
}
$ui.BtnNextTip.Add_Click({ $tipState.shift++; Update-Tip })
$ui.SetShowTips.IsChecked = [bool]$script:Cfg.showTips
$ui.SetShowTips.Add_Click({ try { $script:Cfg.showTips = [bool]$ui.SetShowTips.IsChecked; Save-Config; Update-Tip } catch { Write-ErrorLog $_ } })
$win.Add_Activated({ try { Update-Greeting; Update-Tip } catch { Write-ErrorLog $_ } })
Update-Greeting; Update-Tip

# ================================================================== tabs, start page, games tab, settings search (2.5 Rearranged)
$TabNav = [ordered]@{ apps = 'NavApps'; games = 'NavGames'; cleanup = 'NavCleanup'; health = 'NavHealth'; settings = 'NavSettings'; danger = 'NavDanger' }
$rar = @{ busy = $false; cards = $null }

# saved order, fixed up so every tab is in it exactly once
function Get-TabOrder {
    $order = New-Object System.Collections.ArrayList
    foreach ($t in @($script:Cfg.tabOrder)) { $t = [string]$t; if ($TabNav.Contains($t) -and -not $order.Contains($t)) { [void]$order.Add($t) } }
    foreach ($t in $TabNav.Keys) { if (-not $order.Contains($t)) { [void]$order.Add($t) } }
    $order.ToArray()
}
function Test-TabShown([string]$id) { $id -eq 'settings' -or -not (@($script:Cfg.hiddenTabs) -contains $id) }
function Get-StartTab {
    $want = [string]$script:Cfg.startPage
    if ($TabNav.Contains($want) -and (Test-TabShown $want)) { return $want }
    foreach ($t in @(Get-TabOrder)) { if (Test-TabShown $t) { return $t } }
    'settings'
}
function Open-StartPage { $ui[$TabNav[(Get-StartTab)]].IsChecked = $true }

function Update-TabList {
    $rows = New-Object System.Collections.ArrayList
    foreach ($t in @(Get-TabOrder)) {
        $isSet = ($t -eq 'settings')
        [void]$rows.Add((New-Item2 @{ Title = [string]$ui[$TabNav[$t]].Content; Key = $t; Flag = (Test-TabShown $t); Badge = $(if ($isSet) { 'Always shown' } else { '' }); Action = $(if ($isSet) { '' } else { 'x' }) }))
    }
    $ui.TabsList.ItemsSource = $rows.ToArray()
    $rar.busy = $true
    try { $ui['StPg_' + (Get-StartTab)].IsChecked = $true } finally { $rar.busy = $false }
}
function Update-Tabs {
    $order = @(Get-TabOrder)
    $segs = $ui.StPg_apps.Parent
    $ui.NavBar.Children.Clear(); $segs.Children.Clear()
    foreach ($t in $order) {
        $vis = if (Test-TabShown $t) { 'Visible' } else { 'Collapsed' }
        $nb = $ui[$TabNav[$t]]; [void]$ui.NavBar.Children.Add($nb); $nb.Visibility = $vis
        $sp = $ui['StPg_' + $t]; [void]$segs.Children.Add($sp); $sp.Visibility = $vis
    }
    # the page you're on got hidden: go to Settings, which always stays
    foreach ($t in $order) { if (-not (Test-TabShown $t) -and $ui[$TabNav[$t]].IsChecked) { $ui.NavSettings.IsChecked = $true } }
    Update-TabList
}
function Move-Tab([string]$id, [int]$by) {
    $order = [Collections.ArrayList]@(Get-TabOrder)
    $i = $order.IndexOf($id); $j = $i + $by
    if ($i -lt 0 -or $j -lt 0 -or $j -ge $order.Count) { return }
    $order[$i] = $order[$j]; $order[$j] = $id
    $script:Cfg.tabOrder = [object[]]$order.ToArray(); Save-Config
    Update-Tabs
}
function Set-TabShown([string]$id, [bool]$show) {
    if ($id -eq 'settings' -or -not $TabNav.Contains($id)) { return }
    $left = @($script:Cfg.hiddenTabs | Where-Object { $_ -and $_ -ne $id })
    if (-not $show) { $left += $id }
    $script:Cfg.hiddenTabs = [object[]]$left; Save-Config
    Update-Tabs
    $nm = [string]$ui[$TabNav[$id]].Content
    if ($show) { Show-Toast "$nm tab is back" } else { Show-Toast "$nm tab hidden. Switch it back on here any time" }
}
$ui.TabsList.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler] {
    param($s, $e)
    try {
        $b = $e.OriginalSource; $it = $b.Tag
        if ($it -isnot [Headroom.Item]) { return }
        switch ([string]$b.CommandParameter) {
            'up' { Move-Tab $it.Key -1 }
            'down' { Move-Tab $it.Key 1 }
            'show' { Set-TabShown $it.Key ([bool]$b.IsChecked) }
        }
    } catch { Write-ErrorLog $_ }
})
foreach ($t in $TabNav.Keys) {
    $ui['StPg_' + $t].Tag = $t
    $ui['StPg_' + $t].Add_Checked({
        try {
            if ($rar.busy) { return }
            $script:Cfg.startPage = [string]$this.Tag; Save-Config
            Show-Toast "Headroom will open on $($this.Content) from now on"
        } catch { Write-ErrorLog $_ }
    })
}
$ui.BtnTabsReset.Add_Click({
    try {
        $script:Cfg.tabOrder = [object[]]@($ConfigDefaults.tabOrder); $script:Cfg.hiddenTabs = @(); $script:Cfg.startPage = $ConfigDefaults.startPage
        Save-Config; Update-Tabs
        Show-Toast 'Tabs are back to normal' $Gly.Undo
    } catch { Write-ErrorLog $_ }
})
Update-Tabs

# --- games tab: card size and hidden games
$GameCardSizes = @{ small = @(136, 178); normal = @(172, 226); big = @(224, 294) }
function Set-GameCardSize {
    $sz = $GameCardSizes[[string]$script:Cfg.gameCardSize]; if (-not $sz) { $sz = $GameCardSizes.normal }
    $win.Resources['GameCardW'] = [double]$sz[0]; $win.Resources['GameCoverH'] = [double]$sz[1]
}
function Update-HiddenGames {
    $names = @($script:Cfg.hiddenGames | Where-Object { $_ } | ForEach-Object { [string]$_ } | Sort-Object -Unique)
    $ui.HiddenGamesList.ItemsSource = $names
    $ui.HiddenGamesEmpty.Visibility = if ($names.Count) { 'Collapsed' } else { 'Visible' }
    $ui.BtnGamesHidden.Content = "$($names.Count) hidden"
    $ui.BtnGamesHidden.Visibility = if ($names.Count) { 'Visible' } else { 'Collapsed' }
}
function Set-GameHidden([string]$title, [bool]$hide) {
    if (-not $title) { return }
    $left = @($script:Cfg.hiddenGames | Where-Object { $_ -and $_ -ne $title })
    if ($hide) { $left += $title }
    $script:Cfg.hiddenGames = [object[]]$left; Save-Config
    Update-HiddenGames
    if ($gm.all.Count) { Update-GameView }
}
foreach ($n in 'GcSz_small', 'GcSz_normal', 'GcSz_big') {
    if ($n -eq "GcSz_$($script:Cfg.gameCardSize)") { $ui[$n].IsChecked = $true }
    $ui[$n].Add_Checked({
        try {
            if ($rar.busy) { return }
            $script:Cfg.gameCardSize = ([string]$this.Name).Substring(5); Save-Config; Set-GameCardSize
        } catch { Write-ErrorLog $_ }
    })
}
if (-not ($ui.GcSz_small.IsChecked -or $ui.GcSz_big.IsChecked)) { $ui.GcSz_normal.IsChecked = $true }
$ui.HiddenGamesList.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler] {
    param($s, $e)
    try {
        $nm = [string]$e.OriginalSource.Tag
        if ($nm) { Set-GameHidden $nm $false; Show-Toast "$nm is back on the Games tab" }
    } catch { Write-ErrorLog $_ }
})
$ui.BtnGamesHidden.Add_Click({ try { $ui.NavSettings.IsChecked = $true; $ui.SettingsSearch.Text = ''; $ui.GamesSetCard.BringIntoView() } catch { Write-ErrorLog $_ } })
$ui.BtnGamesSetReset.Add_Click({
    try {
        $script:Cfg.gameCardSize = $ConfigDefaults.gameCardSize; $script:Cfg.hiddenGames = @(); Save-Config
        $rar.busy = $true; try { $ui.GcSz_normal.IsChecked = $true } finally { $rar.busy = $false }
        Set-GameCardSize; Update-HiddenGames
        if ($gm.all.Count) { Update-GameView }
        Show-Toast 'Games tab is back to normal' $Gly.Undo
    } catch { Write-ErrorLog $_ }
})
Set-GameCardSize
Update-HiddenGames

# --- settings search: hides the cards that don't match
function Add-UiText($node, $acc) {
    if ($node -is [Windows.Controls.TextBlock]) { [void]$acc.Append(' ').Append($node.Text) }
    elseif ($node -is [Windows.Controls.ContentControl] -and $node.Content -is [string]) { [void]$acc.Append(' ').Append($node.Content) }
    if ($node -is [Windows.FrameworkElement] -and $node.ToolTip -is [string]) { [void]$acc.Append(' ').Append($node.ToolTip) }
    if ($node -is [Windows.DependencyObject]) { foreach ($ch in [Windows.LogicalTreeHelper]::GetChildren($node)) { Add-UiText $ch $acc } }
}
function Find-Setting {
    $q = ([string]$ui.SettingsSearch.Text).Trim().ToLower()
    $ui.SettingsSearchHint.Visibility = if ($ui.SettingsSearch.Text) { 'Collapsed' } else { 'Visible' }
    if (-not $rar.cards) {
        $rar.cards = @(foreach ($el in $ui.SettingsStack.Children) {
            if ($el -isnot [Windows.Controls.Border]) { continue }
            $acc = New-Object Text.StringBuilder; [void]$acc.Append([string]$el.Tag); Add-UiText $el $acc
            @{ El = $el; Text = $acc.ToString().ToLower() }
        })
    }
    $words = @($q -split '\s+' | Where-Object { $_ })
    $hits = 0
    foreach ($cd in $rar.cards) {
        $ok = $true; foreach ($w in $words) { if (-not $cd.Text.Contains($w)) { $ok = $false; break } }
        $cd.El.Visibility = if ($ok) { 'Visible' } else { 'Collapsed' }
        if ($ok) { $hits++ }
    }
    $ui.SettingsNoMatch.Visibility = if ($words.Count -and -not $hits) { 'Visible' } else { 'Collapsed' }
    if ($words.Count) { $ui.SettingsPage.ScrollToTop() }
}
$ui.SettingsSearch.Add_TextChanged({ try { Find-Setting } catch { Write-ErrorLog $_ } })
$ui.SettingsSearch.Add_KeyDown({
    param($s, $e)
    try {
        if ($e.Key -eq 'Escape') { $ui.SettingsSearch.Text = ''; $e.Handled = $true }
        elseif ($e.Key -eq 'Return') { $first = @($rar.cards | Where-Object { $_.El.Visibility -eq 'Visible' })[0]; if ($first) { $first.El.BringIntoView() } }
    } catch { Write-ErrorLog $_ }
})

# --- Start menu shortcut, so typing "headroom" in Windows search finds it (no admin needed: it's your own Start menu)
function Sync-StartMenu {
    if (-not $env:HEADROOM_EXE -or $env:HEADROOM_SNAPSHOT) { return }
    $lnk = Join-Path ([Environment]::GetFolderPath('Programs')) 'Headroom.lnk'
    if ($script:Cfg.startMenu) {
        $wsh = New-Object -ComObject WScript.Shell
        if ((Test-Path $lnk) -and $wsh.CreateShortcut($lnk).TargetPath -eq $env:HEADROOM_EXE) { return }
        $lk = $wsh.CreateShortcut($lnk)
        $lk.TargetPath = $env:HEADROOM_EXE; $lk.WorkingDirectory = Split-Path $env:HEADROOM_EXE
        $lk.IconLocation = "$env:HEADROOM_EXE,0"; $lk.Description = 'Make room for your games'
        $lk.Save()
    } elseif (Test-Path $lnk) { Remove-Item $lnk -Force }
}
if ($env:HEADROOM_EXE) { $ui.SetStartMenu.IsChecked = [bool]$script:Cfg.startMenu } else { $ui.SetStartMenu.Visibility = 'Collapsed' }
$ui.SetStartMenu.Add_Click({
    try {
        $script:Cfg.startMenu = [bool]$ui.SetStartMenu.IsChecked; Save-Config; Sync-StartMenu
        if ($script:Cfg.startMenu) { Show-Toast 'Type "headroom" in Windows search to find it' } else { Show-Toast 'Removed Headroom from the Start menu' }
    } catch { Write-ErrorLog $_; Show-Toast "Couldn't change the Start menu" $Gly.Warn }
})
try { Sync-StartMenu } catch { Write-ErrorLog $_ }
