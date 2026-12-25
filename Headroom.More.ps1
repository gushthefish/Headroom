# Headroom - features from 2.6 on. Dot-sourced from inside Show-Headroom, right after Headroom.Features.ps1.
# Note: PowerShell variable names ignore case, so this file avoids $c, $g, $st-like short names.

function Invoke-ButtonClick($btn) { $btn.RaiseEvent((New-Object Windows.RoutedEventArgs([Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }

# ================================================================== app names, groups, search and sort (2.6 Your Rules)
function Get-AppTitle([string]$name) { foreach ($an in @($script:Cfg.appNames)) { if ($an -and $an.name -eq $name) { return [string]$an.label } }; '' }
function Get-AppGroup([string]$name) { foreach ($ag in @($script:Cfg.appGroups)) { if ($ag -and @($ag.apps) -contains $name) { return [string]$ag.name } }; '' }

$apv = @{ group = ''; busy = $false; row = $null; pick = ''; news = @() }
$groupItems = & $NewCol; $ui.GroupList.ItemsSource = $groupItems

function Test-AppShown($row) {
    if ($apv.group -and (Get-AppGroup $row.Name) -ne $apv.group) { return $false }
    $q = $ui.AppSearch.Text.Trim()
    (-not $q) -or $row.Title.IndexOf($q, [StringComparison]::OrdinalIgnoreCase) -ge 0 -or $row.Name.IndexOf($q, [StringComparison]::OrdinalIgnoreCase) -ge 0
}
# Filters and sorts what you see. The full lists stay as they are, so apps that are filtered away keep their switch.
function Update-AppView {
    $q = $ui.AppSearch.Text.Trim(); $ui.AppSearchHint.Visibility = if ($ui.AppSearch.Text) { 'Collapsed' } else { 'Visible' }
    $sortBy = switch ([string]$script:Cfg.appSort) { 'cpu' { 'Cpu' } 'name' { 'Title' } default { 'RamMB' } }
    $dirn = if ($sortBy -eq 'Title') { 'Ascending' } else { 'Descending' }
    $any = 0
    foreach ($pair in @(@('suggest', 'Safe'), @('ask', 'Ask'), @('other', 'Other'), @('kept', 'Kept'), @('locked', 'Locked'))) {
        $cv = [Windows.Data.CollectionViewSource]::GetDefaultView($lists[$pair[0]])
        $cv.Filter = if ($q -or $apv.group) { [Predicate[object]] { param($row) Test-AppShown $row } } else { $null }
        $cv.SortDescriptions.Clear(); $cv.SortDescriptions.Add((New-Object ComponentModel.SortDescription($sortBy, $dirn)))
        $n = 0; foreach ($x in $cv) { $n++ }
        $any += $n
        $ui['Sec' + $pair[1]].Visibility = if ($n) { 'Visible' } else { 'Collapsed' }
        $ui['Count' + $pair[1]].Text = "$n"
    }
    $ui.AppsNoMatch.Visibility = if ($any) { 'Collapsed' } else { 'Visible' }
}
function Update-GroupBar {
    $names = @($script:Cfg.appGroups | Where-Object { $_ -and $_.name } | ForEach-Object { [string]$_.name })
    if ($apv.group -and $names -notcontains $apv.group) { $apv.group = '' }
    $groupItems.Clear()
    $groupItems.Add((New-Item2 @{ Title = 'All apps'; Key = ''; Selected = (-not $apv.group) }))
    foreach ($nm in $names) { $groupItems.Add((New-Item2 @{ Title = $nm; Key = $nm; Selected = ($nm -eq $apv.group) })) }
    $ui.GroupBar.Visibility = if ($names.Count) { 'Visible' } else { 'Collapsed' }
    $ui.GroupActs.Visibility = if ($apv.group) { 'Visible' } else { 'Collapsed' }
}
function Set-AppGroupFilter([string]$name) { $apv.group = $name; Update-GroupBar; Update-AppView }

# Switches a whole group on or off. Apps in use (sound or mic) are left alone, like everywhere else.
function Set-GroupSelected([bool]$on) {
    $busyApps = @()
    foreach ($k in 'suggest', 'ask', 'other', 'kept') {
        foreach ($row in @($lists[$k])) {
            if ((Get-AppGroup $row.Name) -ne $apv.group) { continue }
            if ($on -and ($row.Data.Mic -or $row.Data.AudioNow)) { $busyApps += $row.Title; continue }
            $st.suppress = $true; try { $row.Selected = $on } finally { $st.suppress = $false }
            $st.choice[$row.Name] = $on
            if ($on) { $st.confirmed[$row.Name] = $true } else { [void]$st.confirmed.Remove($row.Name) }
        }
    }
    Update-Hero
    if ($busyApps.Count) { Show-Toast "Left $($busyApps -join ', ') alone because you're using it" $Gly.Sound }
}
$ui.GroupList.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler] {
    param($s, $e) try { if ($e.OriginalSource.Tag) { Set-AppGroupFilter ([string]$e.OriginalSource.Tag.Key) } } catch { Write-ErrorLog $_ }
})
$ui.BtnGroupOn.Add_Click({ try { Set-GroupSelected $true } catch { Write-ErrorLog $_ } })
$ui.BtnGroupOff.Add_Click({ try { Set-GroupSelected $false } catch { Write-ErrorLog $_ } })
$ui.AppSearch.Add_TextChanged({ try { Update-AppView } catch { Write-ErrorLog $_ } })
$ui.AppSearch.Add_KeyDown({ param($s, $e) if ($e.Key -eq 'Escape') { $ui.AppSearch.Text = ''; $e.Handled = $true } })
foreach ($n in 'ram', 'cpu', 'name') {
    if ($script:Cfg.appSort -eq $n) { $ui["ApSo_$n"].IsChecked = $true }
    $ui["ApSo_$n"].Add_Checked({ try { if ($apv.busy) { return }; $script:Cfg.appSort = ([string]$this.Name).Substring(5); Save-Config; Update-AppView } catch { Write-ErrorLog $_ } })
}

# --- rename an app / pick its group
function Update-GroupPick {
    $names = @($script:Cfg.appGroups | Where-Object { $_ -and $_.name } | ForEach-Object { [string]$_.name }) + @($apv.news)
    $ui.AppEditGroups.ItemsSource = @(@(New-Item2 @{ Title = 'No group'; Key = ''; Selected = (-not $apv.pick) }) + @(foreach ($nm in $names) { New-Item2 @{ Title = $nm; Key = $nm; Selected = ($nm -eq $apv.pick) } }))
}
function Open-AppEdit($row) {
    $apv.row = $row; $apv.pick = Get-AppGroup $row.Name; $apv.news = @()
    $ui.AppEditTitle.Text = $row.Title
    $ui.AppEditSub.Text = if ($row.Title -ne $row.Name) { "Really called $($row.Name). Leave the name empty to go back to that." } else { 'Give it a name you like, or put it in a group.' }
    $ui.AppEditName.Text = $row.Title; $ui.AppEditNewGroup.Text = ''
    Update-GroupPick
    $ui.AppEditOverlay.Visibility = 'Visible'
    [void]$ui.AppEditName.Focus(); $ui.AppEditName.SelectAll()
}
function Add-NewGroup {
    $nm = ($ui.AppEditNewGroup.Text -replace '[\x00-\x1F]', '').Trim()
    if (-not $nm) { return }
    $have = @(@($script:Cfg.appGroups | Where-Object { $_ } | ForEach-Object { [string]$_.name }) + @($apv.news) | Where-Object { $_ -eq $nm })
    if ($have.Count) { $nm = $have[0] } else { $apv.news = @($apv.news) + $nm }
    $apv.pick = $nm; $ui.AppEditNewGroup.Text = ''; Update-GroupPick
}
function Save-AppEdit {
    Add-NewGroup   # typed a group but didn't press the button
    $row = $apv.row; $name = $row.Name
    $label = ($ui.AppEditName.Text -replace '[\x00-\x1F]', '').Trim()
    $left = @($script:Cfg.appNames | Where-Object { $_ -and $_.name -ne $name })
    if ($label -and $label -ne $name) { $left += [pscustomobject]@{ name = $name; label = $label } } else { $label = '' }
    $script:Cfg.appNames = [object[]]$left
    $newGroups = @(foreach ($ag in @($script:Cfg.appGroups)) {
        if (-not $ag -or -not $ag.name) { continue }
        [pscustomobject]@{ name = [string]$ag.name; apps = [object[]]@($ag.apps | Where-Object { $_ -and $_ -ne $name }) }
    })
    if ($apv.pick) {
        $hit = @($newGroups | Where-Object { $_.name -eq $apv.pick })[0]
        if (-not $hit) { $hit = [pscustomobject]@{ name = $apv.pick; apps = [object[]]@() }; $newGroups += $hit }
        $hit.apps = [object[]](@($hit.apps) + $name)
    }
    $script:Cfg.appGroups = [object[]]@($newGroups | Where-Object { @($_.apps).Count })   # empty groups go away
    Save-Config
    $row.Title = $label
    $ui.AppEditOverlay.Visibility = 'Collapsed'
    Update-GroupBar; Update-AppView
}
$ui.AppsPage.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler] {
    param($s, $e) try { if ($e.OriginalSource.Tag -is [Headroom.AppRow]) { Open-AppEdit $e.OriginalSource.Tag } } catch { Write-ErrorLog $_ }
})
$ui.AppEditGroups.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler] {
    param($s, $e) try { if ($e.OriginalSource.Tag) { $apv.pick = [string]$e.OriginalSource.Tag.Key; Update-GroupPick } } catch { Write-ErrorLog $_ }
})
$ui.BtnGroupAdd.Add_Click({ try { Add-NewGroup } catch { Write-ErrorLog $_ } })
$ui.AppEditNewGroup.Add_KeyDown({ param($s, $e) try { if ($e.Key -eq 'Return') { Add-NewGroup; $e.Handled = $true } } catch { Write-ErrorLog $_ } })
$ui.AppEditName.Add_KeyDown({ param($s, $e) try { if ($e.Key -eq 'Return') { Save-AppEdit } elseif ($e.Key -eq 'Escape') { $ui.AppEditOverlay.Visibility = 'Collapsed' } } catch { Write-ErrorLog $_ } })
$ui.BtnAppEditSave.Add_Click({ try { Save-AppEdit } catch { Write-ErrorLog $_ } })
$ui.BtnAppEditCancel.Add_Click({ $ui.AppEditOverlay.Visibility = 'Collapsed' })
Update-GroupBar

# ================================================================== rules for one game (2.6 Your Rules)
$grl = @{ title = ''; path = ''; exe = ''; gpu = $null }
$GameRuleNames = [ordered]@{ boost = 'High CPU priority'; power = 'High performance power'; overlay = 'Overlay'; optimize = 'Optimize' }

function Get-FpsTip {
    $hz = [Headroom.Screen]::Refresh(); $now = $hz[0]; $max = $hz[1]
    if ($now -lt 30) { return @('FPS cap', "Couldn't read your screen's refresh rate.") }
    $tip = "Your screen shows $now frames a second. Cap the game at $($now - 3) FPS if you have G-Sync or FreeSync on, or at $now if you don't. More than that just makes heat."
    if ($max - $now -gt 5) { $tip = "Your screen can do $max Hz but it's set to $now. Change it in Windows Settings > System > Display > Advanced display. After that, cap games at $($max - 3) FPS with G-Sync or FreeSync, or $max without." }
    if ($null -eq $grl.gpu) { $grl.gpu = [string](@(Get-CimInstance Win32_VideoController -Property AdapterCompatibility -ErrorAction SilentlyContinue | ForEach-Object { $_.AdapterCompatibility }) -join ' ') }
    $where = if ($grl.gpu -match 'NVIDIA') { 'the NVIDIA app or NVIDIA Control Panel (Max Frame Rate)' } elseif ($grl.gpu -match 'AMD|Advanced Micro') { 'AMD Software (Frame Rate Target Control)' } else { 'your graphics card app' }
    $where = [Headroom.Lang]::T("Look for a max FPS option in the game's own settings first. If there isn't one, use $([Headroom.Lang]::T($where)).")
    @('FPS cap', "$([Headroom.Lang]::T($tip))`n`n$where")
}
function Update-RulesApps { $ui.RulesAppsBox.Opacity = if ($ui.Gr_optimize_on.IsChecked -or ($ui.Gr_optimize_def.IsChecked -and $script:Cfg.autoOptimizeOnGame)) { 1 } else { 0.45 } }

function Open-GameRules([string]$title, [string]$path, [string]$exe) {
    $gp = Find-GameProfile $(if ($path) { $path.TrimEnd('\') + '\x' } else { '' }) $exe
    if ($gp) { $title = [string]$gp.title; $path = [string]$gp.path; $exe = [string]$gp.exe }
    $grl.title = $title; $grl.path = $path; $grl.exe = $exe
    $ui.RulesTitle.Text = "Rules for $title"
    foreach ($k in $GameRuleNames.Keys) {
        $val = if ($gp -and $gp.$k -in 'on', 'off') { [string]$gp.$k } else { 'def' }
        $ui["Gr_${k}_$val"].IsChecked = $true
        $ui["Gr_${k}_def"].Content = if ($script:Cfg.($GameRuleSettings[$k])) { 'Normal (on)' } else { 'Normal (off)' }
    }
    $keep = @($gp.keep | Where-Object { $_ }); $close = @($gp.close | Where-Object { $_ })
    $shut = @(@($script:Cfg.apps | Where-Object { $_.type -eq 'suggest' -and @($script:Cfg.alwaysKeep) -notcontains $_.name } | ForEach-Object { [string]$_.name }) + @($script:Cfg.alwaysClose) + $keep | Where-Object { $_ } | Sort-Object -Unique)
    $open = @(@($script:Cfg.apps | Where-Object { $_.type -eq 'ask' } | ForEach-Object { [string]$_.name }) + @($script:Cfg.alwaysKeep) + $close | Where-Object { $_ -and $shut -notcontains $_ } | Sort-Object -Unique)
    $label = { param($nm) $lb = Get-AppTitle $nm; if ($lb) { $lb } else { $nm } }
    $ui.RulesKeepList.ItemsSource = @(foreach ($nm in $shut) { New-Item2 @{ Title = (& $label $nm); Key = $nm; Selected = ($keep -contains $nm) } })
    $ui.RulesCloseList.ItemsSource = @(foreach ($nm in $open) { New-Item2 @{ Title = (& $label $nm); Key = $nm; Selected = ($close -contains $nm) } })
    $tip = Get-FpsTip; $ui.FpsTitle.Text = $tip[0]; $ui.FpsText.Text = $tip[1]
    $ui.BtnRulesRemove.Visibility = if ($gp) { 'Visible' } else { 'Collapsed' }
    Update-RulesApps
    $ui.RulesScroll.ScrollToTop(); $ui.RulesOverlay.Visibility = 'Visible'
}
function Update-ProfileList {
    $rows = @(foreach ($gp in @($script:Cfg.gameProfiles)) {
        if (-not $gp) { continue }
        $bits = @(foreach ($k in $GameRuleNames.Keys) { if ($gp.$k -in 'on', 'off') { "$([Headroom.Lang]::T($GameRuleNames[$k])) $([Headroom.Lang]::T($gp.$k))" } })
        $nk = @($gp.keep | Where-Object { $_ }).Count; $nc = @($gp.close | Where-Object { $_ }).Count
        if ($nk) { $bits += [Headroom.Lang]::T("leaves $nk open") }; if ($nc) { $bits += [Headroom.Lang]::T("closes $nc more") }
        New-Item2 @{ Title = [string]$gp.title; Sub = ($bits -join '  -  '); Data = $gp }
    })
    $ui.ProfileList.ItemsSource = $rows
    $ui.ProfilesEmpty.Visibility = if ($rows.Count) { 'Collapsed' } else { 'Visible' }
}
# Rules changed while a game is running: use them right away.
function Sync-RunningGame {
    if (-not $script:GameRunning) { return }
    $script:GameProfile = Find-GameProfile $st.gamePath $st.gameExe
    foreach ($id in @($st.boosted.Keys)) {
        try { $pr = Get-Process -Id $id -ErrorAction Stop; $pr.PriorityClass = if (Test-GameRule 'boost' (Find-GameProfile (Get-ProcPath $pr) $pr.ProcessName)) { 'High' } else { 'Normal' } } catch {}
    }
    [void](Sync-PowerPlan $true)
    $wantOv = Test-GameRule 'overlay'
    if ($wantOv -and -not $ov.auto) { Register-OverlayGame $true } elseif (-not $wantOv -and $ov.auto) { Register-OverlayGame $false }
    Update-GameCard
}
function Save-GameRules([bool]$remove) {
    $new = [pscustomobject]@{ title = $grl.title; path = $grl.path; exe = $grl.exe; boost = 'def'; power = 'def'; overlay = 'def'; optimize = 'def'; keep = @(); close = @() }
    foreach ($k in $GameRuleNames.Keys) { foreach ($o in 'on', 'off') { if ($ui["Gr_${k}_$o"].IsChecked) { $new.$k = $o } } }
    $new.keep = [object[]]@($ui.RulesKeepList.ItemsSource | Where-Object { $_.Selected } | ForEach-Object { $_.Key })
    $new.close = [object[]]@($ui.RulesCloseList.ItemsSource | Where-Object { $_.Selected } | ForEach-Object { $_.Key })
    $left = @($script:Cfg.gameProfiles | Where-Object { $_ -and -not ($_.title -eq $grl.title -and [string]$_.path -eq $grl.path) })
    $empty = -not @($GameRuleNames.Keys | Where-Object { $new.$_ -ne 'def' }).Count -and -not $new.keep.Count -and -not $new.close.Count
    if (-not $remove -and -not $empty) { $left += $new }
    $script:Cfg.gameProfiles = [object[]]@($left | Sort-Object { $_.title }); Save-Config
    $ui.RulesOverlay.Visibility = 'Collapsed'
    Update-ProfileList; Sync-RunningGame
    Show-Toast $(if ($remove -or $empty) { "$($grl.title) uses your normal settings again" } else { "Saved the rules for $($grl.title)" }) $(if ($remove) { $Gly.Undo } else { $Gly.Check })
}
# A game with its own rules picks which apps Optimize closes when it starts.
function Set-ProfileSelection {
    $gp = $script:GameProfile; if (-not $gp) { return }
    $st.suppress = $true
    try {
        foreach ($k in 'suggest', 'ask', 'other', 'kept') {
            foreach ($row in @($lists[$k])) {
                if (@($gp.keep) -contains $row.Name) { $row.Selected = $false }
                elseif (@($gp.close) -contains $row.Name) { $row.Selected = $true }
            }
        }
    } finally { $st.suppress = $false }
}
foreach ($n in 'Gr_optimize_def', 'Gr_optimize_on', 'Gr_optimize_off') { $ui[$n].Add_Checked({ Update-RulesApps }) }
$ui.BtnRulesSave.Add_Click({ try { Save-GameRules $false } catch { Write-ErrorLog $_ } })
$ui.BtnRulesRemove.Add_Click({ try { Save-GameRules $true } catch { Write-ErrorLog $_ } })
$ui.BtnRulesCancel.Add_Click({ $ui.RulesOverlay.Visibility = 'Collapsed' })
$ui.ProfileList.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler] {
    param($s, $e) try { $gp = $e.OriginalSource.Tag.Data; if ($gp) { Open-GameRules ([string]$gp.title) ([string]$gp.path) ([string]$gp.exe) } } catch { Write-ErrorLog $_ }
})
$ui.BtnGameRules.Add_Click({
    try {
        $lib = @($gm.all | Where-Object { $_.Path -and $st.gamePath -and $st.gamePath.StartsWith($_.Path.TrimEnd('\') + '\', 'OrdinalIgnoreCase') })[0]
        if ($lib) { Open-GameRules $lib.Title $lib.Path '' } else { Open-GameRules $st.gameName '' $st.gameExe }
    } catch { Write-ErrorLog $_ }
})
Update-ProfileList

# ================================================================== overlay designer (2.7 Heads Up)
$OvParts = [ordered]@{ cpu = @('CPU', 'Processor'); ram = @('RAM', 'Memory'); gpu = @('GPU', 'Graphics card'); vram = @('VRAM', 'Graphics card memory'); played = @('PLAYED', 'Time in this game'); clock = @('', 'Clock') }
$OvSizes = @{ small = 0.85; normal = 1.0; large = 1.35 }
$OvBacks = @{ dark = '#C40A0E18'; faint = '#590A0E18'; none = '#01000000' }
$OvLookKeys = @{ OvLay = 'ovLayout'; OvSiz = 'ovSize'; OvBck = 'ovBack' }

function Get-OverlayOrder {
    $order = New-Object System.Collections.ArrayList
    foreach ($k in @($script:Cfg.ovOrder) + @($OvParts.Keys)) { $k = [string]$k; if ($OvParts.Contains($k) -and -not $order.Contains($k)) { [void]$order.Add($k) } }
    $order.ToArray()
}
# Builds the overlay from your choices. The overlay stays dark in light mode, because games are behind it.
function Update-OverlayLook {
    $w = $script:OverlayWin; if (-not $w) { return }
    $box = $w.FindName('OvBox'); $stack = $w.FindName('OvStack')
    $col = $script:Cfg.ovLayout -eq 'column'
    $stack.Children.Clear(); $ov.vals.Clear()
    $stack.Orientation = if ($col) { 'Vertical' } else { 'Horizontal' }
    $barEl = New-Object Windows.Controls.Border
    $barEl.CornerRadius = New-Object Windows.CornerRadius(2); $barEl.SetResourceReference([Windows.Controls.Border]::BackgroundProperty, 'Accent')
    if ($col) { $barEl.Height = 4; $barEl.Margin = New-Object Windows.Thickness(0, 1, 10, 6) } else { $barEl.Width = 4; $barEl.Margin = New-Object Windows.Thickness(0, 1, 10, 1) }
    [void]$stack.Children.Add($barEl)
    $clear = $script:Cfg.ovBack -eq 'none'
    foreach ($k in @(Get-OverlayOrder)) {
        if (@($script:Cfg.ovHidden) -contains $k) { continue }
        $line = New-Object Windows.Controls.DockPanel; $line.Margin = if ($col) { New-Object Windows.Thickness(0, 1, 10, 1) } else { New-Object Windows.Thickness(0, 0, 12, 0) }
        if ($OvParts[$k][0]) {
            $lb = New-Object Windows.Controls.TextBlock; $lb.Text = $OvParts[$k][0]; $lb.FontSize = 11; $lb.FontWeight = 'SemiBold'; $lb.VerticalAlignment = 'Center'; $lb.Margin = New-Object Windows.Thickness(0, 0, 5, 0)
            $lb.Foreground = New-FixedBrush $(if ($script:Cfg.ovBack -in 'none', 'faint') { '#D5DBE8' } else { '#8A94AA' })
            [void]$line.Children.Add($lb)
        }
        $tb = New-Object Windows.Controls.TextBlock; $tb.Text = '-'; $tb.FontWeight = 'Bold'; $tb.Foreground = [Windows.Media.Brushes]::White; $tb.MinWidth = if ($k -in 'clock', 'played') { 0 } else { 34 }
        if ($col) { $tb.HorizontalAlignment = 'Right' }
        [void]$line.Children.Add($tb); [void]$stack.Children.Add($line)
        $ov.vals[$k] = $tb
    }
    $bk = $OvBacks[[string]$script:Cfg.ovBack]; if (-not $bk) { $bk = $OvBacks.dark }
    $box.Background = New-FixedBrush $bk
    $box.BorderBrush = if ($ov.moving) { $w.Resources['Accent'] } elseif ($clear) { [Windows.Media.Brushes]::Transparent } else { New-FixedBrush '#30FFFFFF' }
    $box.BorderThickness = New-Object Windows.Thickness($(if ($ov.moving) { 2 } else { 1 }))
    # without a background, a dark glow keeps the numbers readable on bright games
    $stack.Effect = if ($clear) { $fx = New-Object Windows.Media.Effects.DropShadowEffect; $fx.ShadowDepth = 0; $fx.BlurRadius = 5; $fx.Opacity = 1; $fx } else { $null }
    $k2 = $OvSizes[[string]$script:Cfg.ovSize]; if (-not $k2) { $k2 = 1.0 }
    $box.LayoutTransform = New-Object Windows.Media.ScaleTransform($k2, $k2)
    Update-Overlay
}

function Update-OverlayItems {
    $ui.OvItemList.ItemsSource = @(foreach ($k in @(Get-OverlayOrder)) { New-Item2 @{ Title = $OvParts[$k][1]; Key = $k; Flag = (@($script:Cfg.ovHidden) -notcontains $k); Action = 'x' } })
}
function Save-OverlayDesign { Save-Config; Update-OverlayItems; Update-OverlayLook }
$ui.OvItemList.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler] {
    param($s, $e)
    try {
        $b = $e.OriginalSource; $it = $b.Tag; if ($it -isnot [Headroom.Item]) { return }
        if ($b.CommandParameter -eq 'show') {
            $hid = @($script:Cfg.ovHidden | Where-Object { $_ -and $_ -ne $it.Key }); if (-not $b.IsChecked) { $hid += $it.Key }
            if (@(Get-OverlayOrder | Where-Object { $hid -notcontains $_ }).Count -eq 0) { Show-Toast 'Leave at least one thing on' $Gly.Info; Update-OverlayItems; return }
            $script:Cfg.ovHidden = [object[]]$hid
        } else { Move-OverlayItem $it.Key $(if ($b.CommandParameter -eq 'up') { -1 } else { 1 }) }
        Save-OverlayDesign
    } catch { Write-ErrorLog $_ }
})
function Move-OverlayItem([string]$key, [int]$by) {
    $order = [Collections.ArrayList]@(Get-OverlayOrder); $i = $order.IndexOf($key); $j = $i + $by
    if ($i -lt 0 -or $j -lt 0 -or $j -ge $order.Count) { return }
    $order[$i] = $order[$j]; $order[$j] = $key; $script:Cfg.ovOrder = [object[]]$order.ToArray()
}
function Update-OverlayButtons {
    $ov.busy = $true
    try { foreach ($kv in $OvLookKeys.GetEnumerator()) { $rb = $ui["$($kv.Key)_$($script:Cfg.($kv.Value))"]; if ($rb) { $rb.IsChecked = $true } } } finally { $ov.busy = $false }
}
foreach ($n in @($ui.Keys)) {
    if ($n -notmatch '^Ov(Lay|Siz|Bck)_') { continue }
    $ui[$n].Add_Checked({ try { if ($ov.busy) { return }; $bits = ([string]$this.Name) -split '_', 2; $script:Cfg.($OvLookKeys[$bits[0]]) = $bits[1]; Save-Config; Update-OverlayLook } catch { Write-ErrorLog $_ } })
}
function Save-OverlaySpot {
    $w = $script:OverlayWin; $wa = [Windows.SystemParameters]::WorkArea
    $script:Cfg.ovX = [math]::Round([math]::Max(0.0, [math]::Min(1.0, ($w.Left + $w.ActualWidth / 2 - $wa.Left) / $wa.Width)), 4)
    $script:Cfg.ovY = [math]::Round([math]::Max(0.0, [math]::Min(1.0, ($w.Top + $w.ActualHeight / 2 - $wa.Top) / $wa.Height)), 4)
    Save-Config
    foreach ($n in 'OvTL', 'OvTR', 'OvBL', 'OvBR') { $ui[$n].IsChecked = $false }
}
function Set-OverlayMoving([bool]$on) {
    if ($on) { Show-Overlay $true; $ov.auto = $false }
    $ov.moving = $on
    $w = $script:OverlayWin
    [Headroom.Overlay]::SetClickThrough((New-Object Windows.Interop.WindowInteropHelper($w)).Handle, -not $on)
    $w.Cursor = if ($on) { [Windows.Input.Cursors]::SizeAll } else { $null }
    $ui.BtnOverlayMove.Content = if ($on) { 'Done moving' } else { 'Move it' }
    Update-OverlayLook
    if (-not $on) { Set-OverlayPosition }
}
$ui.BtnOverlayMove.Add_Click({
    try {
        $to = -not $ov.moving; Set-OverlayMoving $to
        if ($to) { Show-Toast 'Drag the overlay where you want it, then click Done moving' $Gly.Info }
        elseif ($script:GameRunning -and (Test-GameRule 'overlay')) { $ov.auto = $true } else { Show-Overlay $false; Show-Toast 'Overlay spot saved' }
    } catch { Write-ErrorLog $_ }
})
function Reset-OverlayDesign {
    foreach ($k in 'ovOrder', 'ovHidden', 'ovLayout', 'ovSize', 'ovBack', 'ovX', 'ovY') { $script:Cfg.$k = $ConfigDefaults[$k] }
    Update-OverlayItems; Update-OverlayButtons; Update-OverlayLook
}
Update-OverlayItems; Update-OverlayButtons

# ================================================================== sounds (2.7)
$Chimes = @{ optimize = @(523.3, 659.3, 784.0, 1046.5); restore = @(784.0, 659.3, 523.3); game = @(659.3, 987.8) }
function Invoke-Chime([string]$name) {
    if ($script:Cfg.sounds -notin 'soft', 'arcade' -or $env:HEADROOM_SNAPSHOT) { return }
    try { [Headroom.Chime]::Play([double[]]$Chimes[$name], $(if ($script:Cfg.sounds -eq 'arcade') { 70 } else { 95 }), ($script:Cfg.sounds -eq 'arcade'), $(if ($script:Cfg.sounds -eq 'arcade') { 0.18 } else { 0.35 })) } catch { Write-ErrorLog $_ }
}
if ($script:Cfg.sounds -notin 'soft', 'arcade') { $script:Cfg.sounds = 'off' }
$ui["Snd_$($script:Cfg.sounds)"].IsChecked = $true
foreach ($n in 'off', 'soft', 'arcade') {
    $ui["Snd_$n"].Add_Checked({ try { $v = ([string]$this.Name).Substring(4); if ($script:Cfg.sounds -eq $v) { return }; $script:Cfg.sounds = $v; Save-Config; Invoke-Chime 'optimize' } catch { Write-ErrorLog $_ } })
}

# ================================================================== Discord status (2.7)
# Discord needs an application ID (a public number from discord.com/developers). Without one the card stays hidden.
$DiscordAppId = ''
$dsc = @{ last = '' }
function Sync-Discord {
    if (-not $script:Cfg.discordStatus -or $DiscordAppId -notmatch '^\d{15,22}$') { if ($script:Discord) { $script:Discord.Close(); $script:Discord = $null; $dsc.last = '' }; return }
    if (-not $script:Discord) { $script:Discord = New-Object Headroom.DiscordStatus($DiscordAppId, $(if ($env:HEADROOM_SNAPSHOT) { 'headroom-test-pipe' } else { 'discord-ipc-0' })) }
    $det = ''; $sta = ''; $since = 0L
    if ($st.gameName) {
        $det = "Playing $($st.gameName)"
        $ds = Get-State; $sta = if ($ds.optimized -and $ds.freedMB -gt 0) { (Format-Size $ds.freedMB) + ' of memory freed' } else { 'Boosted by Headroom' }
        if ($st.playStart) { $since = ([DateTimeOffset]$st.playStart).ToUnixTimeSeconds() }
    }
    $sig = "$det|$sta|$since"
    if ($sig -ne $dsc.last) { $dsc.last = $sig; $script:Discord.Set($det, $sta, $since) }
}
$ui.DiscordCard.Visibility = if ($DiscordAppId) { 'Visible' } else { 'Collapsed' }
$ui.SetDiscord.IsChecked = [bool]$script:Cfg.discordStatus
$ui.SetDiscord.Add_Click({ try { $script:Cfg.discordStatus = [bool]$ui.SetDiscord.IsChecked; Save-Config; Sync-Discord } catch { Write-ErrorLog $_ } })

# ================================================================== hidden PC health checks (2.7)
function Get-CheckId([string]$id, [string]$title) {
    $id = ($id -split '\|')[0]
    if ($id -eq 'gpu' -and $title -match '\((.+)\)') { $id = "gpu:$($Matches[1])" }   # two graphics cards are two checks
    $id
}
function Update-HiddenChecks {
    $titles = @($script:Cfg.hiddenChecks | Where-Object { $_ } | ForEach-Object { [string]$_.title })
    $ui.HiddenChecksList.ItemsSource = $titles
    $ui.HiddenChecksBox.Visibility = if ($titles.Count) { 'Visible' } else { 'Collapsed' }
}
function Set-CheckHidden([string]$id, [string]$title, [bool]$hide) {
    $left = @($script:Cfg.hiddenChecks | Where-Object { $_ -and $_.id -ne $id })
    if ($hide) { $left += [pscustomobject]@{ id = $id; title = $title } }
    $script:Cfg.hiddenChecks = [object[]]$left; Save-Config
    if ($hl.last) { Complete-HealthScan $hl.last } else { Update-HiddenChecks }
}
$ui.HiddenChecksList.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler] {
    param($s, $e)
    try { $nm = [string]$e.OriginalSource.Tag; $hit = @($script:Cfg.hiddenChecks | Where-Object { $_ -and $_.title -eq $nm })[0]; if ($hit) { Set-CheckHidden $hit.id $hit.title $false } } catch { Write-ErrorLog $_ }
})

# ================================================================== backgrounds (2.8 Mood)
$BgPath = Join-Path $Here 'background.jpg'
$BgShades = @{ little = 0.3; medium = 0.55; lot = 0.78 }
$bgs = @{ busy = $false; moving = $false; glass = $false; canGlass = ([Environment]::OSVersion.Version.Build -ge 22621) }

# Saves a copy of your picture in Headroom's folder (right way up, not bigger than it needs), so the original can move or go.
function Import-Picture([string]$file, [string]$to, [double]$max) {
    $fs = [IO.File]::OpenRead($file)
    try {
        $fr = [Windows.Media.Imaging.BitmapFrame]::Create($fs, 'IgnoreColorProfile', 'OnLoad')
        $turn = 0; try { $turn = switch ([int]$fr.Metadata.GetQuery('System.Photo.Orientation')) { 3 { 180 } 6 { 90 } 8 { 270 } default { 0 } } } catch {}
        $k = [math]::Min(1.0, $max / [math]::Max($fr.PixelWidth, $fr.PixelHeight))
        $tg = New-Object Windows.Media.TransformGroup
        $tg.Children.Add((New-Object Windows.Media.ScaleTransform($k, $k))); $tg.Children.Add((New-Object Windows.Media.RotateTransform($turn)))
        $enc = New-Object Windows.Media.Imaging.JpegBitmapEncoder; $enc.QualityLevel = 90
        $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create((New-Object Windows.Media.Imaging.TransformedBitmap($fr, $tg))))
        $mem2 = New-Object IO.MemoryStream; $enc.Save($mem2)
        [IO.File]::WriteAllBytes($to, $mem2.ToArray())
    } finally { $fs.Close() }
}
function Import-Background([string]$file) { Import-Picture $file $BgPath 2560 }
function Set-GlassWindow([bool]$on) {
    if ($on -eq $bgs.glass) { return }
    $hw = (New-Object Windows.Interop.WindowInteropHelper($win)).EnsureHandle()
    $wc = New-Object Windows.Shell.WindowChrome
    $wc.CaptionHeight = 56; $wc.ResizeBorderThickness = New-Object Windows.Thickness(6); $wc.CornerRadius = New-Object Windows.CornerRadius(0); $wc.UseAeroCaptionButtons = $false
    $wc.GlassFrameThickness = New-Object Windows.Thickness($(if ($on) { -1 } else { 0 }))
    [Windows.Shell.WindowChrome]::SetWindowChrome($win, $wc)
    [Windows.Interop.HwndSource]::FromHwnd($hw).CompositionTarget.BackgroundColor = if ($on) { [Windows.Media.Colors]::Transparent } else { [Windows.Media.Colors]::Black }
    if ($on) { $win.Background = [Windows.Media.Brushes]::Transparent } else { $win.SetResourceReference([Windows.Controls.Control]::BackgroundProperty, 'C_090D17') }
    [void][Headroom.Glass]::Set($hw, $on, (-not $script:IsLight))
    $bgs.glass = $on
}
function Set-Background {
    $mode = [string]$script:Cfg.bgMode
    if ($mode -notin 'still', 'moving', 'plain', 'picture', 'glass') { $mode = 'still' }
    if ($mode -eq 'glass' -and -not $bgs.canGlass) { $mode = 'still' }
    if ($mode -eq 'picture') {
        try {
            $bmp = New-Object Windows.Media.Imaging.BitmapImage; $bmp.BeginInit(); $bmp.CacheOption = 'OnLoad'; $bmp.CreateOptions = 'IgnoreImageCache'; $bmp.UriSource = New-Object Uri($BgPath); $bmp.EndInit(); $bmp.Freeze()
            $ui.BgPicture.Source = $bmp
        } catch { $mode = 'still' }   # the picture is gone or broken
    }
    $bgs.mode = $mode
    if ($mode -ne 'picture') { $ui.BgPicture.Source = $null }
    $ui.BgPicture.Visibility = if ($mode -eq 'picture') { 'Visible' } else { 'Collapsed' }
    $ui.BgShade.Visibility = if ($mode -in 'picture', 'glass') { 'Visible' } else { 'Collapsed' }
    $shade = $BgShades[[string]$script:Cfg.bgDim]; if (-not $shade) { $shade = 0.55 }
    $ui.BgShade.Opacity = if ($mode -eq 'glass') { 0.62 } else { $shade }
    $ui.GlowLayer.Visibility = if ($mode -in 'still', 'moving') { 'Visible' } else { 'Collapsed' }
    try { Set-GlassWindow ($mode -eq 'glass') } catch { Write-ErrorLog $_ }
    if ($mode -eq 'glass') { $ui.Root.Background = [Windows.Media.Brushes]::Transparent } else { $ui.Root.SetResourceReference([Windows.Controls.Panel]::BackgroundProperty, 'C_090D17') }
    Sync-Glow
}
# The moving glow only moves while you can see it, and rests while a game is running.
function Sync-Glow {
    $want = $bgs.mode -eq 'moving' -and $win.IsVisible -and $win.WindowState -ne 'Minimized' -and -not $script:GameRunning -and (Get-AnimFactor) -gt 0
    if ($want -eq $bgs.moving) { return }
    $bgs.moving = $want
    foreach ($pt in @(@('Aurora1', 260, 120, 23), @('Aurora2', -300, 90, 31), @('Aurora3', -240, -140, 27))) {
        $el = $ui[$pt[0]]
        if (-not $want) { $el.RenderTransform = [Windows.Media.Transform]::Identity; $el.CacheMode = $null; continue }
        $tt = New-Object Windows.Media.TranslateTransform; $el.RenderTransform = $tt
        $el.CacheMode = New-Object Windows.Media.BitmapCache(0.5)   # the blur is drawn once, then only slides around
        foreach ($ax in @(@([Windows.Media.TranslateTransform]::XProperty, $pt[1], $pt[3]), @([Windows.Media.TranslateTransform]::YProperty, $pt[2], ($pt[3] * 0.7)))) {
            $an = New-Object Windows.Media.Animation.DoubleAnimation(0, $ax[1], (New-Object Windows.Duration([TimeSpan]::FromSeconds($ax[2] * (Get-AnimFactor)))))
            $an.AutoReverse = $true; $an.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
            $an.EasingFunction = New-Object Windows.Media.Animation.SineEase -Property @{ EasingMode = 'EaseInOut' }
            [Windows.Media.Animation.Timeline]::SetDesiredFrameRate($an, 24)
            $tt.BeginAnimation($ax[0], $an)
        }
    }
}
function Update-BgButtons {
    $bgs.busy = $true
    try { foreach ($n in "BgMd_$($script:Cfg.bgMode)", "BgDm_$($script:Cfg.bgDim)") { if ($ui[$n]) { $ui[$n].IsChecked = $true } } } finally { $bgs.busy = $false }
    $ui.BgPicRow.Visibility = if ($script:Cfg.bgMode -eq 'picture') { 'Visible' } else { 'Collapsed' }
}
function Select-Background {
    $dlg = New-Object Microsoft.Win32.OpenFileDialog; $dlg.Title = 'Pick a picture'; $dlg.Filter = 'Pictures|*.jpg;*.jpeg;*.png;*.bmp;*.gif;*.tif;*.tiff'
    if (-not $dlg.ShowDialog($win)) { return $false }
    try { Import-Background $dlg.FileName; $true } catch { Write-ErrorLog $_; Show-Toast "Couldn't open that picture" $Gly.Warn; $false }
}
foreach ($n in 'still', 'moving', 'plain', 'picture', 'glass') {
    $ui["BgMd_$n"].Add_Checked({
        try {
            if ($bgs.busy) { return }
            $md = ([string]$this.Name).Substring(5)
            if ($md -eq 'picture' -and -not (Test-Path $BgPath) -and -not (Select-Background)) { Update-BgButtons; return }
            $script:Cfg.bgMode = $md; Save-Config; Update-BgButtons; Set-Background
        } catch { Write-ErrorLog $_ }
    })
}
foreach ($n in 'little', 'medium', 'lot') {
    $ui["BgDm_$n"].Add_Checked({ try { if ($bgs.busy) { return }; $script:Cfg.bgDim = ([string]$this.Name).Substring(5); Save-Config; Set-Background } catch { Write-ErrorLog $_ } })
}
$ui.BtnBgPick.Add_Click({ try { if (Select-Background) { Set-Background } } catch { Write-ErrorLog $_ } })
if (-not $bgs.canGlass) { $ui.BgMd_glass.Visibility = 'Collapsed' }
$win.Add_IsVisibleChanged({ try { Sync-Glow } catch { Write-ErrorLog $_ } })
$win.Add_StateChanged({ try { Sync-Glow } catch { Write-ErrorLog $_ } })
Update-BgButtons
Set-Background

# ================================================================== screenshots and clips (2.8)
$cp = @{ job = $null; ran = $false; found = @(); rows = @(); busy = $false }
# Only folders where games and recorders save by themselves. Your other pictures and videos are never listed.
function Get-ClipPlaces {
    if ($env:HEADROOM_SNAPSHOT) { return , @('Test screenshots', (Join-Path $env:HEADROOM_SNAPSHOT 'clips')) }   # tests never look at real files
    $pics = [Environment]::GetFolderPath('MyPictures'); $vids = [Environment]::GetFolderPath('MyVideos')
    $spots = @(
        @('Windows screenshots', "$pics\Screenshots"), @('Xbox Game Bar', "$vids\Captures"), @('Screen recordings', "$vids\Screen Recordings"),
        @('Medal', "$vids\Medal"), @('OBS', "$vids\obs"), @('AMD recordings', "$vids\Radeon ReLive"), @('NVIDIA recordings', "$vids\NVIDIA"), @('SteelSeries Moments', "$vids\SteelSeries Moments"),
        @('Overwolf', "$vids\Overwolf"), @('Outplayed', "$vids\Outplayed"), @('Roblox', "$pics\Roblox"), @('Roblox videos', "$vids\Roblox"), @('VRChat', "$pics\VRChat"), @('Ubisoft Connect', "$pics\UbisoftConnect")
    )
    $steam = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamPath
    if ($steam) { $spots += , @('Steam screenshots', (Join-Path ($steam -replace '/', '\') 'userdata')) }
    $spots
}
$ClipScanScript = {
    param($spots)
    $ErrorActionPreference = 'SilentlyContinue'
    foreach ($sp in $spots) {
        if (-not (Test-Path -LiteralPath $sp[1])) { continue }
        foreach ($f in Get-ChildItem -LiteralPath $sp[1] -Recurse -File) {
            if ($f.Extension -notmatch '^\.(png|jpe?g|bmp|webp|jxr|gif|mp4|mkv|mov|avi|webm|flv|ts|m4v)$') { continue }
            if ([int]$f.Attributes -band (0x4 -bor 0x1000 -bor 0x400000)) { continue }   # system files, and files that are only in the cloud
            # Steam keeps lots of other things in userdata: only its screenshots folders count (and not their tiny previews)
            if ($sp[0] -eq 'Steam screenshots' -and ($f.DirectoryName -notmatch '\\760\\remote\\\d+\\screenshots$')) { continue }
            [pscustomobject]@{ From = $sp[0]; Path = $f.FullName; Bytes = $f.Length; When = $f.LastWriteTime }
        }
    }
}
function Start-ClipScan {
    if ($cp.job) { return }
    $ui.ClipStatus.Visibility = 'Visible'; $ui.ClipStatus.Text = 'Looking for screenshots and recordings...'; $ui.ClipList.ItemsSource = $null
    $cp.rows = @(); Update-ClipTotal
    $cp.ran = $true; $cp.job = Start-Worker $ClipScanScript @(Get-ClipPlaces); $cpTimer.Start()
}
function Update-ClipTotal {
    if ($cp.busy) { return }
    $sel = @($cp.rows | Where-Object { $_.Selected }); $sum = 0L; foreach ($it in $sel) { $sum += $it.Bytes }
    $ui.ClipTotal.Text = if (-not $sel.Count) { 'Nothing selected' } elseif ($sel.Count -eq 1) { "1 file - $(Format-Bytes $sum) selected" } else { "$($sel.Count) files - $(Format-Bytes $sum) selected" }
    $ui.BtnClipRecycle.IsEnabled = $sel.Count -gt 0
}
function Update-ClipList {
    $days = 0; foreach ($n in 30, 180, 365) { if ($ui["ClAge_$n"].IsChecked) { $days = $n } }
    $cut = (Get-Date).AddDays(-$days)
    $list = @($cp.found | Where-Object { $_ -and ($days -eq 0 -or $_.When -lt $cut) })
    $cp.rows = @(); $all = New-Object System.Collections.ArrayList
    $groupsOut = @(foreach ($grp in ($list | Group-Object From)) {
        $sum = 0L; foreach ($f in $grp.Group) { $sum += $f.Bytes }
        $items = @(foreach ($f in ($grp.Group | Sort-Object When)) {
            $vid = $f.Path -match '\.(mp4|mkv|mov|avi|webm|flv|ts|m4v)$'
            $it = New-Item2 @{ Title = [IO.Path]::GetFileName($f.Path); Path = $f.Path; Bytes = $f.Bytes; Extra = (Format-Bytes $f.Bytes); Badge = $f.When.ToString('d MMM yyyy'); Glyph = [string][char]$(if ($vid) { 0xE714 } else { 0xEB9F }); Brush = $C.Muted }
            if (-not $vid -and $f.Path -notmatch '\.(webp|jxr)$') { $it.Thumb = $f.Path }
            $it.Add_PropertyChanged({ param($s, $e) if ($e.PropertyName -eq 'Selected') { Update-ClipTotal } })
            [void]$all.Add($it); $it
        })
        $gi = New-Item2 @{ Title = $grp.Name; Sub = "$($items.Count) $(if ($items.Count -eq 1) { 'file' } else { 'files' }) - $(Format-Bytes $sum), oldest first"; Bytes = $sum }
        $gi.Data = $items; $gi
    })
    $cp.rows = $all.ToArray()
    $ui.ClipList.ItemsSource = @($groupsOut | Sort-Object Bytes -Descending)
    $ui.ClipStatus.Visibility = if ($groupsOut.Count) { 'Collapsed' } else { 'Visible' }
    if (-not $groupsOut.Count) { $ui.ClipStatus.Text = if ($days) { 'Nothing that old here.' } else { 'No screenshots or recordings found.' } }
    Update-ClipTotal
}
$cpTimer = New-Object Windows.Threading.DispatcherTimer
$cpTimer.Interval = [TimeSpan]::FromMilliseconds(250)
$cpTimer.Add_Tick({
    try {
        if (-not $cp.job -or -not $cp.job.Handle.IsCompleted) { return }
        $res = $null; try { $res = $cp.job.PS.EndInvoke($cp.job.Handle) } catch { Write-ErrorLog $_ }
        Stop-Worker $cp.job; $cp.job = $null; $cpTimer.Stop()
        $cp.found = @($res); Update-ClipList
    } catch { Write-ErrorLog $_ }
})
function Set-ClipsSelected($items, [bool]$on) { $cp.busy = $true; try { foreach ($it in $items) { $it.Selected = $on } } finally { $cp.busy = $false }; Update-ClipTotal }
$ui.ClipList.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler] {
    param($s, $e)
    try {
        $it = $e.OriginalSource.Tag; if ($it -isnot [Headroom.Item]) { return }
        switch ([string]$e.OriginalSource.CommandParameter) {
            'reveal' { Start-Process explorer.exe "/select,`"$($it.Path)`"" }
            'all' { Set-ClipsSelected $it.Data $true }
            'none' { Set-ClipsSelected $it.Data $false }
        }
    } catch { Write-ErrorLog $_ }
})
# Runs only after you hold the confirm button. Uses the Recycle Bin, never a permanent delete.
function Invoke-ClipRecycle {
    if ($env:HEADROOM_SNAPSHOT) { return }
    $sel = @($cp.rows | Where-Object { $_.Selected }); $ok = 0; $bytes = 0L; $gone = @{}
    foreach ($it in $sel) {
        if (Test-ProtectedFile $it.Path) { continue }
        try { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($it.Path, 'OnlyErrorDialogs', 'SendToRecycleBin'); $ok++; $bytes += $it.Bytes; $gone[$it.Path] = $true } catch { Write-ErrorLog $_ }
    }
    $cp.found = @($cp.found | Where-Object { $_ -and -not $gone.ContainsKey($_.Path) })
    Update-ClipList; Update-Drives
    Show-Toast "Moved $ok $(if ($ok -eq 1) { 'file' } else { 'files' }) ($(Format-Bytes $bytes)) to the Recycle Bin"
}
$ui.BtnClipRecycle.Add_Click({
    try {
        $sel = @($cp.rows | Where-Object { $_.Selected }); if (-not $sel.Count) { return }
        $sum = 0L; foreach ($it in $sel) { $sum += $it.Bytes }
        $cloud = @($sel | Where-Object { $_.Path -match '\\OneDrive( - [^\\]+)?\\' }).Count
        $names = @($sel | Select-Object -First 40 | ForEach-Object { $_.Title }); if ($sel.Count -gt 40) { $names += "and $($sel.Count - 40) more" }
        Show-Confirm -Title $(if ($sel.Count -eq 1) { "Recycle $($sel[0].Title)?" } else { "Recycle $($sel.Count) files?" }) -Lead "These go to the Recycle Bin ($(Format-Bytes $sum)):" -Names $names `
            -Foot 'Changed your mind? You can restore them from the Recycle Bin until you empty it.' -Warn $(if ($cloud) { "$cloud of these are in OneDrive, so they also disappear from your other devices." } else { '' }) -HoldText 'Hold to recycle' -OnConfirm { Invoke-ClipRecycle }
    } catch { Write-ErrorLog $_ }
})
foreach ($n in 0, 30, 180, 365) { $ui["ClAge_$n"].Add_Checked({ try { if ($cp.ran -and -not $cp.job) { Update-ClipList } } catch { Write-ErrorLog $_ } }) }
$ui.BtnClipScan.Add_Click({ try { Start-ClipScan } catch { Write-ErrorLog $_ } })

# ================================================================== light mode (2.9 Lights Out)
function Set-LightMode {
    $script:IsLight = Test-LightWanted
    foreach ($k in @($script:LookColors.Keys)) { $win.Resources["C_$k"] = (New-FixedBrush (Get-LookColor "#$k")).PSObject.BaseObject }
    foreach ($k in 'E62A1220', 'E6141A2B') { $win.Resources["K_$k"] = [Windows.Media.ColorConverter]::ConvertFromString((Get-LookColor "#$k")) }
    foreach ($kv in @{ Muted = '#8A94AA'; Faint = '#566078'; Line = '#1F2840' }.GetEnumerator()) { $win.Resources[$kv.Key] = (New-FixedBrush (Get-LookColor $kv.Value)).PSObject.BaseObject }
    $cb = New-Object Windows.Media.LinearGradientBrush(([Windows.Media.ColorConverter]::ConvertFromString((Get-LookColor '#E6141B2C'))), ([Windows.Media.ColorConverter]::ConvertFromString((Get-LookColor '#E6101626'))), 90); $cb.Freeze()
    $win.Resources['CardBg'] = $cb.PSObject.BaseObject
    foreach ($k in @($brushCache.Keys)) { if (-not $brushCache[$k].IsFrozen) { $brushCache[$k].Color = [Windows.Media.ColorConverter]::ConvertFromString((Get-LookColor $k)) } }
    if ($bgs.glass) { [void][Headroom.Glass]::Set((New-Object Windows.Interop.WindowInteropHelper($win)).Handle, $true, (-not $script:IsLight)) }
}
function Sync-LightMode { if ((Test-LightWanted) -ne $script:IsLight) { Set-LightMode } }   # "Same as Windows" follows along by itself
if ($script:Cfg.lightMode -notin 'light', 'windows') { $script:Cfg.lightMode = 'dark' }
$ui["LiMd_$($script:Cfg.lightMode)"].IsChecked = $true
foreach ($n in 'dark', 'light', 'windows') {
    $ui["LiMd_$n"].Add_Checked({ try { $script:Cfg.lightMode = ([string]$this.Name).Substring(5); Save-Config; Set-LightMode } catch { Write-ErrorLog $_ } })
}
Set-LightMode

# ================================================================== presets (2.9)
$PresetKeys = 'boostGames', 'gamePowerPlan', 'autoOptimizeOnGame', 'optimizeUsesPowerPlan', 'overlayAuto', 'bgMode', 'animSpeed', 'sounds'
$Presets = [ordered]@{
    normal   = @('Normal', 'How Headroom comes out of the box', @{})
    fps      = @('Max FPS', 'Everything for the game: optimizes when a game starts, no animations or background effects', @{ autoOptimizeOnGame = $true; optimizeUsesPowerPlan = $true; bgMode = 'plain'; animSpeed = 'off' })
    laptop   = @('Laptop', 'Saves battery: leaves your power plan alone and keeps the background plain', @{ gamePowerPlan = $false; bgMode = 'plain'; animSpeed = 'snappy' })
    streamer = @('Streamer', 'No overlay or sounds on your stream, and nothing closes by itself', @{ overlayAuto = $false; sounds = 'off'; autoOptimizeOnGame = $false })
}
function Update-PresetList {
    $rows = @(foreach ($k in $Presets.Keys) { New-Item2 @{ Title = $Presets[$k][0]; Sub = $Presets[$k][1]; Key = $k; Flag = $false } })
    foreach ($mp in @($script:Cfg.myPresets | Where-Object { $_ })) { $rows += New-Item2 @{ Title = [string]$mp.name; Sub = 'Your own preset'; Key = "my:$($mp.name)"; Flag = $true } }
    $ui.PresetList.ItemsSource = $rows
}
function Set-Preset([string]$key) {
    $vals = @{}; foreach ($k in $PresetKeys) { $vals[$k] = $ConfigDefaults[$k] }
    if ($key -like 'my:*') {
        $mp = @($script:Cfg.myPresets | Where-Object { $_ -and "my:$($_.name)" -eq $key })[0]; if (-not $mp) { return }
        foreach ($k in $PresetKeys) { if ($null -ne $mp.values.$k -and (Test-BackupValue $mp.values.$k $ConfigDefaults[$k])) { $vals[$k] = $mp.values.$k } }
    } else { foreach ($k in $Presets[$key][2].Keys) { $vals[$k] = $Presets[$key][2][$k] } }
    if ($vals.bgMode -eq 'picture' -and -not (Test-Path $BgPath)) { $vals.bgMode = 'still' }
    foreach ($k in $PresetKeys) { $script:Cfg.$k = $vals[$k] }
    Save-Config
    foreach ($kv in $settingSwitches.GetEnumerator()) { $ui[$kv.Key].IsChecked = [bool]$script:Cfg.($kv.Value) }
    $ui.SetOverlay.IsChecked = [bool]$script:Cfg.overlayAuto
    if ($ui["Snd_$($script:Cfg.sounds)"]) { $ui["Snd_$($script:Cfg.sounds)"].IsChecked = $true }
    Set-Look; Update-LookButtons; Update-BgButtons; Set-Background
    [void](Sync-PowerPlan $script:GameRunning); Update-GameCard
}
$ui.PresetList.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler] {
    param($s, $e)
    try {
        $b = $e.OriginalSource; $it = $b.Tag; if ($it -isnot [Headroom.Item]) { return }
        if ($b.CommandParameter -eq 'remove') {
            $script:Cfg.myPresets = [object[]]@($script:Cfg.myPresets | Where-Object { $_ -and "my:$($_.name)" -ne $it.Key }); Save-Config; Update-PresetList
            Show-Toast "Removed $($it.Title)"
        } else { Set-Preset $it.Key; Show-Toast "Switched to $($it.Title)" $Gly.Check }
    } catch { Write-ErrorLog $_ }
})
function Save-Preset([string]$nm) {
    $nm = $nm.Trim(); if (-not $nm) { Show-Toast 'Type a name for your preset first' $Gly.Info; return }
    $vals = [ordered]@{}; foreach ($k in $PresetKeys) { $vals[$k] = $script:Cfg.$k }
    $script:Cfg.myPresets = [object[]](@($script:Cfg.myPresets | Where-Object { $_ -and $_.name -ne $nm }) + [pscustomobject]@{ name = $nm; values = [pscustomobject]$vals })
    Save-Config; Update-PresetList; $ui.PresetName.Text = ''; Show-Toast "Saved $nm" $Gly.Check
}
$ui.BtnPresetSave.Add_Click({ try { Save-Preset $ui.PresetName.Text } catch { Write-ErrorLog $_ } })
$ui.PresetName.Add_KeyDown({ param($s, $e) try { if ($e.Key -eq 'Return') { Save-Preset $ui.PresetName.Text } } catch { Write-ErrorLog $_ } })
Update-PresetList

# ================================================================== settings backup (2.9)
# Not in the file: the app list (it holds commands Headroom runs) and things that only make sense on this PC.
$BackupSkip = 'myGames', 'autoRestarts', 'reopenedDuringGame', 'migratedFromGameMode', 'removedApps', 'lastUpdateCheck', 'skipVersion', 'lastRestartRemind', 'lastSeenVersion', 'tourDone', 'benchScore', 'benchParts', 'benchDate', 'startMenu'
$BackupKeys = @($ConfigDefaults.Keys | Where-Object { $BackupSkip -notcontains $_ })
function Test-BackupValue($v, $like) {
    if ($like -is [bool]) { return $v -is [bool] }
    if ($like -is [string]) { return $v -is [string] -and $v.Length -le 200 }
    if ($like -is [double] -or $like -is [int]) { return $v -is [int] -or $v -is [long] -or $v -is [double] -or $v -is [decimal] }
    if ($like -is [array]) { return $v -is [array] -and $v.Count -le 500 }
    $false
}
function Export-Settings([string]$file) {
    $out = [ordered]@{ headroomBackup = 1; version = [string]$env:HEADROOM_VERSION }
    foreach ($k in $BackupKeys) { $out[$k] = $script:Cfg.$k }
    [pscustomobject]$out | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $file -Encoding UTF8
}
# Reads a backup and gives back only the settings that look right. Nothing is changed yet.
function Read-Backup([string]$file) {
    if ((Get-Item -LiteralPath $file).Length -gt 2MB) { return $null }
    try { $j = Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json } catch { return $null }
    if (-not $j -or $j.headroomBackup -ne 1) { return $null }
    $good = [ordered]@{}
    foreach ($k in $BackupKeys) {
        if (-not ($j.PSObject.Properties.Name -contains $k)) { continue }
        $v = $j.$k
        if (-not (Test-BackupValue $v $ConfigDefaults[$k])) { continue }
        if ($k -eq 'customThemes') {
            $v = @($v | Where-Object { $_ -and $_.key -is [string] -and $_.name -is [string] -and @($_.colors).Count -eq 3 -and -not @($_.colors | Where-Object { $_ -notmatch '^#[0-9A-Fa-f]{6}$' }).Count } | Select-Object -First $MaxCustomThemes)
        }
        $good[$k] = if ($ConfigDefaults[$k] -is [array]) { , [object[]]@($v) } else { $v }
    }
    if (-not $good.Count) { return $null }
    $good
}
function Import-Settings($good) {
    Copy-Item -LiteralPath $ConfigPath "$ConfigPath.before-backup" -Force   # so a wrong file can be undone
    foreach ($k in $good.Keys) { $script:Cfg.$k = $good[$k] }
    Save-Config
}
function Restart-Headroom {
    if ($env:HEADROOM_SNAPSHOT) { return }
    if ($env:HEADROOM_EXE) { Start-Process -FilePath $env:HEADROOM_EXE -ArgumentList '--updated'; Exit-Headroom } else { Show-Toast 'Close and open Headroom to finish' $Gly.Info }
}
$ui.BtnBackupSave.Add_Click({
    try {
        $dlg = New-Object Microsoft.Win32.SaveFileDialog; $dlg.Title = 'Save your settings'; $dlg.FileName = "Headroom settings $((Get-Date).ToString('yyyy-MM-dd')).json"; $dlg.Filter = 'Headroom settings|*.json'
        if ($dlg.ShowDialog($win)) { Export-Settings $dlg.FileName; Show-Toast 'Settings saved' $Gly.Check }
    } catch { Write-ErrorLog $_; Show-Toast "Couldn't save the file there" $Gly.Warn }
})
$bak = @{ found = $null }
$ui.BtnBackupLoad.Add_Click({
    try {
        $dlg = New-Object Microsoft.Win32.OpenFileDialog; $dlg.Title = 'Load settings'; $dlg.Filter = 'Headroom settings|*.json'
        if (-not $dlg.ShowDialog($win)) { return }
        $bak.found = Read-Backup $dlg.FileName
        if (-not $bak.found) { Show-Toast "That isn't a Headroom settings file" $Gly.Warn; return }
        Show-Confirm -Title 'Load these settings?' -Lead 'Your settings now get replaced by the ones in this file:' -Names @([IO.Path]::GetFileName($dlg.FileName)) -Foot 'Headroom restarts to finish.' -Warn '' -HoldText 'Hold to load' -OnConfirm { Import-Settings $bak.found; Restart-Headroom }
    } catch { Write-ErrorLog $_ }
})

# ================================================================== language (3.0 Hello World)
$lng = @{ now = $(if ([Headroom.Lang]::On) { [string]$script:Cfg.language } else { 'en' }) }
$ui["Lang_$($lng.now)"].IsChecked = $true
foreach ($n in 'en', 'es', 'pt', 'fr', 'de') {
    $ui["Lang_$n"].Add_Checked({
        try {
            $script:Cfg.language = ([string]$this.Name).Substring(5); Save-Config
            $ui.BtnLangRestart.Visibility = if ($script:Cfg.language -ne $lng.now) { 'Visible' } else { 'Collapsed' }
        } catch { Write-ErrorLog $_ }
    })
}
$ui.BtnLangRestart.Add_Click({ try { Restart-Headroom } catch { Write-ErrorLog $_ } })


# ================================================================== game time (3.2)
# One line per game per day in play-days.json. Counted in small steps, so a crash or power cut only loses a few minutes.
$PlayDaysPath = Join-Path $Here 'play-days.json'
$gt = @{ days = $null; path = ''; name = ''; tick = $null; secs = 0.0; run = 0.0; next = 0.0; ended = [datetime]::MinValue; closed = 0; range = 7; pick = $null; breakWin = $null }
function Format-Play([int]$min) { if ($min -ge 60) { $pm = $min % 60; if ($pm) { "$([math]::Floor($min / 60)) h $pm min" } else { "$([math]::Floor($min / 60)) h" } } else { "$min min" } }
function Get-PlayDays {
    if ($null -eq $gt.days) {
        $gt.days = New-Object System.Collections.ArrayList
        if (Test-Path -LiteralPath $PlayDaysPath) {
            try { foreach ($d in (Get-Content -LiteralPath $PlayDaysPath -Raw -Encoding UTF8 | ConvertFrom-Json)) { if ($d -and [string]$d.date -match '^\d{4}-\d\d-\d\d$') { [void]$gt.days.Add($d) } } }
            catch { Write-ErrorLog $_; Copy-Item -LiteralPath $PlayDaysPath "$PlayDaysPath.old" -Force }
        }
    }
    , $gt.days
}
function Save-PlayDays {
    $from = (Get-Date).AddDays(-400).ToString('yyyy-MM-dd')
    $keep = @((Get-PlayDays) | Where-Object { [string]$_.date -ge $from })
    ConvertTo-Json -InputObject $keep -Depth 3 | Set-Content -LiteralPath "$PlayDaysPath.new" -Encoding UTF8
    Move-Item -LiteralPath "$PlayDaysPath.new" $PlayDaysPath -Force
}
function Add-PlayTime([string]$path, [string]$name, [int]$min, [datetime]$day) {
    if ($min -le 0 -or -not $path) { return }
    $key = $day.ToString('yyyy-MM-dd'); $hit = $null
    foreach ($d in (Get-PlayDays)) { if ($d.date -eq $key -and $d.path -eq $path) { $hit = $d; break } }
    if ($hit) { $hit.min = [int]$hit.min + $min } else { [void](Get-PlayDays).Add([pscustomobject]@{ date = $key; game = $name; path = $path; min = $min }) }
    Save-PlayDays
    $h = Read-History; $rec = $h.$path
    if ($rec) { $rec.last = (Get-Date).ToString('o'); $rec.minutes = [int]$rec.minutes + $min; Save-History $h }
}
function Save-PlaySoFar([bool]$last) {
    $min = if ($last) { [int][math]::Round($gt.secs / 60) } else { [int][math]::Floor($gt.secs / 60) }
    if ($min -gt 0) { $gt.secs = [math]::Max(0, $gt.secs - 60 * $min); Add-PlayTime $gt.path $gt.name $min $gt.tick }
}
function Step-PlayTime([datetime]$now) {
    if (-not $gt.path) { return }
    $sec = ($now - $gt.tick).TotalSeconds
    if ($now.Date -ne $gt.tick.Date) { Save-PlaySoFar $false }
    $gt.tick = $now
    if ($sec -lt 0 -or $sec -gt 180) { return }   # the PC was asleep: that's not playing
    $gt.secs += $sec; $gt.run += $sec
    if ($gt.secs -ge 300) { Save-PlaySoFar $false }
    $every = 60 * [int]$script:Cfg.breakEvery
    if ($every -gt 0 -and $gt.run -ge $gt.next) { $gt.next = $gt.run + $every; Show-Break ([int][math]::Round($gt.run / 60)) }
}
function Start-PlayTime([string]$path, [string]$name) {
    $now = Get-Date
    if (($now - $gt.ended).TotalMinutes -gt 10) { $gt.run = 0.0; $gt.next = 60.0 * [int]$script:Cfg.breakEvery }   # a quick switch between games is still one session
    $gt.path = $path; $gt.name = $name; $gt.tick = $now; $gt.secs = 0.0; $gt.start = $gt.run
    $playTimer.Start()
}
function Stop-PlayTime {
    if (-not $gt.path) { return }
    $playTimer.Stop(); Step-PlayTime (Get-Date)
    $gt.closed = [int][math]::Round(($gt.run - $gt.start) / 60)
    Save-PlaySoFar $true
    $gt.path = ''; $gt.ended = Get-Date
    if ($ui.TimeCard.Visibility -eq 'Visible') { Update-GameTime }
}
$playTimer = New-Object Windows.Threading.DispatcherTimer
$playTimer.Interval = [TimeSpan]::FromSeconds(30)
$playTimer.Add_Tick({ try { Step-PlayTime (Get-Date) } catch { Write-ErrorLog $_ } })

# --- the Game time view on the Games tab
function Get-PlayTitle($d) {
    $p = [string]$d.path
    foreach ($it in $gm.all) { if ($it.Own -and $it.Key -eq "`"$p`"") { return [string]$it.Title } }
    foreach ($it in $gm.all) { if (-not $it.Own -and $it.Path -and $p.StartsWith($it.Path.ToLower().TrimEnd('\') + '\')) { return [string]$it.Title } }
    if ($d.game) { [string]$d.game } else { [IO.Path]::GetFileNameWithoutExtension($p) }
}
function Update-GameTime {
    $today = (Get-Date).Date; $cnt = [int]$gt.range
    $byDay = @{}; $byGame = @{}
    $from = $today.AddDays(1 - $cnt).ToString('yyyy-MM-dd')
    foreach ($d in (Get-PlayDays)) {
        $byDay[$d.date] = [int]$byDay[$d.date] + [int]$d.min
        if ($d.date -ge $from) { $nm = Get-PlayTitle $d; $byGame[$nm] = [int]$byGame[$nm] + [int]$d.min }
    }
    $sum = 0; $prev = 0; $top = 1
    for ($i = 0; $i -lt $cnt; $i++) {
        $v = [int]$byDay[$today.AddDays(-$i).ToString('yyyy-MM-dd')]; $sum += $v; if ($v -gt $top) { $top = $v }
        $prev += [int]$byDay[$today.AddDays(-$i - $cnt).ToString('yyyy-MM-dd')]
    }
    $row = 0; $i = if ($byDay[$today.ToString('yyyy-MM-dd')]) { 0 } else { 1 }
    while ($byDay[$today.AddDays(-$i).ToString('yyyy-MM-dd')]) { $row++; $i++ }
    $ui.TimeToday.Text = Format-Play ([int]$byDay[$today.ToString('yyyy-MM-dd')])
    $ui.TimeSum.Text = Format-Play $sum; $ui.TimeSumCap.Text = "last $cnt days"
    $ui.TimeStreak.Text = "$row"; $ui.TimeStreakCap.Text = if ($row -eq 1) { 'day in a row' } else { 'days in a row' }
    $ui.TimeCompare.Text = if (-not $prev) { '' } elseif ($sum -gt $prev) { "$(Format-Play ($sum - $prev)) more than the $cnt days before" } elseif ($sum -lt $prev) { "$(Format-Play ($prev - $sum)) less than the $cnt days before" } else { "Same as the $cnt days before" }

    $cul = [Globalization.CultureInfo]::GetCultureInfo($(if ([Headroom.Lang]::On) { $lng.now } else { 'en-US' }))
    $ui.TimeBars.Children.Clear(); $ui.TimeBars.Columns = $cnt
    for ($i = $cnt - 1; $i -ge 0; $i--) {
        $day = $today.AddDays(-$i); $v = [int]$byDay[$day.ToString('yyyy-MM-dd')]
        $cell = New-Object Windows.Controls.StackPanel; $cell.VerticalAlignment = 'Bottom'; $cell.Background = [Windows.Media.Brushes]::Transparent
        $cell.ToolTip = "$($day.ToString('ddd d MMM', $cul)): $(Format-Play $v)"
        $bar = New-Object Windows.Controls.Border
        $bar.Height = if ($v) { [math]::Max(5, 104 * $v / $top) } else { 3 }
        $bar.CornerRadius = New-Object Windows.CornerRadius($(if ($v) { 4 } else { 1.5 })); $gap = if ($cnt -gt 7) { 2 } else { 10 }; $bar.Margin = New-Object Windows.Thickness($gap, 0, $gap, 0)
        $bar.MaxWidth = 64; if ($v) { $bar.SetResourceReference([Windows.Controls.Border]::BackgroundProperty, 'Accent') } else { $bar.Background = New-Brush '#1F2840' }
        $lab = New-Object Windows.Controls.TextBlock; $lab.FontSize = 11; $lab.HorizontalAlignment = 'Center'; $lab.Margin = New-Object Windows.Thickness(0, 6, 0, 0)
        $lab.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty, 'Muted')
        $lab.Text = if ($cnt -le 7) { $day.ToString('ddd', $cul) } elseif ($i % 5 -eq 0) { "$($day.Day)" } else { ' ' }
        [void]$cell.Children.Add($bar); [void]$cell.Children.Add($lab); [void]$ui.TimeBars.Children.Add($cell)
    }
    $rows = @($byGame.GetEnumerator() | Sort-Object @{ Expression = 'Value'; Descending = $true }, Name | Select-Object -First 12)
    $big = if ($rows.Count) { [math]::Max(1, $rows[0].Value) } else { 1 }
    $ui.TimeList.ItemsSource = @($rows | ForEach-Object { New-Item2 @{ Title = $_.Name; Extra = (Format-Play $_.Value); Number = [math]::Max(5, [math]::Round(260 * $_.Value / $big)) } })
    $any = (Get-PlayDays).Count -gt 0
    $ui.TimeEmpty.Visibility = if ($rows.Count) { 'Collapsed' } else { 'Visible' }
    $ui.TimeEmpty.Text = if ($any) { "Nothing played in the last $cnt days." } else { 'Nothing here yet. Play something while Headroom is running and it shows up here.' }
    $ui.BtnTimeClear.Visibility = if ($any) { 'Visible' } else { 'Collapsed' }
}
function Show-GamesView([bool]$time) {
    $ui.LibCard.Visibility = if ($time) { 'Collapsed' } else { 'Visible' }; $ui.TimeCard.Visibility = if ($time) { 'Visible' } else { 'Collapsed' }
    if ($time) { if ($gt.path) { Save-PlaySoFar $false }; Update-GameTime }
}
$ui.ViewLib.Add_Checked({ try { Show-GamesView $false } catch { Write-ErrorLog $_ } })
$ui.ViewTime.Add_Checked({ try { Show-GamesView $true } catch { Write-ErrorLog $_ } })
$ui.NavGames.Add_Checked({ try { if ($ui.ViewTime.IsChecked) { Show-GamesView $true } } catch { Write-ErrorLog $_ } })
$ui.Time_7.Add_Checked({ try { $gt.range = 7; Update-GameTime } catch { Write-ErrorLog $_ } })
$ui.Time_30.Add_Checked({ try { $gt.range = 30; Update-GameTime } catch { Write-ErrorLog $_ } })
function Clear-PlayDays { $gt.days = New-Object System.Collections.ArrayList; Save-PlayDays; Update-GameTime }
$ui.BtnTimeClear.Add_Click({
    try { Show-Confirm -Title 'Clear your game time?' -Lead 'This forgets how long you played each day:' -Names @('Game time') -Foot 'Your games and their last-played dates stay.' -Warn "You can't undo this." -HoldText 'Hold to clear' -OnConfirm { Clear-PlayDays } } catch { Write-ErrorLog $_ }
})

# --- break reminder: a small message on top of the game (Windows hides normal notifications while you play)
$BreakXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent" Topmost="True" ShowInTaskbar="False" ShowActivated="False"
        SizeToContent="WidthAndHeight" ResizeMode="NoResize" Focusable="False" FontFamily="Segoe UI Variable Text, Segoe UI" FontSize="14">
  <Border CornerRadius="14" Background="#EE0A0E18" BorderBrush="#40FFFFFF" BorderThickness="1" Padding="22,14">
    <StackPanel>
      <TextBlock x:Name="BreakTitle" Foreground="White" FontSize="16" FontWeight="SemiBold" HorizontalAlignment="Center"/>
      <TextBlock x:Name="BreakText" Foreground="#B9C3DA" Margin="0,3,0,0" HorizontalAlignment="Center"/>
    </StackPanel>
  </Border>
</Window>
'@
$breakTimer = New-Object Windows.Threading.DispatcherTimer
$breakTimer.Interval = [TimeSpan]::FromSeconds(12)
$breakTimer.Add_Tick({ try { $breakTimer.Stop(); if ($gt.breakWin) { $gt.breakWin.Close(); $gt.breakWin = $null } } catch { Write-ErrorLog $_ } })
function Show-Break([int]$min) {
    if ($gt.breakWin) { $gt.breakWin.Close() }
    $w = [Windows.Markup.XamlReader]::Parse($BreakXaml); $gt.breakWin = $w
    $w.FindName('BreakTitle').Text = [Headroom.Lang]::T("You've been playing for $(Format-Play $min)")
    $w.FindName('BreakText').Text = [Headroom.Lang]::T('Good time for a quick break. Stretch, get some water.')
    $w.Add_SourceInitialized({ param($s, $e) [Headroom.Overlay]::MakeClickThrough((New-Object Windows.Interop.WindowInteropHelper($s)).Handle) })
    $w.WindowStartupLocation = 'Manual'; $w.Left = -9000; $w.Top = 0; $w.Show()
    if (-not $env:HEADROOM_SNAPSHOT) { $wa = [Windows.SystemParameters]::WorkArea; $w.Left = $wa.Left + ($wa.Width - $w.ActualWidth) / 2; $w.Top = $wa.Top + 70 }
    $breakTimer.Stop(); $breakTimer.Start()
    Invoke-Chime 'restore'
}
if ([int]$script:Cfg.breakEvery -notin 0, 60, 120, 180) { $script:Cfg.breakEvery = 0 }
$ui["Brk_$([int]$script:Cfg.breakEvery)"].IsChecked = $true
foreach ($n in 0, 60, 120, 180) {
    $ui["Brk_$n"].Add_Checked({ try { $script:Cfg.breakEvery = [int]([string]$this.Name).Substring(4); $gt.next = $gt.run + 60.0 * $script:Cfg.breakEvery; Save-Config } catch { Write-ErrorLog $_ } })
}
$ui.BtnBreakTest.Add_Click({ try { Show-Break $(if ([int]$script:Cfg.breakEvery) { [int]$script:Cfg.breakEvery } else { 60 }) } catch { Write-ErrorLog $_ } })

# --- pick a game for me
function Select-RandomGame {
    $hid = @($script:Cfg.hiddenGames); $can = @($gm.all | Where-Object { $_.Key -and $hid -notcontains [string]$_.Real })
    if ($can.Count -gt 1 -and $gt.pick) { $can = @($can | Where-Object { $_.Title -ne $gt.pick.Title }) }
    if (-not $can.Count) { Show-Toast $(if ($gm.job) { 'Still looking for your games. Try again in a second' } else { 'No games to pick from' }) $Gly.Info; return }
    $it = $can | Get-Random; $gt.pick = $it
    $ui.PickTitle.Text = $it.Title; $ui.PickSub.Text = $it.Sub; $ui.PickImage.Source = $it.Image
    $ui.PickGlyph.Visibility = if ($it.Image) { 'Collapsed' } else { 'Visible' }
    $ui.PickOverlay.Visibility = 'Visible'
}
$ui.BtnGamePick.Add_Click({ try { Select-RandomGame } catch { Write-ErrorLog $_ } })
$ui.BtnPickAgain.Add_Click({ try { Select-RandomGame } catch { Write-ErrorLog $_ } })
$ui.BtnPickClose.Add_Click({ $ui.PickOverlay.Visibility = 'Collapsed' })
$ui.BtnPickPlay.Add_Click({ try { $ui.PickOverlay.Visibility = 'Collapsed'; Start-GameItem $gt.pick } catch { Write-ErrorLog $_ } })

# ================================================================== favorites, your own games, names and covers (3.3 Top Shelf)
$CoverDir = Join-Path $Here 'covers'
$shf = @{ item = $null; cover = ''; own = $null; want = '' }   # own = a game being added, want = a favorite to start once the list is ready
function Get-CoverPath([string]$real) {
    $md = [Security.Cryptography.MD5]::Create()
    try { Join-Path $CoverDir ((-join ($md.ComputeHash([Text.Encoding]::UTF8.GetBytes($real.ToLower())) | ForEach-Object { $_.ToString('x2') })) + '.jpg') } finally { $md.Dispose() }
}
function Read-Cover([string]$file) {
    if (-not $file) { return $null }
    try {
        $bmp = New-Object Windows.Media.Imaging.BitmapImage; $bmp.BeginInit(); $bmp.CreateOptions = 'IgnoreImageCache'; $bmp.CacheOption = 'OnLoad'; $bmp.DecodePixelWidth = 344
        $bmp.UriSource = New-Object Uri($file); $bmp.EndInit(); $bmp.Freeze(); $bmp
    } catch { $null }
}
function Get-GameLabel([string]$real) { foreach ($gn in @($script:Cfg.gameNames)) { if ($gn -and $gn.name -eq $real -and $gn.label) { return [string]$gn.label } }; $real }
# Your name, your cover and the star, on top of what the scan found
function Set-ShelfLook($it) {
    $it.Title = Get-GameLabel $it.Real
    $cv = Get-CoverPath $it.Real
    $pic = $null; if (Test-Path -LiteralPath $cv) { $pic = Read-Cover $cv }
    $it.Image = if ($pic) { $pic } else { Read-Cover $it.Cover }
    $it.Selected = @($script:Cfg.favGames) -contains $it.Real
}
function New-OwnItem($g) {
    $file = [string]$g.exe; $here2 = Test-Path -LiteralPath $file
    $rec = (Read-History).($file.ToLower()); $last = $null; if ($rec -and $rec.last) { try { $last = [datetime]$rec.last } catch {} }
    $it = New-Item2 @{ Title = [string]$g.title; Real = [string]$g.title; Own = $true; Badge = 'Added by you'; Bytes = -1; Path = (Split-Path $file -Parent); Key = "`"$file`""; Group = ''; Flag = $true; Number = 0 }
    $it.Sub = if (-not $here2) { "Can't find the file" } elseif ($last) { ("Played " + (Format-Ago $last).ToLower()) -replace '^Played just now$', 'Playing now' } else { 'Not played yet' }
    $it.Brush = if (-not $here2) { $C.Rose } elseif ($last) { $C.Teal } else { $C.Faint }
    $it.Extra = if ($rec -and [int]$rec.minutes -gt 0) { "$(Format-Play ([int]$rec.minutes)) played" } else { [IO.Path]::GetFileName($file) }
    $it.Data = $last
    $it
}
function Get-OwnItems { foreach ($g in @($script:Cfg.myGames)) { if ($g -and $g.exe -and $g.title) { New-OwnItem $g } } }
function Get-GameStart($it) {
    if (-not $it.Key.StartsWith('"')) { return @{ FilePath = $it.Key } }
    $parts = Split-Command $it.Key; $how = @{ FilePath = $parts[0] }
    if ($parts[1]) { $how.ArgumentList = $parts[1] }
    if ($it.Own) { $how.WorkingDirectory = Split-Path $parts[0] -Parent }   # many games look for their files where they start
    $how
}

function Set-Favorite([string]$real, [bool]$on) {
    $left = @($script:Cfg.favGames | Where-Object { $_ -and $_ -ne $real }); if ($on) { $left += $real }
    $script:Cfg.favGames = [object[]]$left; Save-Config
    foreach ($it in $gm.all) { if ($it.Real -eq $real) { $it.Selected = $on } }
    Update-GameView
}
function Start-Favorite([string]$real) {
    $hit = @($gm.all | Where-Object { $_.Real -eq $real })[0]
    if ($hit) { Start-GameItem $hit; return }
    if ($gm.all.Count -and -not $gm.job) { Show-Toast "Couldn't find $(Get-GameLabel $real). Is it still installed?" $Gly.Info; return }
    $shf.want = $real; Start-GamesScan
}
function Complete-Shelf { if ($shf.want) { $nm = $shf.want; $shf.want = ''; if ($gm.all.Count) { Start-Favorite $nm } } }
# Your favorites at the top of the tray menu
function Update-TrayFavorites($menu) {
    foreach ($mi in @($menu.Items | Where-Object { $_.Name -like 'fav*' })) { $menu.Items.Remove($mi); $mi.Dispose() }
    $at = 0
    foreach ($real in @($script:Cfg.favGames | Where-Object { $_ } | Select-Object -First 8)) {
        $mi = New-Object System.Windows.Forms.ToolStripMenuItem([Headroom.Lang]::T("Play $(Get-GameLabel $real)").Replace('&', '&&'))
        $mi.Name = "fav$at"; $mi.Tag = [string]$real
        $mi.Add_Click({ try { Start-Favorite ([string]$this.Tag) } catch { Write-ErrorLog $_ } })
        $menu.Items.Insert($at, $mi); $at++
    }
    if ($at) { $sepr = New-Object System.Windows.Forms.ToolStripSeparator; $sepr.Name = 'favline'; $menu.Items.Insert($at, $sepr) }
}

# --- the "change this game" window, also used when adding one
function Update-ShelfCover {
    $real = if ($shf.own) { '' } else { $shf.item.Real }
    $pic = switch ($shf.cover) { '' { if ($shf.item) { $shf.item.Image } } 'none' { Read-Cover $shf.item.Cover } default { Read-Cover $shf.cover } }
    $ui.ShelfImage.Source = $pic; $ui.ShelfGlyph.Visibility = if ($pic) { 'Collapsed' } else { 'Visible' }
    $has = ($shf.cover -and $shf.cover -ne 'none') -or (-not $shf.cover -and $real -and (Test-Path -LiteralPath (Get-CoverPath $real)))
    $ui.BtnShelfNoCover.Visibility = if ($has) { 'Visible' } else { 'Collapsed' }
}
function Open-Shelf($it, $own) {
    $shf.item = $it; $shf.own = $own; $shf.cover = ''
    $ui.ShelfTitle.Text = if ($own) { 'Add this game' } else { $it.Title }
    $ui.ShelfSub.Text = if ($own) { [string]$own.exe } elseif ($it.Title -ne $it.Real) { "Really called $($it.Real). Leave the name empty to go back to that." } else { 'Give it a name you like, or pick your own cover.' }
    $ui.ShelfName.Text = if ($own) { [string]$own.title } else { $it.Title }
    $ui.BtnShelfRemove.Visibility = if ($it -and $it.Own) { 'Visible' } else { 'Collapsed' }
    $ui.BtnShelfSave.Content = if ($own) { 'Add' } else { 'Save' }
    Update-ShelfCover
    $ui.ShelfOverlay.Visibility = 'Visible'; [void]$ui.ShelfName.Focus(); $ui.ShelfName.SelectAll()
}
function Find-OwnProblem([string]$file) {
    foreach ($g in @($script:Cfg.myGames)) { if ($g -and $g.exe -eq $file) { return "$(Get-GameLabel ([string]$g.title)) is already on your Games tab" } }
    foreach ($it in $gm.all) { if (-not $it.Own -and $it.Path -and $file.StartsWith($it.Path.TrimEnd('\') + '\', 'OrdinalIgnoreCase')) { return "$($it.Title) is already on your Games tab" } }
    ''
}
function Get-ExeTitle([string]$file) {
    $nm = ''; try { $vi = [Diagnostics.FileVersionInfo]::GetVersionInfo($file); $nm = if ($vi.ProductName) { $vi.ProductName } else { $vi.FileDescription } } catch {}
    $nm = ([string]$nm -replace '[\x00-\x1F]', '').Trim()
    if (-not $nm -or $nm.Length -gt 60) { $nm = [IO.Path]::GetFileNameWithoutExtension($file) }
    $nm
}
function Save-Shelf {
    $label = ($ui.ShelfName.Text -replace '[\x00-\x1F]', '').Trim()
    if ($shf.own) {
        $file = [string]$shf.own.exe
        if (-not $label) { $label = [string]$shf.own.title }
        $real = $label; $k = 2; while (@($gm.all | Where-Object { $_.Real -eq $real }).Count -or @($script:Cfg.myGames | Where-Object { $_ -and $_.title -eq $real }).Count) { $real = "$label $k"; $k++ }
        # so Headroom spots it when it runs, wherever it's installed
        $exeName = [IO.Path]::GetFileNameWithoutExtension($file)
        $fresh = @($games | Where-Object { $_ -eq $exeName }).Count -eq 0
        if ($fresh) { $games.Add($exeName); Save-Games }
        $script:Cfg.myGames = [object[]](@($script:Cfg.myGames | Where-Object { $_ }) + [pscustomobject]@{ title = $real; exe = $file; listed = $fresh })
        $label = $real
    } else {
        $real = $shf.item.Real
        $left = @($script:Cfg.gameNames | Where-Object { $_ -and $_.name -ne $real })
        if ($label -and $label -ne $real) { $left += [pscustomobject]@{ name = $real; label = $label } } else { $label = $real }
        $script:Cfg.gameNames = [object[]]$left
    }
    $cv = Get-CoverPath $real
    if ($shf.cover -eq 'none') { if (Test-Path -LiteralPath $cv) { Remove-Item -LiteralPath $cv -Force } }
    elseif ($shf.cover) { [void][IO.Directory]::CreateDirectory($CoverDir); Import-Picture $shf.cover $cv 900 }
    Save-Config
    if ($shf.own) { $it = New-OwnItem ([pscustomobject]@{ title = $real; exe = $file }); $gm.all = @($gm.all) + $it } else { $it = $shf.item }
    Set-ShelfLook $it
    $ui.ShelfOverlay.Visibility = 'Collapsed'; $ui.GamesLoading.Visibility = if ($gm.job) { 'Visible' } else { 'Collapsed' }
    Update-GameView
    Show-Toast $(if ($shf.own) { "Added $label to your games" } else { "Saved $label" }) $Gly.Check
}
# Only takes it off the list. The game itself stays on the PC.
function Remove-OwnGame($it) {
    $real = $it.Real; $file = (Split-Command $it.Key)[0]
    $listed = [bool]@($script:Cfg.myGames | Where-Object { $_ -and $_.title -eq $real })[0].listed
    $script:Cfg.myGames = [object[]]@($script:Cfg.myGames | Where-Object { $_ -and $_.title -ne $real })
    foreach ($k in 'favGames', 'hiddenGames') { $script:Cfg.$k = [object[]]@($script:Cfg.$k | Where-Object { $_ -and $_ -ne $real }) }
    $script:Cfg.gameNames = [object[]]@($script:Cfg.gameNames | Where-Object { $_ -and $_.name -ne $real })
    $cv = Get-CoverPath $real; if (Test-Path -LiteralPath $cv) { Remove-Item -LiteralPath $cv -Force }
    Save-Config
    if ($listed) { [void]$games.Remove([IO.Path]::GetFileNameWithoutExtension($file)); Save-Games }
    $gm.all = @($gm.all | Where-Object { -not ($_.Own -and $_.Real -eq $real) })
    $ui.ShelfOverlay.Visibility = 'Collapsed'; Update-HiddenGames; Update-GameView
    Show-Toast "Took $($it.Title) off your Games tab. The game is still on your PC" $Gly.Check
}
$ui.BtnGameAdd.Add_Click({
    try {
        $dlg = New-Object Microsoft.Win32.OpenFileDialog; $dlg.Filter = 'Programs (*.exe)|*.exe'; $dlg.Title = 'Pick your game'
        if (-not $dlg.ShowDialog($win)) { return }
        $why = Find-OwnProblem $dlg.FileName; if ($why) { Show-Toast $why $Gly.Info; return }
        Open-Shelf $null ([pscustomobject]@{ title = (Get-ExeTitle $dlg.FileName); exe = $dlg.FileName })
    } catch { Write-ErrorLog $_ }
})
$ui.BtnShelfCover.Add_Click({
    try {
        $dlg = New-Object Microsoft.Win32.OpenFileDialog; $dlg.Title = 'Pick a picture'; $dlg.Filter = 'Pictures|*.jpg;*.jpeg;*.png;*.bmp;*.gif;*.tif;*.tiff'
        if (-not $dlg.ShowDialog($win)) { return }
        if (-not (Read-Cover $dlg.FileName)) { Show-Toast "Couldn't open that picture" $Gly.Warn; return }
        $shf.cover = $dlg.FileName; Update-ShelfCover
    } catch { Write-ErrorLog $_ }
})
$ui.BtnShelfNoCover.Add_Click({ try { $shf.cover = if ($shf.own) { '' } else { 'none' }; Update-ShelfCover } catch { Write-ErrorLog $_ } })
$ui.BtnShelfSave.Add_Click({ try { Save-Shelf } catch { Write-ErrorLog $_; Show-Toast "Couldn't save that" $Gly.Warn } })
$ui.BtnShelfRemove.Add_Click({ try { Remove-OwnGame $shf.item } catch { Write-ErrorLog $_ } })
$ui.BtnShelfCancel.Add_Click({ $ui.ShelfOverlay.Visibility = 'Collapsed' })
$ui.ShelfName.Add_KeyDown({ param($s, $e) try { if ($e.Key -eq 'Return') { Save-Shelf } elseif ($e.Key -eq 'Escape') { $ui.ShelfOverlay.Visibility = 'Collapsed' } } catch { Write-ErrorLog $_ } })
# ================================================================== snapshot steps for these features (test only)
function Write-SnapLine([string]$text) { Add-Content (Join-Path $env:HEADROOM_SNAPSHOT 'more.txt') $text }
function Step-MoreSnap([int]$n) {
    switch ($n) {
        123 {
            $ui.NavApps.IsChecked = $true; Update-AppList
            $rowA = @($lists.suggest)[0]; Open-AppEdit $rowA; $ui.AppEditName.Text = 'My cloud thing'; $ui.AppEditNewGroup.Text = 'Sync'; Add-NewGroup
        }
        124 {
            Save-Snap '26-appedit'; $script:SnapApp = $apv.row.Name; Save-AppEdit
            Open-AppEdit @($lists.suggest)[1]; $ui.AppEditNewGroup.Text = 'sync'; Save-AppEdit
            Update-AppList; Set-AppGroupFilter 'Sync'; Set-GroupSelected $false
            Write-SnapLine "groups=$(@($script:Cfg.appGroups | ForEach-Object { "$($_.name):$(@($_.apps).Count)" }) -join ' ') title=$(Get-AppTitle $script:SnapApp) selectedInGroup=$(@(@($lists.suggest) | Where-Object { (Get-AppGroup $_.Name) -and $_.Selected }).Count) hero=$($ui.HeroSub.Text)"
        }
        125 { Save-Snap '26-group'; Set-AppGroupFilter ''; $ui.AppSearch.Text = 'my cloud' }
        126 {
            Save-Snap '26-search'; Write-SnapLine "search shows $($ui.CountSafe.Text) of $($lists.suggest.Count)"; $ui.AppSearch.Text = 'zzzz' }
        127 {
            if (-not $script:SnapApp) { $ui.NavApps.IsChecked = $true; Update-AppList; $script:SnapApp = @($lists.suggest)[0].Name }
            Save-Snap '26-nomatch'; $ui.AppSearch.Text = ''; $ui.ApSo_name.IsChecked = $true
            $names = @([Windows.Data.CollectionViewSource]::GetDefaultView($lists.suggest) | ForEach-Object { $_.Title }); Write-SnapLine "sorted=$(($names -join '|') -eq (@($names | Sort-Object) -join '|')) sort=$($script:Cfg.appSort)"
            Open-AppEdit (@($lists.suggest | Where-Object { $_.Name -eq $script:SnapApp })[0]); $ui.AppEditName.Text = ''; $apv.pick = ''; Save-AppEdit
            Write-SnapLine "after undo: names=$(@($script:Cfg.appNames).Count) groups=$(@($script:Cfg.appGroups | ForEach-Object { @($_.apps).Count }) -join ',')"
            $script:SnapWait = 0; $ui.NavGames.IsChecked = $true
        }
        128 {
            if ($gm.job -and $script:SnapWait++ -lt 60) { $script:SnapStep-- }
            else { $gi = @($gm.all | Where-Object { $_.Path })[0]; $script:SnapGame = $gi; Open-GameRules $gi.Title $gi.Path ''; $ui.Gr_boost_off.IsChecked = $true; $ui.Gr_optimize_on.IsChecked = $true; $onNow = @($lists.suggest | ForEach-Object { $_.Name }); @($ui.RulesKeepList.ItemsSource | Where-Object { $onNow -contains $_.Key })[0].Selected = $true }
        }
        129 {
            Save-Snap '26-rules'; $ui.RulesScroll.ScrollToEnd() }
        130 {
            Save-Snap '26-rules2'; Save-GameRules $false
            $gp = Find-GameProfile ($script:SnapGame.Path + '\bin\game.exe') 'game'; $none = Find-GameProfile ($script:SnapGame.Path + '2\game.exe') 'game'
            Write-SnapLine "profile found=$($gp.title -eq $script:SnapGame.Title) similarFolder=$([bool]$none) boost=$(Test-GameRule 'boost' $gp) power=$(Test-GameRule 'power' $gp) optimize=$(Test-GameRule 'optimize' $gp) keep=$(@($gp.keep) -join ',')"
            $back = (Get-Content $ConfigPath -Raw | ConvertFrom-Json).gameProfiles; Write-SnapLine "saved profiles=$(@($back).Count) keepIsList=$($back[0].keep -is [array])"
            $script:GameProfile = $gp; Update-AppList; Set-ProfileSelection; Write-SnapLine "kept app selected=$(@($lists.suggest | Where-Object { @($gp.keep) -contains $_.Name } | ForEach-Object { $_.Selected }) -join ',')"; $script:GameProfile = $null
            $ui.NavSettings.IsChecked = $true; $win.UpdateLayout(); $ui.ProfilesCard.BringIntoView()
        }
        131 { Save-Snap '26-profiles'; Open-GameRules $script:SnapGame.Title $script:SnapGame.Path ''; Save-GameRules $true; Write-SnapLine "removed: profiles=$(@($script:Cfg.gameProfiles).Count)" }
        140 {
            $script:SnapOv = { param($nm) $ow = $script:OverlayWin; $ow.UpdateLayout(); $rt = New-Object Windows.Media.Imaging.RenderTargetBitmap([int]$ow.ActualWidth, [int]$ow.ActualHeight, 96, 96, [Windows.Media.PixelFormats]::Pbgra32); $rt.Render($ow.Content); $en = New-Object Windows.Media.Imaging.PngBitmapEncoder; $en.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($rt)); $fs = [IO.File]::Create((Join-Path $env:HEADROOM_SNAPSHOT "$nm.png")); $en.Save($fs); $fs.Close() }
            Show-Overlay $true; $ui.NavSettings.IsChecked = $true; $win.UpdateLayout(); $ui.OverlayCard.BringIntoView()
        }
        141 {
            Save-Snap '27-designer'; & $script:SnapOv '27-ov-default'
            $script:Cfg.ovHidden = @('vram'); Move-OverlayItem 'gpu' -1; Move-OverlayItem 'gpu' -1; Save-OverlayDesign; $ui.OvLay_column.IsChecked = $true; $ui.OvSiz_large.IsChecked = $true; $ui.OvBck_faint.IsChecked = $true
        }
        142 {
            & $script:SnapOv '27-ov-column'; Write-SnapLine "ov order=$(@(Get-OverlayOrder) -join ',') shown=$(@($ov.vals.Keys) -join ',') layout=$($script:Cfg.ovLayout) size=$($script:Cfg.ovSize)"
            Set-OverlayMoving $true; $script:OverlayWin.Left = -5000; $script:OverlayWin.Top = 300; $wa0 = [Windows.SystemParameters]::WorkArea
            $script:OverlayWin.Left = $wa0.Left + 200 - $script:OverlayWin.ActualWidth / 2; Save-OverlaySpot; Set-OverlayMoving $false
            Write-SnapLine "spot x=$($script:Cfg.ovX) y=$($script:Cfg.ovY) corners=$(@('OvTL','OvTR','OvBL','OvBR' | Where-Object { $ui[$_].IsChecked }).Count)"
            $ui.OvLay_row.IsChecked = $true; $ui.OvBck_none.IsChecked = $true
        }
        143 {
            & $script:SnapOv '27-ov-none'; Reset-OverlayDesign; $ui.OvTR.IsChecked = $true; Save-Config
            Write-SnapLine "reset: x=$($script:Cfg.ovX) hidden=$(@($script:Cfg.ovHidden) -join ',')"; Show-Overlay $false
            foreach ($sy in $false, $true) { $wv = [Headroom.Chime]::Make([double[]]$Chimes.optimize, 95, $sy, 0.35); $pl = New-Object System.Media.SoundPlayer((New-Object IO.MemoryStream(, $wv))); $pl.Load(); $pk = 0; for ($i = 44; $i -lt $wv.Length - 1; $i += 2) { $pk = [math]::Max($pk, [math]::Abs([int][BitConverter]::ToInt16($wv, $i))) }; Write-SnapLine "sound arcade=$sy bytes=$($wv.Length) peak=$pk" }
            $ui.SoundsCard.BringIntoView()
        }
        144 {
            Save-Snap '27-sounds'
            # a pretend Discord on a private pipe checks what Headroom sends
            $script:SnapPipe = Start-Worker { param($o)
                $sv = New-Object IO.Pipes.NamedPipeServerStream('headroom-test-pipe', 'InOut', 1); $sv.WaitForConnection()
                foreach ($i in 1..2) {
                    $hd = New-Object byte[] 8; [void]$sv.Read($hd, 0, 8); $len = [BitConverter]::ToInt32($hd, 4); $bd = New-Object byte[] $len; [void]$sv.Read($bd, 0, $len)
                    "op$([BitConverter]::ToInt32($hd, 0)) $([Text.Encoding]::UTF8.GetString($bd))"
                    $an = [Text.Encoding]::UTF8.GetBytes('{}'); $sv.Write([byte[]]([BitConverter]::GetBytes(1) + [BitConverter]::GetBytes($an.Length) + $an), 0, 8 + $an.Length)
                }
                $sv.Dispose() } $null
            $script:SnapDisc = New-Object Headroom.DiscordStatus('123456789012345678', 'headroom-test-pipe'); $script:SnapDisc.Set('Playing Test "Game" \ 1', '2.4 GB of memory freed', 1700000000)
            $script:SnapWait = 0; $ui.NavHealth.IsChecked = $true
        }
        145 {
            if ((-not $script:SnapPipe.Handle.IsCompleted -or $hl.job -or -not $healthCol.Count) -and $script:SnapWait++ -lt 25) { $script:SnapStep--; return $true }
            if ($script:SnapPipe.Handle.IsCompleted) { foreach ($ln in $script:SnapPipe.PS.EndInvoke($script:SnapPipe.Handle)) { Write-SnapLine "discord $ln" } } else { Write-SnapLine 'discord: NO CONNECTION' }
            $script:SnapDisc.Close(); Stop-Worker $script:SnapPipe
            $first = @($healthCol)[0]; $script:SnapScore = $ui.HealthScore.Text; $nBefore = $healthCol.Count
            Set-CheckHidden (Get-CheckId $first.Key $first.Title) $first.Title $true
            Write-SnapLine "health: $($first.Title) before=$script:SnapScore/$nBefore after=$($ui.HealthScore.Text)/$($healthCol.Count)"
            $win.UpdateLayout(); $ui.HiddenChecksBox.BringIntoView()
        }
        146 { Save-Snap '27-health'; $hc = $script:Cfg.hiddenChecks[0]; Set-CheckHidden $hc.id $hc.title $false; Write-SnapLine "health back: $($ui.HealthScore.Text)/$($healthCol.Count) hidden=$(@($script:Cfg.hiddenChecks).Count)" }
        150 {
            # made-up screenshots in the test folder. The test only looks and selects: it never confirms, so nothing is recycled
            $script:SnapClips = Join-Path $env:HEADROOM_SNAPSHOT 'clips'; [void](New-Item -ItemType Directory -Force $script:SnapClips)
            $bmpT = New-Object System.Drawing.Bitmap(800, 450); $grT = [System.Drawing.Graphics]::FromImage($bmpT); $grT.Clear([System.Drawing.Color]::SteelBlue); $grT.FillEllipse([System.Drawing.Brushes]::Orange, 250, 80, 300, 300); $grT.Dispose()
            foreach ($i in 1..300) { $fp = Join-Path $script:SnapClips "shot$i.png"; if ($i -eq 1) { $bmpT.Save($fp) } else { Copy-Item (Join-Path $script:SnapClips 'shot1.png') $fp }; (Get-Item $fp).LastWriteTime = (Get-Date).AddDays(-3 * $i) }
            Set-Content (Join-Path $script:SnapClips 'clip1.mp4') 'x'; Set-Content (Join-Path $script:SnapClips 'notes.txt') 'x'
            $ui.NavCleanup.IsChecked = $true; $ui.TabClips.IsChecked = $true; $script:SnapWait = 0
        }
        151 { if ($cp.job -and $script:SnapWait++ -lt 20) { $script:SnapStep--; return $true }; Write-SnapLine "clips found=$($cp.rows.Count) (want 301) groups=$(@($ui.ClipList.ItemsSource).Count)" }
        152 {
            Save-Snap '28-clips'; $ui.ClAge_365.IsChecked = $true; Write-SnapLine "older than a year=$($cp.rows.Count)"; Set-ClipsSelected @($cp.rows | Select-Object -First 2) $true
            Write-SnapLine "selected='$($ui.ClipTotal.Text)' names=$(@($cp.rows | Where-Object { $_.Selected } | ForEach-Object { $_.Title }) -join ',')"
            Invoke-ButtonClick $ui.BtnClipRecycle
        }
        153 {
            Save-Snap '28-confirm'; $ui.DangerOverlay.Visibility = 'Collapsed'; $dz.onConfirm = $null
            Write-SnapLine "files still there=$(@(Get-ChildItem $script:SnapClips).Count) (want 302)"
            Import-Background (Join-Path $script:SnapClips 'shot5.png'); $script:Cfg.bgMode = 'picture'; Update-BgButtons; Set-Background; $ui.NavSettings.IsChecked = $true; $win.UpdateLayout(); $ui.BgHead.BringIntoView()
        }
        154 { Save-Snap '28-picture'; $ui.BgMd_plain.IsChecked = $true; $ui.NavApps.IsChecked = $true }
        155 { Save-Snap '28-plain'; $gr0 = $script:GameRunning; $script:GameRunning = $false; $ui.BgMd_moving.IsChecked = $true; $script:SnapMv = $bgs.moving; $script:GameRunning = $gr0 }
        156 { Save-Snap '28-moving'; Sync-Glow; Write-SnapLine "moved while no game=$script:SnapMv, now (game running=$script:GameRunning)=$($bgs.moving)"; $ui.BgMd_glass.IsChecked = $true }
        157 {
            Save-Snap '28-glass'; Write-SnapLine "glass=$($bgs.glass) moving=$($bgs.moving)"
            $ui.BgMd_still.IsChecked = $true; Write-SnapLine "back: glass=$($bgs.glass) mode=$($bgs.mode) rootBg=$($ui.Root.Background)"
        }
        158 { Save-Snap '28-still' }
        160 { $ui.LiMd_light.IsChecked = $true; $ui.NavApps.IsChecked = $true; Write-SnapLine "light=$script:IsLight colours=$($script:LookColors.Count)" }
        161 { Save-Snap '29-apps'; $ui.NavGames.IsChecked = $true; $script:SnapWait = 0 }
        162 { if (-not $ui.GamesPage.IsLoaded -or $script:SnapWait++ -lt 6) { $script:SnapStep--; return $true }; Save-Snap '29-games'; $ui.NavCleanup.IsChecked = $true; $ui.TabJunk.IsChecked = $true }
        163 { Save-Snap '29-cleanup'; $ui.NavHealth.IsChecked = $true; $script:SnapWait = 0 }
        164 { if (($hl.job -or -not $healthCol.Count) -and $script:SnapWait++ -lt 25) { $script:SnapStep--; return $true }; Save-Snap '29-health'; $ui.NavDanger.IsChecked = $true }
        165 { Save-Snap '29-danger'; $ui.NavSettings.IsChecked = $true; $win.UpdateLayout(); $ui.LightHead.BringIntoView() }
        166 { Save-Snap '29-look'; $ui.PresetsCard.BringIntoView(); Open-GameRules 'Test game' '' 'testgame' }
        167 { Save-Snap '29-rules'; $ui.RulesOverlay.Visibility = 'Collapsed'; Show-Share }
        168 {
            Save-Snap '29-share'; $ui.ShareOverlay.Visibility = 'Collapsed'
            Show-Confirm -Title 'Recycle 2 files?' -Lead 'These go to the Recycle Bin:' -Names @('one.png', 'two.png') -Foot 'You can restore them.' -Warn 'Example warning' -HoldText 'Hold to recycle' -OnConfirm {}
        }
        169 {
            Save-Snap '29-confirm'; $ui.DangerOverlay.Visibility = 'Collapsed'
            Save-Preset 'Mine'; Set-Preset 'fps'; Write-SnapLine "fps: auto=$($script:Cfg.autoOptimizeOnGame) bg=$($script:Cfg.bgMode) anim=$($script:Cfg.animSpeed) switch=$($ui.SetAutoOptimize.IsChecked)"
            Set-Preset 'laptop'; Write-SnapLine "laptop: power=$($script:Cfg.gamePowerPlan) auto=$($script:Cfg.autoOptimizeOnGame)"
            Set-Preset 'my:Mine'; Write-SnapLine "mine: power=$($script:Cfg.gamePowerPlan) bg=$($script:Cfg.bgMode) anim=$($script:Cfg.animSpeed) presets=$(@($ui.PresetList.ItemsSource).Count)"
            $ui.PresetsCard.BringIntoView()
        }
        170 {
            Save-Snap '29-presets'
            $bf = Join-Path $env:HEADROOM_SNAPSHOT 'backup.json'; Export-Settings $bf
            $j9 = Get-Content $bf -Raw | ConvertFrom-Json; Write-SnapLine "backup has app commands=$($j9.PSObject.Properties.Name -contains 'apps')"
            $j9.nickname = 'Tester'; $j9.boostGames = 'no'; $j9 | Add-Member apps @(@{ name = 'x'; launch = 'calc.exe' }); $j9.customThemes = @(@{ key = 'bad'; name = 'Bad'; colors = @('red', 'x', 'y') }, @{ key = 'ok1'; name = 'Good'; colors = @('#111111', '#222222', '#333333') })
            $j9 | ConvertTo-Json -Depth 8 | Set-Content $bf -Encoding UTF8
            $nApps = @($script:Cfg.apps).Count; $gd = Read-Backup $bf; Import-Settings $gd
            Write-SnapLine "import: nick=$($script:Cfg.nickname) boost=$($script:Cfg.boostGames) themes=$(@($script:Cfg.customThemes).Count):$(@($script:Cfg.customThemes)[0].name) apps same=$(@($script:Cfg.apps).Count -eq $nApps)"
            Set-Content $bf '{"hello":1}'; Write-SnapLine "not a backup -> $($null -eq (Read-Backup $bf))"; Set-Content $bf 'garbage{'; Write-SnapLine "garbage -> $($null -eq (Read-Backup $bf))"
            Read-Config; Write-SnapLine "reload ok: games=$(@($script:Cfg.games).Count) tabs=$(@($script:Cfg.tabOrder).Count)"
            $ui.LiMd_dark.IsChecked = $true; $ui.NavApps.IsChecked = $true
        }
        171 { Save-Snap '29-dark' }
        180 { $script:SnapWait = 0; $ui.NavApps.IsChecked = $true; Write-SnapLine "language=$($lng.now) on=$([Headroom.Lang]::On)" }
        181 { if ($script:SnapWait++ -lt 6) { $script:SnapStep--; return $true }; Save-Snap '30-apps'; $ui.NavSettings.IsChecked = $true }
        182 { Save-Snap '30-settings'; $win.UpdateLayout(); $ui.OverlayCard.BringIntoView(); $ui.NavHealth.IsChecked = $true; $script:SnapWait = 0 }
        183 { if (($hl.job -or -not $healthCol.Count) -and $script:SnapWait++ -lt 25) { $script:SnapStep--; return $true }; Save-Snap '30-health'; $ui.NavCleanup.IsChecked = $true; $ui.TabJunk.IsChecked = $true; $script:SnapWait = 0 }
        184 { if ($script:SnapWait++ -lt 5) { $script:SnapStep--; return $true }; Save-Snap '30-cleanup'; $ui.NavSettings.IsChecked = $true; $win.UpdateLayout(); $ui.LangCard.BringIntoView(); $ui.Lang_en.IsChecked = $true; Open-GameRules 'Test game' '' 'testgame' }
        185 { Save-Snap '30-rules'; $ui.RulesOverlay.Visibility = 'Collapsed' }
        186 { Save-Snap '30-lang' ; Start-Tour; Move-Tour 5 }
        187 { Save-Snap '31-tour'; $ui.TourOverlay.Visibility = 'Collapsed'; $ui.NavDanger.IsChecked = $true; $script:SnapWait = 0 }
        188 { if ($script:SnapWait++ -lt 8) { $script:SnapStep--; return $true }; Save-Snap '31-danger'; $ui.NavSettings.IsChecked = $true; $win.UpdateLayout(); $ui.RulesList.BringIntoView() }
        189 { Save-Snap '31-apprules'; if ([Headroom.Lang]::On) { Set-Content (Join-Path $env:HEADROOM_SNAPSHOT 'missed.txt') @([Headroom.Lang]::Missed) -Encoding UTF8 } }
        190 {
            $ui.NavGames.IsChecked = $true; $script:SnapWait = 0; $gt.days = New-Object System.Collections.ArrayList; $ui.ViewTime.IsChecked = $true
        }
        191 {
            if (($gm.job -or -not $gm.all.Count) -and $script:SnapWait++ -lt 60) { $script:SnapStep--; return $true }
            Save-Snap '32-empty'
            $gi = @($gm.all | Where-Object { $_.Path })[0]; $pa = $gi.Path.ToLower() + '\bin\game.exe'; $t0 = (Get-Date).Date
            foreach ($i in 0, 1, 2, 4, 6, 9, 15, 24) { Add-PlayTime $pa 'Wrong name' (35 + 20 * $i) $t0.AddDays(-$i); Add-PlayTime 'c:\other\thing.exe' 'Other thing' (12 + $i) $t0.AddDays(-$i) }
            Add-PlayTime $pa 'Wrong name' 5 $t0
            Update-GameTime
            Write-SnapLine "time today=$($ui.TimeToday.Text) (want 52 min) week=$($ui.TimeSum.Text) (want 8 h 33 min) streak=$($ui.TimeStreak.Text) (want 3) compare=$($ui.TimeCompare.Text) (want 4 h 37 min more) first=$($ui.TimeList.ItemsSource[0].Title -eq $gi.Title)"
        }
        192 { Save-Snap '32-week'; $ui.Time_30.IsChecked = $true }
        193 {
            Save-Snap '32-month'; Write-SnapLine "month=$($ui.TimeSum.Text) (want 27 h 42 min)"
            $gt.days = $null; Write-SnapLine "reload days=$((Get-PlayDays).Count) (want 16)"
            # a pretend session: 7 minutes, asleep for an hour, then 2 more minutes, with a crash check after 5
            Start-PlayTime 'c:\pretend\p.exe' 'Pretend'; $playTimer.Stop(); $t1 = (Get-Date).Date.AddHours(12); $gt.tick = $t1
            1..14 | ForEach-Object { Step-PlayTime $t1.AddSeconds(30 * $_) }
            $mid = @(Get-Content $PlayDaysPath -Raw | ConvertFrom-Json | ForEach-Object { $_ } | Where-Object { $_.game -eq 'Pretend' })[0].min
            $t2 = $t1.AddMinutes(67); Step-PlayTime $t2; 1..4 | ForEach-Object { Step-PlayTime $t2.AddSeconds(30 * $_) }
            $gt.tick = Get-Date; Stop-PlayTime
            $all = @(Get-Content $PlayDaysPath -Raw | ConvertFrom-Json | ForEach-Object { $_ } | Where-Object { $_.game -eq 'Pretend' })
            Write-SnapLine "session saved mid=$mid (want 5) end=$(($all | Measure-Object min -Sum).Sum) (want 9) closed=$($gt.closed) (want 9)"
            # over midnight: 3 minutes before, 2 after
            $gt.ended = [datetime]::MinValue; Start-PlayTime 'c:\pretend\m.exe' 'Midnight'; $playTimer.Stop(); $t3 = (Get-Date).Date.AddDays(-1).AddHours(23).AddMinutes(57); $gt.tick = $t3
            1..10 | ForEach-Object { Step-PlayTime $t3.AddSeconds(30 * $_) }; Save-PlaySoFar $true; $gt.path = ''
            Write-SnapLine "midnight: $(@((Get-PlayDays) | Where-Object { $_.game -eq 'Midnight' } | ForEach-Object { "$($_.min)" }) -join '+') (want 2+3 or 3+2)"
            # breaks: every hour, 125 minutes
            $script:SnapBreaks = 0; $ui.Brk_60.IsChecked = $true; $gt.ended = [datetime]::MinValue; Start-PlayTime 'c:\pretend\b.exe' 'Breaks'; $playTimer.Stop(); $t4 = (Get-Date).Date.AddHours(8); $gt.tick = $t4
            $seen = @(); $lastW = $null; 1..125 | ForEach-Object { Step-PlayTime $t4.AddMinutes($_); if ($gt.breakWin -and $gt.breakWin -ne $lastW) { $lastW = $gt.breakWin; $seen += "$($_)" } }
            Write-SnapLine "breaks at minutes $($seen -join ',') (want 60,120) text=$($gt.breakWin.FindName('BreakTitle').Text)"; $gt.path = ''
            $bw = $gt.breakWin; $bw.UpdateLayout(); $rt = New-Object Windows.Media.Imaging.RenderTargetBitmap([int]$bw.ActualWidth, [int]$bw.ActualHeight, 96, 96, [Windows.Media.PixelFormats]::Pbgra32); $rt.Render($bw.Content); $en = New-Object Windows.Media.Imaging.PngBitmapEncoder; $en.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($rt)); $fs = [IO.File]::Create((Join-Path $env:HEADROOM_SNAPSHOT '32-break.png')); $en.Save($fs); $fs.Close(); $bw.Close(); $gt.breakWin = $null; $breakTimer.Stop()
            $ui.ViewLib.IsChecked = $true; Select-RandomGame; $p1 = $gt.pick.Title; Select-RandomGame; Write-SnapLine "pick changes=$($p1 -ne $gt.pick.Title)"
        }
        194 { Save-Snap '32-pick'; $ui.PickOverlay.Visibility = 'Collapsed' }
        195 { Save-Snap '32-library'; Clear-PlayDays; Write-SnapLine "cleared: $((Get-PlayDays).Count) file=$((Get-Content $PlayDaysPath -Raw).Trim())"; $gt.days = $null; Write-SnapLine "after reload: $((Get-PlayDays).Count)"; $ui.NavSettings.IsChecked = $true; $win.UpdateLayout(); $ui.BreakCard.BringIntoView() }
        196 { Save-Snap '32-breakcard'; if ([Headroom.Lang]::On) { Set-Content (Join-Path $env:HEADROOM_SNAPSHOT 'missed.txt') @([Headroom.Lang]::Missed) -Encoding UTF8 } }
        200 { $ui.NavGames.IsChecked = $true; $script:SnapWait = 0 }
        201 {
            if (($gm.job -or -not $gm.all.Count) -and $script:SnapWait++ -lt 60) { $script:SnapStep--; return $true }
            $gi = @($gm.all | Where-Object { $_.Image })[0]; $script:SnapGame = $gi; $script:SnapN = $gm.all.Count; $script:SnapReal = $gi.Real
            Set-Favorite $gi.Real $true; $g2 = @($gm.all | Where-Object { $_.Image -and $_.Real -ne $gi.Real })[0]; $script:SnapG2 = $g2.Real; Set-Favorite $g2.Real $true
            Write-SnapLine "fav: groups=$(@($gameCol | ForEach-Object { "$($_.Title):$(@($_.Data).Count)" }) -join ' | ') all=$($gm.all.Count) shown=$((@($gameCol | ForEach-Object { @($_.Data).Count }) | Measure-Object -Sum).Sum)"
            Open-Shelf $gi $null; $ui.ShelfName.Text = 'My best game'
            $px = Join-Path $env:HEADROOM_SNAPSHOT 'pic.png'; $bm = New-Object System.Drawing.Bitmap(600, 900); $gg = [System.Drawing.Graphics]::FromImage($bm); $gg.Clear([System.Drawing.Color]::OrangeRed); $gg.FillEllipse([System.Drawing.Brushes]::Gold, 100, 250, 400, 400); $bm.Save($px); $gg.Dispose(); $bm.Dispose()
            $shf.cover = $px; Update-ShelfCover
        }
        202 { Save-Snap '33-edit'; Save-Shelf; Write-SnapLine "renamed=$($script:SnapGame.Title) real kept=$($script:SnapGame.Real -eq $script:SnapReal) cover file=$(Test-Path (Get-CoverPath $script:SnapReal)) saved=$(@((Get-Content $ConfigPath -Raw | ConvertFrom-Json).gameNames)[0].label)" }
        203 {
            Save-Snap '33-favs'
            $ownDir = Join-Path $env:HEADROOM_SNAPSHOT 'My Games & Co'; [void][IO.Directory]::CreateDirectory($ownDir); $script:SnapExe = Join-Path $ownDir 'cool game.exe'; Copy-Item "$env:WINDIR\System32\whoami.exe" $script:SnapExe
            Write-SnapLine "problem new='$(Find-OwnProblem $script:SnapExe)' inside='$(Find-OwnProblem (@($gm.all | Where-Object { $_.Path })[1].Path + '\x\y.exe'))' title=$(Get-ExeTitle $script:SnapExe)"
            Open-Shelf $null ([pscustomobject]@{ title = 'Cool Game'; exe = $script:SnapExe })
        }
        204 {
            Save-Snap '33-add'; Save-Shelf
            $own = @($gm.all | Where-Object { $_.Own })[0]; $how = Get-GameStart $own
            Write-SnapLine "own: count=$($gm.all.Count - $script:SnapN) (want 1) detected=$(@($script:Cfg.games) -contains 'cool game') again='$(Find-OwnProblem $script:SnapExe)' start=$([IO.Path]::GetFileName($how.FilePath)) dir ok=$($how.WorkingDirectory -eq (Split-Path $script:SnapExe)) args=$($how.ContainsKey('ArgumentList'))"
            $steam = @($gm.all | Where-Object { $_.Key -like 'steam*' })[0]; if ($steam) { Write-SnapLine "steam start=$((Get-GameStart $steam).FilePath -like 'steam:*')" }
            Add-PlayTime $script:SnapExe.ToLower() 'whoami' 30 (Get-Date); Write-SnapLine "play title=$(Get-PlayTitle ([pscustomobject]@{ path = $script:SnapExe.ToLower(); game = 'whoami' })) (want Cool Game)"
            Set-Favorite 'Cool Game' $true
            $tm = New-Object System.Windows.Forms.ContextMenuStrip; [void]$tm.Items.Add('Quit'); Update-TrayFavorites $tm; Update-TrayFavorites $tm; Write-SnapLine "tray=$(@($tm.Items | ForEach-Object { if ($_.Text) { $_.Text } else { '--' } }) -join ' | ')"; $tm.Dispose()
            Set-GameHidden $script:SnapReal $true; Write-SnapLine "hide renamed: shown=$((@($gameCol | ForEach-Object { @($_.Data).Count }) | Measure-Object -Sum).Sum) (want $($gm.all.Count - 1))"; Set-GameHidden $script:SnapReal $false
            Write-SnapLine "backup leaves out own games=$($BackupKeys -notcontains 'myGames')"
            $gm.all = @(); Start-GamesScan; $script:SnapWait = 0
        }
        205 {
            if ($gm.job -and $script:SnapWait++ -lt 60) { $script:SnapStep--; return $true }
            Save-Snap '33-rescan'; $gi = @($gm.all | Where-Object { $_.Real -eq $script:SnapReal })[0]
            Write-SnapLine "after rescan: title=$($gi.Title) fav=$($gi.Selected) own=$(@($gm.all | Where-Object { $_.Own }).Count) total=$($gm.all.Count) (want $($script:SnapN + 1)) first=$($gameCol[0].Title):$(@($gameCol[0].Data).Count)"
            Open-Shelf (@($gm.all | Where-Object { $_.Own })[0]) $null
        }
        206 {
            Save-Snap '33-own'; Remove-OwnGame $shf.item
            Write-SnapLine "removed: own=$(@($script:Cfg.myGames).Count) detected=$(@($script:Cfg.games) -contains 'cool game') file still there=$(Test-Path -LiteralPath $script:SnapExe) favs=$(@($script:Cfg.favGames).Count) (want 2)"
            $gi = @($gm.all | Where-Object { $_.Real -eq $script:SnapReal })[0]; Open-Shelf $gi $null; $ui.ShelfName.Text = ''; $shf.cover = 'none'; Save-Shelf
            Write-SnapLine "undone: title back=$($gi.Title -eq $gi.Real) cover gone=$(-not (Test-Path (Get-CoverPath $gi.Real))) image back=$([bool]$gi.Image) names=$(@($script:Cfg.gameNames).Count)"
            # a game you had already listed in Settings yourself stays listed
            $games.Add('cool game'); Save-Games; Open-Shelf $null ([pscustomobject]@{ title = 'Cool Game'; exe = $script:SnapExe }); Save-Shelf; Remove-OwnGame (@($gm.all | Where-Object { $_.Own })[0]); Write-SnapLine "own listing kept=$(@($script:Cfg.games) -contains 'cool game')"
            Set-Favorite $script:SnapReal $false; Set-Favorite $script:SnapG2 $false; Write-SnapLine "no favs: first=$($gameCol[0].Title)"
            Start-Favorite 'Not a real game'
        }
        207 { Save-Snap '33-notfound'; if ([Headroom.Lang]::On) { Set-Content (Join-Path $env:HEADROOM_SNAPSHOT 'missed.txt') @([Headroom.Lang]::Missed) -Encoding UTF8 } }
        default { return $false }
    }
    $true
}
