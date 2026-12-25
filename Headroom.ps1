<#
  Headroom - frees up memory and CPU, and boosts games automatically.

  Window (default):   Headroom.exe, or  powershell -STA -File Headroom.ps1
  Start in the tray:  -Tray
  Command line:       -Optimize   close the "safe to close" apps (and your "always close" ones)
                      -Restore    reopen what Optimize closed, quietly in the background
                      -Scan       print what's running and how Headroom sorts it

  No admin rights needed. Settings live in headroom-config.json next to this script.
#>
[CmdletBinding()]
param([switch]$Tray, [switch]$Optimize, [switch]$Restore, [switch]$Scan)

$ErrorActionPreference = 'Stop'
$Here         = Split-Path -Parent $MyInvocation.MyCommand.Path
$ConfigPath   = Join-Path $Here 'headroom-config.json'
$StatePath    = Join-Path $Here 'headroom-state.json'
$ErrorLog     = Join-Path $Here 'headroom-errors.log'
$HighPerfGuid = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
$Threads      = [Environment]::ProcessorCount
$MySession    = (Get-Process -Id $PID).SessionId

Add-Type -Path (Join-Path $Here 'Native.cs') -ReferencedAssemblies PresentationCore, PresentationFramework, WindowsBase, System.Xaml, System.Core

$GameDirPattern = '\\steamapps\\common\\|\\Epic Games\\(?!Launcher\\)|\\Riot Games\\(?!Riot Client\\)|\\XboxGames\\|\\GOG Games\\|\\GOG Galaxy\\Games\\|\\EA Games\\|\\Ubisoft Game Launcher\\games\\'
$NotGames       = '^(unitycrashhandler(32|64)|crashreportclient|easyanticheat.*|beservice|start_protected_game|vc_redist.*|dxsetup|ue4prereqsetup.*|steam|steamwebhelper|epicgameslauncher|riotclientservices)$'

$script:PathCache  = @{}
$script:CpuDenied  = @{}
$script:CpuPrev    = $null
$script:CpuNow     = @{}
$script:RunEntries = $null

function Write-ErrorLog($err) {
    try { Add-Content -Path $ErrorLog -Value ("[{0}] {1}`r`n{2}" -f (Get-Date -Format s), $err, $(if ($err.InvocationInfo) { $err.InvocationInfo.PositionMessage } else { '' })) } catch {}
}

# ================================================================== config & state

$ConfigDefaults = [ordered]@{
    games = @(); autoDetectGames = $true; boostGames = $true; gamePowerPlan = $true
    autoOptimizeOnGame = $false; optimizeUsesPowerPlan = $false; closeToTray = $true
    alwaysKeep = @(); alwaysClose = @(); reopenedDuringGame = @(); autoRestarts = @(); migratedFromGameMode = $false
    removedApps = @(); accent = 'aurora'; overlayAuto = $true; overlayCorner = 'TR'
    autoUpdate = $true; lastUpdateCheck = ''; skipVersion = ''
    restartReminder = $true; lastRestartRemind = ''; lastSeenVersion = ''; tourDone = $false
    nickname = ''; showTips = $true; benchScore = 0; benchParts = ''; benchDate = ''
    customThemes = @(); corners = 'normal'; textSize = 'normal'; font = 'clean'; animSpeed = 'normal'; gaugeStyle = 'ring'
    tabOrder = @('apps', 'games', 'cleanup', 'health', 'settings', 'danger'); hiddenTabs = @(); startPage = 'apps'
    gameCardSize = 'normal'; hiddenGames = @(); startMenu = $true
    gameProfiles = @(); appNames = @(); appGroups = @(); appSort = 'ram'
    ovOrder = @('cpu', 'ram', 'gpu', 'vram', 'played', 'clock'); ovHidden = @('played'); ovLayout = 'row'; ovSize = 'normal'; ovBack = 'dark'; ovX = -1.0; ovY = -1.0
    sounds = 'off'; discordStatus = $false; hiddenChecks = @()
    bgMode = 'still'; bgDim = 'medium'
    lightMode = 'dark'; myPresets = @()
    language = 'en'; breakEvery = 0
    favGames = @(); myGames = @(); gameNames = @()
}

# ================================================================== danger zone (bloatware)
# Both jobs run in their own runspace so the window stays responsive.

# Finds which listed apps are really installed on THIS PC, plus each one's logo file.
$BloatScanScript = {
    param($listPath)
    $defs = (Get-Content $listPath -Raw | ConvertFrom-Json).apps
    $pkgs = @(Get-AppxPackage -ErrorAction SilentlyContinue | Where-Object { -not $_.IsFramework -and -not $_.NonRemovable -and $_.SignatureKind -ne 'System' })
    $seen = @{}
    foreach ($d in $defs) {
        foreach ($p in $pkgs) {
            if ($p.Name -notlike $d.id -or $seen[$p.PackageFullName]) { continue }
            $seen[$p.PackageFullName] = $true
            $logo = $null
            try {
                $man = [xml](Get-Content (Join-Path $p.InstallLocation 'AppxManifest.xml') -Raw)
                $rel = $man.Package.Properties.Logo
                if ($rel) {
                    $dir = Join-Path $p.InstallLocation (Split-Path $rel)
                    $base = [IO.Path]::GetFileNameWithoutExtension($rel)
                    $files = @(Get-ChildItem $dir -Filter "$base*.png" -ErrorAction SilentlyContinue)
                    $pick = $files | Where-Object { $_.Name -match 'targetsize-(32|48)(_altform-unplated)?\.png$' } | Select-Object -First 1
                    if (-not $pick) { $pick = $files | Where-Object { $_.Name -match 'scale-(100|200)\.png$' } | Select-Object -First 1 }
                    if (-not $pick) { $pick = $files | Select-Object -First 1 }
                    if ($pick) { $logo = $pick.FullName }
                }
            } catch {}
            [pscustomobject]@{ Name = $d.name; About = $d.about; Risk = $d.risk; Package = $p.PackageFullName; Family = $p.PackageFamilyName; Logo = $logo }
        }
    }
}

# Uninstalls packages for the current Windows account, one at a time, reporting progress.
$BloatRemoveScript = {
    param($sync)
    foreach ($item in $sync.items) {
        $sync.current = $item.Name
        $ok = $true; $msg = ''
        try {
            if ($sync.dryRun) { Start-Sleep -Milliseconds 500 }
            else { Remove-AppxPackage -Package $item.Package -ErrorAction Stop }
        } catch { $ok = $false; $msg = $_.Exception.Message }
        [void]$sync.results.Add([pscustomobject]@{ Name = $item.Name; Family = $item.Family; Ok = $ok; Error = $msg })
        $sync.done++
    }
    $sync.finished = $true
}

function Start-Worker([scriptblock]$sb, $arg) {
    $iss = [initialsessionstate]::CreateDefault()
    $iss.ExecutionPolicy = 'Bypass'
    $rs = [runspacefactory]::CreateRunspace($iss); $rs.Open()
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    [void]$ps.AddScript($sb.ToString()).AddArgument($arg)
    @{ PS = $ps; Handle = $ps.BeginInvoke() }
}

function Stop-Worker($w) {
    if (-not $w) { return }
    try { $w.PS.Runspace.Dispose(); $w.PS.Dispose() } catch {}
}

function Read-Config {
    $c = Get-Content $ConfigPath -Raw | ConvertFrom-Json
    $script:CfgKeysBefore = @($c.PSObject.Properties.Name)
    foreach ($k in $ConfigDefaults.Keys) { if (-not ($c.PSObject.Properties.Name -contains $k)) { $c | Add-Member -NotePropertyName $k -NotePropertyValue $ConfigDefaults[$k] } }
    $script:Cfg = $c
}

function Save-Config {
    $c = $script:Cfg
    foreach ($k in 'games', 'alwaysKeep', 'alwaysClose', 'reopenedDuringGame', 'autoRestarts') { $c.$k = [object[]]@($c.$k | Where-Object { $_ } | Sort-Object -Unique) }
    $c | ConvertTo-Json -Depth 6 | Set-Content -Path $ConfigPath -Encoding UTF8
}

# ================================================================== look (2.4 Fresh Paint)
# Corner sizes and text sizes in Headroom.xaml become named resources, so Settings > Look can change them live.
$LookCorners = [ordered]@{ square = 0.0; slight = 0.5; normal = 1.0; round = 1.6 }
$LookText    = [ordered]@{ small = 0.92; normal = 1.0; large = 1.1; larger = 1.2 }
$LookAnim    = [ordered]@{ off = 0.0; calm = 1.6; normal = 1.0; snappy = 0.55 }
$LookFonts   = [ordered]@{
    clean  = @('Segoe UI Variable Text, Segoe UI', 'Segoe UI Variable Display, Segoe UI')
    sporty = @('Bahnschrift, Segoe UI', 'Bahnschrift SemiBold, Bahnschrift, Segoe UI')
    techy  = @('Cascadia Mono, Consolas, Segoe UI', 'Cascadia Mono, Consolas, Segoe UI')
    comic  = @('Comic Sans MS, Segoe UI', 'Comic Sans MS, Segoe UI')
}
$script:LookCR = [ordered]@{}; $script:LookFS = [ordered]@{}
function Get-AnimFactor { $f = $LookAnim[[string]$script:Cfg.animSpeed]; if ($null -eq $f) { 1.0 } else { [double]$f } }
# Light mode (2.9): every dark colour in the window, and what it turns into. Colours that aren't listed stay the same.
$LightMap = @{
    '090D17' = 'EDF0F7'; 'C0101626' = 'E6FFFFFF'; 'E6141B2C' = 'F2FFFFFF'; 'E6101626' = 'F2FAFBFE'; '141B2C' = 'FFFFFF'; '141B2B' = 'E3E8F2'
    '121A2B' = 'F1F4FA'; '121A2C' = 'EEF2FA'; '111827' = 'F6F8FC'; '0E1424' = 'F1F4FA'; '0E1422' = 'F6F8FC'; '161E30' = 'FFFFFF'; '161E31' = 'EEF2FA'; '12223040' = '141A2236'
    '1B2440' = 'E4E9F5'; '18203A' = 'E9EDF7'; '1A2236' = 'DDE3EF'; '1A2234' = 'CFD6E4'; '222C46' = 'E4E9F5'; '1F2942' = 'EEF2FA'
    '232D46' = 'D3DAE8'; '2A3552' = 'C6CFE0'; '33405E' = 'BAC4D8'; '3A4870' = '94A2C0'; '3A4560' = '94A2C0'; '1F2840' = 'DDE3EF'
    'F2F5FA' = '0F1626'; 'E8ECF4' = '1A2236'; 'C9D1E2' = '36415A'; 'AEB6C8' = '4B566F'; '8B95AD' = '56617A'; '8A94AA' = '56617A'; '566078' = '6B7690'; 'F1F4FA' = '0F1626'
    'F2141A2B' = 'FCFFFFFF'; 'F7141A2B' = 'FCFFFFFF'; 'F21B2338' = 'FCFFFFFF'; 'D90B1020' = 'E6FFFFFF'; 'F7121827' = 'FCFFFFFF'
    '0FFFFFFF' = '0A1A2236'; '0CFFFFFF' = '081A2236'; '12FFFFFF' = '0F1A2236'
    '2A1520' = 'FDE8EC'; '1F1220' = 'FDECF0'; '3A1624' = 'FBD5DC'; 'F2160F1A' = 'FCFFF7F8'; 'E62A1220' = 'F2FDE8EC'; 'E6141A2B' = 'F2FFFFFF'; 'FECDD3' = '9F1239'
    'FBBF24' = 'B45309'; '2DD4BF' = '0F766E'; '34D399' = '047857'; 'FB7185' = 'BE123C'; '38BDF8' = '0369A1'; 'A78BFA' = '6D28D9'; '22D3EE' = '0E7490'; 'FB923C' = 'C2410C'
}
function Test-LightWanted {
    if ($script:Cfg.lightMode -ne 'windows') { return $script:Cfg.lightMode -eq 'light' }
    try { [int](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -ErrorAction Stop).AppsUseLightTheme -eq 1 } catch { $false }
}
function Get-LookColor([string]$hex) {
    $k = $hex.TrimStart('#').ToUpper()
    if ($script:IsLight -and $LightMap.ContainsKey($k)) { '#' + $LightMap[$k] } else { $hex }
}
$script:LookColors = @{}
# Turns the dark colours in the window into named ones that light mode can swap. The share picture always stays dark.
function ConvertTo-LightXaml([string]$text) {
    $ev = [Text.RegularExpressions.MatchEvaluator] {
        param($m)
        $k = $m.Groups[2].Value.ToUpper()
        if (-not $LightMap.ContainsKey($k)) { return $m.Value }
        $script:LookColors[$k] = $true
        $m.Groups[1].Value + '"{DynamicResource C_' + $k + '}"'
    }
    $a = $text.IndexOf('<Border x:Name="ShareCard"'); $z = $text.IndexOf('<!-- end of share card -->')
    $parts = @($text.Substring(0, $a), $text.Substring($a, $z - $a), $text.Substring($z))
    foreach ($i in 0, 2) {
        $parts[$i] = [regex]::Replace($parts[$i], '(\s(?:Background|BorderBrush|Foreground|Fill|Stroke)=)"#([0-9A-Fa-f]{6,8})"', $ev)
        $parts[$i] = [regex]::Replace($parts[$i], '(Property="(?:Background|BorderBrush|Foreground|Fill|Stroke)" Value=)"#([0-9A-Fa-f]{6,8})"', $ev)
        $parts[$i] = [regex]::Replace($parts[$i], '\{StaticResource (Muted|Faint|Line|CardBg)\}', '{DynamicResource $1}')
    }
    $gs = [Text.RegularExpressions.MatchEvaluator] { param($m) $k = $m.Groups[1].Value.ToUpper(); if ($k -notin 'E62A1220', 'E6141A2B') { return $m.Value }; $script:LookColors[$k] = $true; 'Color="{DynamicResource K_' + $k + '}"' }
    $parts[2] = [regex]::Replace($parts[2], 'Color="#([0-9A-Fa-f]{8})"', $gs); $parts[0] = [regex]::Replace($parts[0], 'Color="#([0-9A-Fa-f]{8})"', $gs)
    $res = ''; foreach ($k in 'E62A1220', 'E6141A2B') { $res += "`r`n    <Color x:Key=""K_$k"">#$k</Color>" }
    foreach ($k in $script:LookColors.Keys) { $res += "`r`n    <SolidColorBrush x:Key=""C_$k"" Color=""#$k""/>" }
    ([regex]'<Window\.Resources>').Replace(($parts -join ''), '<Window.Resources>' + $res, 1)
}

# Languages (3.0): puts the words in the window into your language. languages.txt has one line per sentence.
function ConvertTo-LangXaml([string]$text) {
    if ([string]$script:Cfg.language -in '', 'en') { return $text }
    try { if (-not [Headroom.Lang]::Load((Join-Path $Here 'languages.txt'), [string]$script:Cfg.language)) { return $text } } catch { Write-ErrorLog $_; return $text }
    $ev = [Text.RegularExpressions.MatchEvaluator] {
        param($m)
        $en = [Net.WebUtility]::HtmlDecode($m.Groups[2].Value); $t = [Headroom.Lang]::T($en)
        if ($t -ceq $en) { $m.Value } else { $m.Groups[1].Value + '"' + [Security.SecurityElement]::Escape($t) + '"' }
    }
    [regex]::Replace($text, '(\s(?:Text|Content|ToolTip)=)"([^"{][^"]*)"', $ev)
}

function ConvertTo-LookXaml([string]$text) {
    $text = ConvertTo-LightXaml $text
    $crEval = [Text.RegularExpressions.MatchEvaluator] {
        param($m)
        $v = $m.Groups[2].Value
        if ($v -match '^[0.,]+$') { return $m.Value }
        $k = 'CR_' + ($v -replace '[.,]', '_'); $script:LookCR[$k] = $v
        $m.Groups[1].Value + '"{DynamicResource ' + $k + '}"'
    }
    $fsEval = [Text.RegularExpressions.MatchEvaluator] {
        param($m)
        $v = $m.Groups[2].Value
        $k = 'FS_' + ($v -replace '\.', '_'); $script:LookFS[$k] = $v
        $m.Groups[1].Value + '"{DynamicResource ' + $k + '}"'
    }
    $text = [regex]::Replace($text, '(\sCornerRadius=)"([\d.,]+)"', $crEval)
    $text = [regex]::Replace($text, '(Property="CornerRadius" Value=)"([\d.,]+)"', $crEval)
    $text = [regex]::Replace($text, '(\sFontSize=)"([\d.]+)"', $fsEval)
    $text = [regex]::Replace($text, '(Property="FontSize" Value=)"([\d.]+)"', $fsEval)
    $text = $text.Replace('{StaticResource Display}', '{DynamicResource Display}')
    # switch knobs: storyboards in templates can't follow live changes, so their speed is set as the window loads
    $ms = [int](180 * (Get-AnimFactor))
    $text = $text.Replace('Duration="0:0:0.18"', ('Duration="0:0:{0}"' -f ([TimeSpan]::FromMilliseconds($ms).TotalSeconds.ToString([Globalization.CultureInfo]::InvariantCulture))))
    $res = New-Object Text.StringBuilder
    foreach ($k in $script:LookCR.Keys) { [void]$res.Append("`r`n    <CornerRadius x:Key=""$k"">$($script:LookCR[$k])</CornerRadius>") }
    foreach ($k in $script:LookFS.Keys) { [void]$res.Append("`r`n    <sys:Double x:Key=""$k"">$($script:LookFS[$k])</sys:Double>") }
    $text = ([regex]'<Window\.Resources>').Replace($text, '<Window.Resources>' + $res.ToString(), 1)
    ([regex]'xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"').Replace($text, 'xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" xmlns:sys="clr-namespace:System;assembly=mscorlib"', 1)
}

function Set-Memory([string]$name, [string]$choice) {
    $c = $script:Cfg
    $c.alwaysKeep         = @($c.alwaysKeep  | Where-Object { $_ -ne $name })
    $c.alwaysClose        = @($c.alwaysClose | Where-Object { $_ -ne $name })
    $c.reopenedDuringGame = @($c.reopenedDuringGame | Where-Object { $_ -ne $name })
    if ($choice -eq 'alwaysKeep')  { $c.alwaysKeep  = @($c.alwaysKeep)  + $name }
    if ($choice -eq 'alwaysClose') { $c.alwaysClose = @($c.alwaysClose) + $name }
    Save-Config
}

function Get-State {
    if (Test-Path $StatePath) { try { $s = Get-Content $StatePath -Raw | ConvertFrom-Json } catch { $s = $null } }
    if (-not $s) { $s = [pscustomobject]@{} }
    foreach ($kv in @(@('optimized', $false), @('autoOptimized', $false), @('closed', @()), @('powerPrev', $null), @('freedMB', 0), @('session', ''))) {
        if (-not ($s.PSObject.Properties.Name -contains $kv[0])) { $s | Add-Member -NotePropertyName $kv[0] -NotePropertyValue $kv[1] }
    }
    $s.closed = @($s.closed | Where-Object { $_ })
    $s
}
function Save-State($s) { $s.closed = [object[]]@($s.closed); $s | ConvertTo-Json -Depth 6 | Set-Content -Path $StatePath -Encoding UTF8 }

# When you signed in to Windows (the start of this session's winlogon). Changes on every restart, shutdown
# or sign-out, also with Fast Startup, where the "last boot" time stays the same.
$script:SessionStamp = $null
function Get-SessionStamp {
    if ($null -eq $script:SessionStamp) {
        $script:SessionStamp = ''
        try {
            $wl = Get-CimInstance Win32_Process -Filter "Name='winlogon.exe'" -Property SessionId, CreationDate -ErrorAction Stop | Where-Object { [int]$_.SessionId -eq $MySession } | Select-Object -First 1
            if ($wl -and $wl.CreationDate) { $script:SessionStamp = [string]$wl.CreationDate.ToUniversalTime().Ticks }
        } catch {}
    }
    $script:SessionStamp
}

# Apps closed before a restart or sign-out are old news: forget them.
function Clear-OldSession {
    $s = Get-State
    if (-not $s.optimized -and -not @($s.closed).Count) { return }
    $stamp = Get-SessionStamp
    if (-not $stamp) { return }
    $isOld = if ($s.session) { [string]$s.session -ne $stamp } else { (Get-Item $StatePath).LastWriteTimeUtc.Ticks -lt [long]$stamp }
    if (-not $isOld) { return }
    $s.optimized = $false; $s.autoOptimized = $false; $s.closed = @(); $s.freedMB = 0; $s.session = ''
    Save-State $s
    [void](Sync-PowerPlan $false)
}

# Which closed apps are still closed right now, and how many of those Restore can bring back.
function Get-ClosedView($s, $procs) {
    $live = @{}; foreach ($p in $procs) { $live[$p.ProcessName] = $true }
    $still = @($s.closed | Where-Object { -not $_.back -and -not @($_.processes | Where-Object { $_ -and $live.ContainsKey([string]$_) }).Count })
    $mb = 0.0; $known = $true
    foreach ($it in $still) { if ($null -ne $it.ramMB) { $mb += [double]$it.ramMB } else { $known = $false } }
    [pscustomobject]@{ Count = $still.Count; CanRestore = @($still | Where-Object { $_.relaunch -and $_.launch }).Count; FreedMB = $(if ($known) { $mb } else { [double]$s.freedMB }) }
}

# Notices apps that were opened again without Headroom (running for 20+ seconds, so quick background blips don't count).
function Update-ReopenedApps($procs) {
    $s = Get-State
    if (-not @($s.closed).Count) { return }
    $cut = (Get-Date).AddSeconds(-20); $changed = $false
    foreach ($it in $s.closed) {
        if ($it.back) { continue }
        $names = @($it.processes | Where-Object { $_ })
        $on = @($procs | Where-Object { $names -contains $_.ProcessName -and $(try { $_.StartTime -lt $cut } catch { $true }) })
        if ($on.Count) { $it | Add-Member -NotePropertyName back -NotePropertyValue $true -Force; $changed = $true }
    }
    if ($changed) { Save-State $s }
    # everything is open again: nothing left to restore
    if (-not @($s.closed | Where-Object { -not $_.back }).Count) { [void](Invoke-Restore) }
}

# Carry over answers (and an unfinished session) from the old "Game Mode" version.
function Invoke-Migration {
    if ($script:Cfg.migratedFromGameMode) { return }
    $old = Join-Path $env:LOCALAPPDATA 'GameMode'
    $oldCfg = Join-Path $old 'gamemode-config.json'
    if (Test-Path $oldCfg) {
        try {
            $o = Get-Content $oldCfg -Raw | ConvertFrom-Json
            foreach ($k in 'alwaysKeep', 'alwaysClose', 'reopenedDuringGame', 'games') {
                if ($o.PSObject.Properties.Name -contains $k) { $script:Cfg.$k = @($script:Cfg.$k) + @($o.$k) }
            }
        } catch {}
    }
    $oldState = Join-Path $old 'gamemode-state.json'
    if (Test-Path $oldState) {
        try {
            $o = Get-Content $oldState -Raw | ConvertFrom-Json
            $s = Get-State
            if (-not $s.optimized) {
                $s.optimized = $true
                $s.powerPrev = $o.powerGuid
                $s.closed = @($o.closed | Where-Object { $_ } | ForEach-Object {
                    [pscustomobject]@{ name = $_.name; type = $_.type; relaunch = [bool]$_.relaunch; launch = $(if ($_.path) { "`"$($_.path)`"" } else { $null }); processes = @([IO.Path]::GetFileNameWithoutExtension([string]$_.path)) }
                })
                Save-State $s
            }
            Rename-Item $oldState ($oldState + '.moved-to-headroom') -Force
        } catch {}
    }
    $script:Cfg.migratedFromGameMode = $true
    Save-Config
}

# ================================================================== power plan

function Get-ActivePowerGuid { if ((powercfg /getactivescheme) -match '([0-9a-fA-F-]{36})') { $Matches[1] } }

# ================================================================== rules per game (2.6 Your Rules)
# A rule is 'on', 'off' or 'def' (use the normal setting).
$GameRuleSettings = @{ boost = 'boostGames'; power = 'gamePowerPlan'; optimize = 'autoOptimizeOnGame'; overlay = 'overlayAuto' }
$script:GameProfile = $null
function Find-GameProfile([string]$path, [string]$exe) {
    $hit = $null; $best = -1
    foreach ($gp in @($script:Cfg.gameProfiles)) {
        if (-not $gp) { continue }
        $dir = [string]$gp.path
        if ($dir -and $path -and $path.StartsWith($dir.TrimEnd('\') + '\', 'OrdinalIgnoreCase')) { if ($dir.Length -gt $best) { $hit = $gp; $best = $dir.Length } }
        elseif ($gp.exe -and $exe -and [string]$gp.exe -eq $exe -and $best -lt 0) { $hit = $gp; $best = 0 }
    }
    $hit
}
function Test-GameRule([string]$rule, $gp = $script:GameProfile) {
    $v = if ($gp) { [string]$gp.$rule } else { '' }
    if ($v -eq 'on') { return $true }
    if ($v -eq 'off') { return $false }
    [bool]$script:Cfg.($GameRuleSettings[$rule])
}

# High performance is wanted while a game runs (if enabled) or while optimized (if enabled).
function Sync-PowerPlan([bool]$gameRunning) {
    $want = ($gameRunning -and (Test-GameRule 'power')) -or ((Get-State).optimized -and $script:Cfg.optimizeUsesPowerPlan)
    $s = Get-State
    if ($want -and -not $s.powerPrev) {
        $cur = Get-ActivePowerGuid
        if ($cur -and $cur -ne $HighPerfGuid) {
            powercfg /setactive $HighPerfGuid | Out-Null
            if ($LASTEXITCODE -eq 0) { $s.powerPrev = $cur; Save-State $s; return 'on' }
        }
    }
    elseif (-not $want -and $s.powerPrev) {
        powercfg /setactive $s.powerPrev | Out-Null
        $s.powerPrev = $null; Save-State $s
        return 'off'
    }
    $null
}
function Test-HighPowerActive { [bool](Get-State).powerPrev -or ((Get-ActivePowerGuid) -eq $HighPerfGuid) }

# ================================================================== processes

function Get-SessionProcs { @(Get-Process | Where-Object { $_.SessionId -eq $MySession -and $_.Id -ne $PID }) }

function Get-ProcPath($p) {
    $k = "$($p.Id)|$($p.ProcessName)"   # Windows reuses process ids, so the id alone could be another app's
    if ($script:PathCache.ContainsKey($k)) { return $script:PathCache[$k] }
    $path = $null; try { $path = $p.Path } catch {}
    if ($script:PathCache.Count -gt 3000) { $script:PathCache.Clear() }
    $script:PathCache[$k] = $path
    $path
}

function Update-CpuSample($procs) {
    $now = [DateTime]::UtcNow
    $cur = @{}
    foreach ($p in $procs) {
        if ($script:CpuDenied.ContainsKey($p.Id)) { continue }
        try { $cur[$p.Id] = $p.TotalProcessorTime.TotalSeconds } catch { $script:CpuDenied[$p.Id] = $true }
    }
    $map = @{}
    if ($script:CpuPrev) {
        $dt = ($now - $script:CpuPrevTime).TotalSeconds
        if ($dt -gt 0.2) {
            foreach ($id in $cur.Keys) {
                if ($script:CpuPrev.ContainsKey($id)) { $map[$id] = [math]::Max(0, 100 * ($cur[$id] - $script:CpuPrev[$id]) / $dt / $Threads) }
            }
        }
    }
    $script:CpuPrev = $cur; $script:CpuPrevTime = $now; $script:CpuNow = $map
}

function Find-Games($procs) {
    $names = @($script:Cfg.games | ForEach-Object { ([string]$_).ToLower() })
    foreach ($p in $procs) {
        $n = $p.ProcessName.ToLower()
        if ($names -contains $n) { $p; continue }
        if (-not $script:Cfg.autoDetectGames -or $n -match $NotGames) { continue }
        $path = Get-ProcPath $p
        if ($path -and $path -match $GameDirPattern) {
            try { if ($p.MainWindowHandle -ne 0) { $p } } catch {}
        }
    }
}

# Processes in your session that a Windows service started (and will restart if closed).
function Get-ServiceSpawned {
    $all = @(Get-CimInstance Win32_Process -Property ProcessId, ParentProcessId, SessionId, Name)
    $info = @{}; foreach ($p in $all) { $info[[int]$p.ProcessId] = $p }
    $set = @{}
    foreach ($p in $all) {
        if ([int]$p.SessionId -ne $MySession) { continue }
        $parent = $info[[int]$p.ParentProcessId]
        if ($parent -and [int]$parent.SessionId -eq 0 -and $parent.Name -notmatch '^(svchost|services|wininit|smss|csrss|winlogon)\.exe$') { $set[[int]$p.ProcessId] = $true }
    }
    $set
}

function Get-MicUsers {
    $set = @{}
    $base = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\microphone\NonPackaged'
    foreach ($k in (Get-ChildItem $base -ErrorAction SilentlyContinue)) {
        $p = Get-ItemProperty $k.PSPath -ErrorAction SilentlyContinue
        if ($p -and $p.LastUsedTimeStop -eq 0 -and $p.LastUsedTimeStart -gt 0) {
            $set[([IO.Path]::GetFileNameWithoutExtension(($k.PSChildName -split '#')[-1])).ToLower()] = $true
        }
    }
    $set
}

# Sorts running apps into: suggest (safe to close), ask (might be in use), other, kept.
function Get-AppScan($procs) {
    $cfg = $script:Cfg
    $known = @{}
    foreach ($a in $cfg.apps) { foreach ($p in $a.processes) { $known[$p.ToLower()] = $a } }
    $gameIds = @{}; foreach ($g in @(Find-Games $procs)) { $gameIds[$g.Id] = $true }

    $audioNow = @{}; $audioOpen = @{}
    foreach ($id in [Headroom.Audio]::ActiveProcessIds(0, $true))  { $audioNow[$id]  = $true }
    foreach ($id in [Headroom.Audio]::ActiveProcessIds(0, $false)) { $audioOpen[$id] = $true }
    $mic = Get-MicUsers
    $svc = Get-ServiceSpawned
    $healed = $false

    $groups = @{}
    foreach ($p in $procs) {
        if ($gameIds.ContainsKey($p.Id)) { continue }
        $nameL = $p.ProcessName.ToLower()
        $def = $known[$nameL]
        if ($def -and $def.type -eq 'keep') { continue }
        $path = Get-ProcPath $p
        if (-not $def) {
            if (-not $path) { continue }
            if ($path -match '\\Windows\\|\\WindowsApps\\Microsoft|\\Claude-Data\\|\\Claude Extensions\\') { continue }
        }
        $key = if ($def) { $def.name } else { $p.ProcessName }
        if (-not $groups.ContainsKey($key)) {
            $label = $key
            if (-not $def) { try { $d = $p.MainModule.FileVersionInfo.FileDescription; if ($d -and $d.Length -lt 40) { $label = $d.Trim() } } catch {} }
            $groups[$key] = [pscustomobject]@{
                Name = $key; Label = $label; Def = $def; Ids = New-Object System.Collections.ArrayList
                Procs = New-Object System.Collections.ArrayList
                RamMB = 0.0; Cpu = 0.0; HasWindow = $false; Path = $null
                AudioNow = $false; AudioOpen = $false; Mic = $false; AllService = $true
            }
        }
        $g = $groups[$key]
        [void]$g.Ids.Add($p.Id); [void]$g.Procs.Add($p.ProcessName)
        $g.RamMB += $p.WorkingSet64 / 1MB
        if ($script:CpuNow.ContainsKey($p.Id)) { $g.Cpu += $script:CpuNow[$p.Id] }
        if (-not $g.Path -and $path -and (-not $def -or $nameL -eq $def.processes[0].ToLower())) { $g.Path = $path }
        if (-not $def -and -not $g.HasWindow) { try { if ($p.MainWindowHandle -ne 0) { $g.HasWindow = $true } } catch {} }
        if ($audioNow[$p.Id])  { $g.AudioNow = $true }
        if ($audioOpen[$p.Id]) { $g.AudioOpen = $true }
        if ($mic[$nameL])      { $g.Mic = $true }
        if (-not $svc.ContainsKey($p.Id)) { $g.AllService = $false }
    }

    foreach ($g in $groups.Values) {
        $type = if ($g.Def) { $g.Def.type } else { 'other' }
        $live = $g.Mic -or $g.AudioNow -or $g.AudioOpen
        $locked = $g.AllService -or ($cfg.autoRestarts -contains $g.Name)
        $reopened = $cfg.reopenedDuringGame -contains $g.Name -or $cfg.reopenedDuringGame -contains $g.Label
        $keepIt = $cfg.alwaysKeep -contains $g.Name -or $cfg.alwaysKeep -contains $g.Label
        $closeIt = $cfg.alwaysClose -contains $g.Name -or $cfg.alwaysClose -contains $g.Label
        if ($locked -and $reopened) { $cfg.reopenedDuringGame = @($cfg.reopenedDuringGame | Where-Object { $_ -ne $g.Name }); $reopened = $false; $healed = $true }
        $group =
            if     ($locked) { 'locked' }
            elseif ($keepIt) { 'kept' }
            elseif ($closeIt) { 'suggest' }
            elseif ($type -eq 'ask' -or $live -or $reopened) { 'ask' }
            elseif ($type -eq 'suggest') { 'suggest' }
            else { 'other' }
        $why = if ($locked) { 'Run by a Windows service - it restarts as soon as it''s closed' } elseif ($g.Def) { $g.Def.why } elseif ($g.HasWindow) { 'Open window - not on Headroom''s list' } else { 'Background app - not on Headroom''s list' }
        $g | Add-Member -NotePropertyMembers @{
            Group = $group; Type = $type; Why = $why; Reopened = $reopened; Locked = $locked
            AlwaysClose = $closeIt; AlwaysKeep = $keepIt
            Relaunch = $(if ($g.Def) { [bool]$g.Def.relaunch } else { $g.HasWindow })
        } -Force
        if ($g.Label -ne $g.Name -and -not $g.Def) { $g.Name = $g.Label }
        $g.RamMB = [math]::Round($g.RamMB)
        $g.Cpu = [math]::Round($g.Cpu, 1)
    }
    if ($healed) { Save-Config }
    @($groups.Values | Sort-Object RamMB -Descending)
}

# ================================================================== quiet relaunch

function Get-RunEntries {
    if ($null -ne $script:RunEntries) { return $script:RunEntries }
    $list = New-Object System.Collections.ArrayList
    foreach ($k in 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run', 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run', 'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run') {
        $p = Get-ItemProperty $k -ErrorAction SilentlyContinue
        if ($p) { foreach ($prop in $p.PSObject.Properties) { if ($prop.Name -notlike 'PS*' -and $prop.Value -is [string]) { [void]$list.Add($prop.Value) } } }
    }
    $script:RunEntries = $list
    $list
}

# The command an app uses to start quietly at sign-in is the best way to reopen it in the background.
function Resolve-LaunchCommand($app) {
    if ($app.Def -and ($app.Def.PSObject.Properties.Name -contains 'launch') -and $app.Def.launch) { return [Environment]::ExpandEnvironmentVariables($app.Def.launch) }
    if (-not $app.Path) { return $null }
    # Store-style apps can't be started from their file; start them through Windows' app list.
    $m = [regex]::Match($app.Path, '(?i)\\WindowsApps\\([^\\_]+)_[^\\]*?__([a-z0-9]+)\\')
    if ($m.Success) {
        $family = "$($m.Groups[1].Value)_$($m.Groups[2].Value)"
        $appId = (Get-StartApps | Where-Object { $_.AppID -like "$family!*" } | Select-Object -First 1).AppID
        if ($appId) { return "`"$env:WINDIR\explorer.exe`" shell:AppsFolder\$appId" }
        return $null
    }
    $exe = [regex]::Escape([IO.Path]::GetFileName($app.Path))
    foreach ($cmd in Get-RunEntries) { if ($cmd -match "(?i)(^|[\\`"\s])$exe(`$|[`"\s])") { return $cmd } }
    "`"$($app.Path)`""
}

function Split-Command([string]$cmd) {
    $cmd = $cmd.Trim()
    if ($cmd.StartsWith('"')) {
        $i = $cmd.IndexOf('"', 1)
        return @($cmd.Substring(1, $i - 1), $cmd.Substring($i + 1).Trim())
    }
    $m = [regex]::Match($cmd, '(?i)^(.+?\.exe)\s*(.*)$')
    if ($m.Success) { return @($m.Groups[1].Value, $m.Groups[2].Value) }
    @($cmd, '')
}

function Start-Quietly($c) {
    $parts = Split-Command $c.launch
    if (-not (Test-Path $parts[0])) { return $false }
    if ($parts[1]) { Start-Process -FilePath $parts[0] -ArgumentList $parts[1] -WindowStyle Minimized }
    else { Start-Process -FilePath $parts[0] -WindowStyle Minimized }
    $true
}

# Some apps still pop a window even when started quietly: minimize those without taking focus.
function Hide-NewWindows([string[]]$names, [datetime]$since) {
    $ids = @(Get-Process -Name $names -ErrorAction SilentlyContinue | Where-Object { try { $_.StartTime -ge $since } catch { $false } } | ForEach-Object { $_.Id })
    if ($ids.Count) { [void][Headroom.Win32]::MinimizeWindowsOf([int[]]$ids) }
}

# ================================================================== optimize / restore

function Invoke-Optimize($apps, [bool]$auto = $false) {
    $apps = @($apps)
    $s = Get-State
    $procs = foreach ($a in $apps) { foreach ($id in $a.Ids) { Get-Process -Id $id -ErrorAction SilentlyContinue } }
    foreach ($p in $procs) { try { if ($p.MainWindowHandle -ne 0) { [void]$p.CloseMainWindow() } } catch {} }
    if ($procs) { Start-Sleep -Milliseconds 900 }
    $freed = 0; $failed = New-Object System.Collections.ArrayList; $respawned = New-Object System.Collections.ArrayList
    $killedAt = (Get-Date).AddMilliseconds(-200)
    foreach ($a in $apps) {
        foreach ($id in $a.Ids) {
            $p = Get-Process -Id $id -ErrorAction SilentlyContinue
            if ($p) { try { Stop-Process -Id $id -Force -ErrorAction Stop } catch { if (-not $a.PSObject.Properties['Bad']) { $a | Add-Member -NotePropertyName Bad -NotePropertyValue 0 }; $a.Bad++ } }
        }
    }
    if ($apps.Count) { Start-Sleep -Milliseconds 1200 }
    foreach ($a in $apps) {
        # Did something start it straight back up?
        $back = @(Get-Process -Name @($a.Procs | Sort-Object -Unique) -ErrorAction SilentlyContinue | Where-Object { try { $_.StartTime -ge $killedAt } catch { $false } })
        if ($back.Count) {
            [void]$respawned.Add($a.Name)
            $script:Cfg.autoRestarts = @($script:Cfg.autoRestarts) + $a.Name
            continue
        }
        if ($a.PSObject.Properties['Bad'] -and $a.Bad) { [void]$failed.Add($a.Name) }
        $freed += $a.RamMB
        $s.closed = @($s.closed | Where-Object { $_.name -ne $a.Name })
        $s.closed += [pscustomobject]@{
            name = $a.Name; type = $a.Type; relaunch = [bool]$a.Relaunch
            launch = $(if ($a.Relaunch) { Resolve-LaunchCommand $a } else { $null })
            processes = @($a.Procs | Sort-Object -Unique); ramMB = $a.RamMB
        }
    }
    if ($respawned.Count) { Save-Config }
    $s.optimized = (@($s.closed).Count -gt 0)
    if ($auto) { $s.autoOptimized = $true }
    $s.freedMB = [double]$s.freedMB + $freed
    $s.session = Get-SessionStamp
    Save-State $s
    [void](Sync-PowerPlan $script:GameRunning)
    [pscustomobject]@{ Count = $apps.Count - $respawned.Count; FreedMB = $freed; Failed = $failed; Respawned = $respawned }
}

function Invoke-Restore {
    $s = Get-State
    $reopened = 0; $watch = New-Object System.Collections.ArrayList
    $since = (Get-Date).AddSeconds(-2)
    $svc = Get-ServiceSpawned
    foreach ($c in @($s.closed)) {
        $names = @($c.processes | Where-Object { $_ })
        $running = @(if ($names.Count) { Get-Process -Name $names -ErrorAction SilentlyContinue })
        if ($running.Count) {
            if (-not @($running | Where-Object { -not $svc.ContainsKey($_.Id) }).Count) { continue }   # a service restarted it, not you
            # You opened it again while optimized: from now on Headroom asks before closing it.
            if ($c.type -ne 'suggest') { $script:Cfg.reopenedDuringGame = @($script:Cfg.reopenedDuringGame) + $c.name }
            continue
        }
        if ($c.back -or -not $c.relaunch -or -not $c.launch) { continue }
        try { if (Start-Quietly $c) { $reopened++; if ($names.Count) { [void]$watch.Add($names) } } } catch { Write-ErrorLog $_ }
    }
    Save-Config
    $s.optimized = $false; $s.autoOptimized = $false; $s.closed = @(); $s.freedMB = 0
    Save-State $s
    [void](Sync-PowerPlan $script:GameRunning)
    [pscustomobject]@{ Reopened = $reopened; Watch = $watch; Since = $since }
}

function Format-Size([double]$mb) { if ($mb -ge 1000) { '{0:0.0} GB' -f ($mb / 1024) } else { '{0:0} MB' -f $mb } }

# ================================================================== window

function Show-Headroom([bool]$startHidden) {
    # Only one copy: if Headroom is already running, ask it to show itself and stop here.
    $created = $false
    $mutexName = if ($env:HEADROOM_SNAPSHOT) { 'Local\HeadroomSnapshotTest' } else { 'Local\HeadroomWindow' }
    $script:InstanceMutex = New-Object Threading.Mutex($true, $mutexName, [ref]$created)
    if (-not $created) {
        try { [Threading.EventWaitHandle]::OpenExisting('Local\HeadroomShow').Set() | Out-Null } catch {}
        return
    }
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml, System.Windows.Forms, System.Drawing, Microsoft.VisualBasic

    $xaml = Get-Content (Join-Path $Here 'Headroom.xaml') -Raw
    $xaml = ConvertTo-LookXaml (ConvertTo-LangXaml $xaml)
    $win = [Windows.Markup.XamlReader]::Parse($xaml)
    $ui = @{}
    foreach ($m in [regex]::Matches($xaml, 'x:Name="([^"]+)"')) { $el = $win.FindName($m.Groups[1].Value); if ($el) { $ui[$m.Groups[1].Value] = $el; if ([Headroom.Lang]::On) { [Headroom.Lang]::Watch($el) } } }
    $ui.Root.Background = $win.Background

    $bc = New-Object Windows.Media.BrushConverter
    $brushCache = @{}
    $script:IsLight = Test-LightWanted
    # One shared brush per colour, so switching to light mode can recolour everything that is already on screen.
    function New-Brush([string]$hex) {
        $k = $hex.ToUpper()
        if (-not $brushCache.ContainsKey($k)) { $brushCache[$k] = New-Object Windows.Media.SolidColorBrush([Windows.Media.ColorConverter]::ConvertFromString((Get-LookColor $k))) }
        $brushCache[$k]
    }
    function New-FixedBrush([string]$hex) { $fb = $bc.ConvertFromString($hex); $fb.Freeze(); $fb }   # a colour that light mode never changes
    function New-Gradient([string]$a, [string]$b) {
        $g = New-Object Windows.Media.LinearGradientBrush(([Windows.Media.ColorConverter]::ConvertFromString($a)), ([Windows.Media.ColorConverter]::ConvertFromString($b)), 45); $g.Freeze(); $g
    }
    $C = @{
        Teal = New-Brush '#2DD4BF'; Amber = New-Brush '#FBBF24'; Sky = New-Brush '#38BDF8'; Violet = New-Brush '#A78BFA'
        Green = New-Brush '#34D399'; Muted = New-Brush '#8A94AA'; Faint = New-Brush '#566078'; Rose = New-Brush '#FB7185'
        GaugeOk = New-Gradient '#22D3EE' '#7C6CF6'; GaugeMid = New-Gradient '#FBBF24' '#F97316'; GaugeHigh = New-Gradient '#FB7185' '#E11D48'
    }
    $Gly = @{ Mic = [string][char]0xE720; Sound = [string][char]0xE767; History = [string][char]0xE81C; Check = [string][char]0xE73E
            Pin = [string][char]0xE718; Info = [string][char]0xE946; Bolt = [string][char]0xE945; Undo = [string][char]0xE7A7
            Game = [string][char]0xE7FC; Max = [string][char]0xE922; Unmax = [string][char]0xE923; Warn = [string][char]0xE7BA }

    $isExe = [bool]$env:HEADROOM_EXE
    $iconCache = @{}
    function Get-IconSource([string]$path) {
        if (-not $path) { return $null }
        if ($iconCache.ContainsKey($path)) { return $iconCache[$path] }
        $src = $null
        try {
            $ico = [System.Drawing.Icon]::ExtractAssociatedIcon($path)
            $src = [System.Windows.Interop.Imaging]::CreateBitmapSourceFromHIcon($ico.Handle, [Windows.Int32Rect]::Empty, [Windows.Media.Imaging.BitmapSizeOptions]::FromEmptyOptions())
            $src.Freeze()
        } catch {}
        $iconCache[$path] = $src
        $src
    }
    if ($isExe) { $win.Icon = Get-IconSource $env:HEADROOM_EXE }
    elseif (Test-Path (Join-Path $Here 'build\Headroom.ico')) { $win.Icon = Get-IconSource (Join-Path $Here 'build\Headroom.ico') }

    # ---------------------------------------------------------- collections
    $NewCol = { New-Object 'System.Collections.ObjectModel.ObservableCollection[object]' }
    $lists = @{ suggest = (& $NewCol); ask = (& $NewCol); other = (& $NewCol); kept = (& $NewCol); locked = (& $NewCol) }
    $ui.ListSafe.ItemsSource = $lists.suggest; $ui.ListAsk.ItemsSource = $lists.ask
    $ui.ListOther.ItemsSource = $lists.other;  $ui.ListKept.ItemsSource = $lists.kept; $ui.ListLocked.ItemsSource = $lists.locked
    $st = @{ suppress = $false; confirmed = @{}; choice = @{}; askRow = $null; quitting = $false; trayTipShown = $false; lastScan = [datetime]::MinValue
             ram = 0.0; cpu = 0.0; ramT = 0.0; cpuT = 0.0; quiet = (New-Object System.Collections.ArrayList); boosted = @{}; gameName = $null; closedKey = '' }

    # ---------------------------------------------------------- gauges
    # gauge styles: ring (thick circle), thin (thin circle), dial (speedometer, open at the bottom)
    function Get-GaugeShape {
        switch ([string]$script:Cfg.gaugeStyle) {
            'thin' { @{ Start = -90.0; Span = 360.0; Width = 5.0; R = 63.5 } }
            'dial' { @{ Start = 135.0; Span = 270.0; Width = 11.0; R = 60.5 } }
            default { @{ Start = -90.0; Span = 360.0; Width = 11.0; R = 60.5 } }
        }
    }
    function New-ArcGeometry([double]$r, [double]$a0, [double]$sweep) {
        $cx = 66.0; $cy = 66.0
        $r0 = $a0 * [math]::PI / 180; $r1 = ($a0 + $sweep) * [math]::PI / 180
        $fig = New-Object Windows.Media.PathFigure
        $fig.StartPoint = New-Object Windows.Point(($cx + $r * [math]::Cos($r0)), ($cy + $r * [math]::Sin($r0)))
        $seg = New-Object Windows.Media.ArcSegment((New-Object Windows.Point(($cx + $r * [math]::Cos($r1)), ($cy + $r * [math]::Sin($r1)))), (New-Object Windows.Size($r, $r)), 0, ($sweep -gt 180), ([Windows.Media.SweepDirection]::Clockwise), $true)
        [void]$fig.Segments.Add($seg)
        $geo = New-Object Windows.Media.PathGeometry; [void]$geo.Figures.Add($fig); $geo
    }
    function Set-Arc($path, [double]$pct) {
        $pct = [math]::Max(0.05, [math]::Min(99.95, $pct))
        $gs = Get-GaugeShape
        $path.Data = New-ArcGeometry $gs.R $gs.Start ($pct / 100 * $gs.Span)
        $path.StrokeThickness = $gs.Width
        $path.Stroke = if ($pct -lt 70) { $C.GaugeOk } elseif ($pct -lt 88) { $C.GaugeMid } else { $C.GaugeHigh }
    }
    function Set-GaugeTracks {
        $gs = Get-GaugeShape
        foreach ($t in $ui.RamTrack, $ui.CpuTrack) {
            $t.Data = if ($gs.Span -ge 360) { New-Object Windows.Media.EllipseGeometry((New-Object Windows.Point(66, 66)), $gs.R, $gs.R) } else { New-ArcGeometry $gs.R $gs.Start $gs.Span }
            $t.StrokeThickness = $gs.Width
        }
        Set-Arc $ui.RamArc $st.ram; Set-Arc $ui.CpuArc $st.cpu
    }
    $animTimer = New-Object Windows.Threading.DispatcherTimer
    $animTimer.Interval = [TimeSpan]::FromMilliseconds(16)
    $animTimer.Add_Tick({
        try {
            $af = Get-AnimFactor; $k = if ($af -le 0) { 1.0 } else { [math]::Min(1.0, 0.14 / $af) }
            $st.ram += ($st.ramT - $st.ram) * $k; $st.cpu += ($st.cpuT - $st.cpu) * $k
            if ([math]::Abs($st.ramT - $st.ram) -lt 0.15 -and [math]::Abs($st.cpuT - $st.cpu) -lt 0.15) { $st.ram = $st.ramT; $st.cpu = $st.cpuT; $animTimer.Stop() }
            Set-Arc $ui.RamArc $st.ram; Set-Arc $ui.CpuArc $st.cpu
            $ui.RamPct.Text = '{0:0}%' -f $st.ram; $ui.CpuPct.Text = '{0:0}%' -f $st.cpu
        } catch { Write-ErrorLog $_; $animTimer.Stop() }
    })

    $ci = New-Object Microsoft.VisualBasic.Devices.ComputerInfo
    $cpuCounter = $null
    foreach ($spec in @(@('Processor Information', '% Processor Utility'), @('Processor', '% Processor Time'))) {
        if ($cpuCounter) { break }
        try { $cpuCounter = New-Object Diagnostics.PerformanceCounter($spec[0], $spec[1], '_Total'); [void]$cpuCounter.NextValue() } catch { $cpuCounter = $null }
    }
    $cpuInfo = Get-CimInstance Win32_Processor | Select-Object -First 1
    $ui.CpuSub.Text = '{0} cores  -  {1} threads' -f $cpuInfo.NumberOfCores, $cpuInfo.NumberOfLogicalProcessors

    function Update-Gauges {
        $total = [double]$ci.TotalPhysicalMemory; $avail = [double]$ci.AvailablePhysicalMemory
        $st.ramT = 100 * ($total - $avail) / $total
        $ui.RamSub.Text = '{0:0.0} of {1:0.0} GB in use' -f (($total - $avail) / 1GB), ($total / 1GB)
        if ($cpuCounter) { try { $st.cpuT = [math]::Min(100, $cpuCounter.NextValue()) } catch {} }
        if (-not $animTimer.IsEnabled) { $animTimer.Start() }
    }

    # ---------------------------------------------------------- toast
    $toastTimer = New-Object Windows.Threading.DispatcherTimer
    $toastTimer.Interval = [TimeSpan]::FromSeconds(3.4)
    function Move-Toast([double]$to, [double]$y) {
        $d = New-Object Windows.Duration([TimeSpan]::FromMilliseconds(240 * (Get-AnimFactor)))
        $ease = New-Object Windows.Media.Animation.CubicEase; $ease.EasingMode = 'EaseOut'
        $a = New-Object Windows.Media.Animation.DoubleAnimation($to, $d); $a.EasingFunction = $ease
        $b = New-Object Windows.Media.Animation.DoubleAnimation($y, $d); $b.EasingFunction = $ease
        $ui.Toast.BeginAnimation([Windows.UIElement]::OpacityProperty, $a)
        $ui.ToastShift.BeginAnimation([Windows.Media.TranslateTransform]::YProperty, $b)
    }
    $toastTimer.Add_Tick({ $toastTimer.Stop(); Move-Toast 0 16 })
    function Show-Toast([string]$text, [string]$glyph = $Gly.Check) {
        if (-not $win.IsVisible -and $script:TrayIcon) { $script:TrayIcon.ShowBalloonTip(4000, 'Headroom', $text, 'None'); return }
        $ui.ToastText.Text = $text; $ui.ToastGlyph.Text = $glyph
        Move-Toast 1 0
        $toastTimer.Stop(); $toastTimer.Start()
    }

    # ---------------------------------------------------------- hero + status
    $countTimer = New-Object Windows.Threading.DispatcherTimer
    $countTimer.Interval = [TimeSpan]::FromMilliseconds(30)
    $count = @{ from = 0.0; to = 0.0; t = 0 }
    $countTimer.Add_Tick({
        $count.t++
        $p = [math]::Min(1, $count.t / [math]::Max(0.5, 24.0 * (Get-AnimFactor))); $e = 1 - [math]::Pow(1 - $p, 3)
        $ui.HeroTitle.Text = 'Freed ' + (Format-Size ($count.from + ($count.to - $count.from) * $e))
        if ($p -ge 1) { $countTimer.Stop() }
    })

    function Get-SelectedRows { foreach ($k in 'suggest', 'ask', 'other', 'kept') { foreach ($r in $lists[$k]) { if ($r.Selected) { $r } } } }

    function Update-Hero {
        $s = Get-State
        $sel = @(Get-SelectedRows)
        $selMB = ($sel | Measure-Object -Property RamMB -Sum).Sum
        $view = Get-ClosedView $s (Get-SessionProcs)
        $st.closedKey = "$($s.optimized)|$($view.Count)|$($view.CanRestore)"
        if ($s.optimized -and $view.Count) {
            if (-not $countTimer.IsEnabled) { $ui.HeroTitle.Text = 'Freed ' + (Format-Size $view.FreedMB) }
            $n = $view.Count; $back = $view.CanRestore
            $word = if ($n -eq 1) { '1 app closed.' } else { "$n apps closed." }
            $ui.HeroSub.Text = if ($sel.Count) { "$word $($sel.Count) more selected (" + (Format-Size $selMB) + ')' }
                               elseif (-not $back) { "$word Nothing here needs reopening." }
                               elseif ($back -eq $n) { "$word Restore brings $(if ($n -eq 1) { 'it' } else { 'them' }) back quietly, in the background." }
                               else { "$word Restore brings back $back. The rest are helpers you don't need open." }
            $ui.BtnRestore.Visibility = 'Visible'
            $ui.BtnRestoreText.Text = if (-not $back) { 'Back to normal' } elseif ($back -eq 1) { 'Restore 1 app' } else { "Restore $back apps" }
            $ui.BtnOptimizeText.Text = 'Optimize more'
            $ui.BtnOptimize.IsEnabled = $sel.Count -gt 0
        } else {
            $ui.BtnRestore.Visibility = 'Collapsed'
            $ui.BtnOptimizeText.Text = 'Optimize'
            $ui.BtnOptimize.IsEnabled = $sel.Count -gt 0
            if ($sel.Count) {
                $ui.HeroTitle.Text = 'Free up about ' + (Format-Size $selMB)
                $ui.HeroSub.Text = "$(if ($sel.Count -eq 1) { '1 app' } else { "$($sel.Count) apps" }) selected. Anything you might be using stays open unless you say so."
            } else {
                $ui.HeroTitle.Text = 'Nothing selected'
                $ui.HeroSub.Text = 'Switch on the apps below that you want closed.'
            }
        }
        Update-Status
    }

    function Update-Status {
        $s = Get-State
        if ($st.gameName) { $ui.StatusDot.Fill = $C.Green; $ui.StatusText.Text = 'Boosting ' + $st.gameName }
        elseif ($s.optimized) { $ui.StatusDot.Fill = $C.Teal; $ui.StatusText.Text = 'Optimized' }
        else { $ui.StatusDot.Fill = $C.Faint; $ui.StatusText.Text = 'Ready' }
        if ($script:TrayIcon) { $t = 'Headroom - ' + $ui.StatusText.Text; $script:TrayIcon.Text = $t.Substring(0, [math]::Min(63, $t.Length)) }
    }

    # ---------------------------------------------------------- app list
    function New-Chip([string]$text, [string]$glyph, $brush) { $c = New-Object Headroom.Chip; $c.Text = $text; $c.Glyph = $glyph; $c.Brush = $brush; $c }

    function Update-AppList {
        $procs = Get-SessionProcs
        if (-not $script:CpuPrev) { Update-CpuSample $procs; Start-Sleep -Milliseconds 400; Update-CpuSample (Get-SessionProcs) }
        $scan = Get-AppScan $procs
        $max = [math]::Max(1, ($scan | Measure-Object RamMB -Maximum).Maximum)
        $st.suppress = $true
        foreach ($l in $lists.Values) { $l.Clear() }
        foreach ($a in $scan) {
            $row = New-Object Headroom.AppRow
            $row.Name = $a.Name; $row.Title = Get-AppTitle $a.Name; $row.Group = $a.Group; $row.Data = $a
            $row.Detail = $a.Why
            $chips = New-Object 'System.Collections.Generic.List[Headroom.Chip]'
            if ($a.Mic)            { $chips.Add((New-Chip 'Mic in use' $Gly.Mic $C.Amber)) }
            if ($a.AudioNow)       { $chips.Add((New-Chip 'Playing' $Gly.Sound $C.Sky)) }
            elseif ($a.AudioOpen)  { $chips.Add((New-Chip 'Audio' $Gly.Sound $C.Sky)) }
            if ($a.Reopened)       { $chips.Add((New-Chip 'Reopened before' $Gly.History $C.Violet)) }
            if ($a.AlwaysClose)    { $chips.Add((New-Chip 'Always close' $Gly.Check $C.Teal)) }
            if ($a.AlwaysKeep)     { $chips.Add((New-Chip 'Always keep' $Gly.Pin $C.Violet)) }
            $row.Chips = $chips
            $row.RamMB = $a.RamMB; $row.Cpu = $a.Cpu
            $row.BarWidth = [math]::Max(3, 90 * $a.RamMB / $max)
            $row.Icon = Get-IconSource $a.Path
            $row.Locked = [bool]$a.Locked
            $row.Selected = if ($a.Locked) { $false } elseif ($st.choice.ContainsKey($a.Name)) { $st.choice[$a.Name] } else { $a.Group -eq 'suggest' }
            $lists[$a.Group].Add($row)
        }
        $st.suppress = $false
        foreach ($pair in @(@('suggest', 'Safe'), @('ask', 'Ask'), @('other', 'Other'), @('kept', 'Kept'), @('locked', 'Locked'))) {
            $n = $lists[$pair[0]].Count
            $ui['Sec' + $pair[1]].Visibility = if ($n) { 'Visible' } else { 'Collapsed' }
            $ui['Count' + $pair[1]].Text = "$n"
        }
        $st.lastScan = Get-Date
        Update-AppView
        Update-Hero
    }

    # live numbers on the rows
    function Update-RowNumbers($procs) {
        $byId = @{}; foreach ($p in $procs) { $byId[$p.Id] = $p }
        $max = 1.0
        $rows = foreach ($l in $lists.Values) { foreach ($r in $l) { $r } }
        foreach ($r in $rows) {
            $ram = 0.0; $cpu = 0.0
            foreach ($id in $r.Data.Ids) { $p = $byId[$id]; if ($p) { $ram += $p.WorkingSet64 / 1MB; if ($script:CpuNow.ContainsKey($id)) { $cpu += $script:CpuNow[$id] } } }
            if ($ram -gt 0) { $r.RamMB = [math]::Round($ram); $r.Data.RamMB = $r.RamMB }
            $r.Cpu = [math]::Round($cpu, 1)
            if ($r.RamMB -gt $max) { $max = $r.RamMB }
        }
        foreach ($r in $rows) { $r.BarWidth = [math]::Max(3, 90 * $r.RamMB / $max) }
    }

    # ---------------------------------------------------------- ask overlay
    function Show-Ask($row) {
        $st.askRow = $row
        $a = $row.Data
        $ui.AskIcon.Source = $row.Icon
        $ui.AskInitial.Text = if ($row.Icon) { '' } else { $row.Initial }
        $ui.AskTitle.Text = "Close $($row.Title)?"
        $reasons = New-Object 'System.Collections.Generic.List[Headroom.Chip]'
        if ($a.Mic)           { $reasons.Add((New-Chip 'It''s using your microphone right now - voice call?' $Gly.Mic $C.Amber)) }
        if ($a.AudioNow)      { $reasons.Add((New-Chip 'It''s playing sound right now' $Gly.Sound $C.Sky)) }
        elseif ($a.AudioOpen) { $reasons.Add((New-Chip 'It has audio playing - music or a video?' $Gly.Sound $C.Sky)) }
        if ($a.Reopened)      { $reasons.Add((New-Chip 'You reopened it last time Headroom closed it' $Gly.History $C.Violet)) }
        $reasons.Add((New-Chip $a.Why $Gly.Info $C.Muted))
        $ui.AskReasons.ItemsSource = $reasons
        $ui.AskStats.Text = "It's using {0} of memory and {1}% CPU." -f (Format-Size $row.RamMB), $row.Cpu
        $ui.AskOverlay.Opacity = 0; $ui.AskOverlay.Visibility = 'Visible'
        $ui.AskOverlay.BeginAnimation([Windows.UIElement]::OpacityProperty, (New-Object Windows.Media.Animation.DoubleAnimation(1, (New-Object Windows.Duration([TimeSpan]::FromMilliseconds(160 * (Get-AnimFactor)))))))
    }
    function Close-Ask([string]$answer) {
        $row = $st.askRow; $ui.AskOverlay.Visibility = 'Collapsed'; $st.askRow = $null
        if (-not $row) { return }
        if ($answer -in 'close', 'alwaysClose') {
            $st.confirmed[$row.Name] = $true
            $st.suppress = $true; $row.Selected = $true; $st.suppress = $false
            $st.choice[$row.Name] = $true
        }
        if ($answer -in 'alwaysKeep', 'alwaysClose') {
            Set-Memory $row.Name $answer
            if ($answer -eq 'alwaysKeep') {
                [void]$lists.ask.Remove($row); $row.Group = 'kept'; $lists.kept.Add($row)
                $ui.SecKept.Visibility = 'Visible'; $ui.CountKept.Text = "$($lists.kept.Count)"; $ui.CountAsk.Text = "$($lists.ask.Count)"
                if (-not $lists.ask.Count) { $ui.SecAsk.Visibility = 'Collapsed' }
                Show-Toast "Got it - $($row.Title) will always stay open" $Gly.Pin
            } else { Show-Toast "Got it - $($row.Title) will always be closed" $Gly.Check }
        }
        Update-Hero
    }
    $ui.BtnAskClose.Add_Click({ Close-Ask 'close' })
    $ui.BtnAskKeep.Add_Click({ Close-Ask 'keep' })
    $ui.BtnAskAlwaysKeep.Add_Click({ Close-Ask 'alwaysKeep' })
    $ui.BtnAskAlwaysClose.Add_Click({ Close-Ask 'alwaysClose' })

    # switching an app on/off
    $win.AddHandler([Windows.Controls.Primitives.ToggleButton]::CheckedEvent, [Windows.RoutedEventHandler] {
        param($s, $e)
        try {
            $row = $e.OriginalSource.DataContext
            if ($row -isnot [Headroom.AppRow] -or $st.suppress) { return }
            if ($row.Group -eq 'ask' -and -not $st.confirmed.ContainsKey($row.Name)) {
                $e.OriginalSource.IsChecked = $false
                Show-Ask $row
                return
            }
            $st.choice[$row.Name] = $true
            Update-Hero
        } catch { Write-ErrorLog $_ }
    })
    $win.AddHandler([Windows.Controls.Primitives.ToggleButton]::UncheckedEvent, [Windows.RoutedEventHandler] {
        param($s, $e)
        try {
            $row = $e.OriginalSource.DataContext
            if ($row -isnot [Headroom.AppRow] -or $st.suppress) { return }
            $st.choice[$row.Name] = $false; [void]$st.confirmed.Remove($row.Name)
            Update-Hero
        } catch { Write-ErrorLog $_ }
    })

    # ---------------------------------------------------------- optimize / restore buttons
    function Start-QuietWatch($watch, $since) {
        foreach ($names in $watch) { [void]$st.quiet.Add(@{ names = [string[]]$names; since = $since; until = (Get-Date).AddSeconds(20) }) }
        if ($st.quiet.Count) { $quietTimer.Start() }
    }
    $quietTimer = New-Object Windows.Threading.DispatcherTimer
    $quietTimer.Interval = [TimeSpan]::FromMilliseconds(350)
    $quietTimer.Add_Tick({
        try {
            $now = Get-Date
            foreach ($q in @($st.quiet)) {
                if ($now -gt $q.until) { $st.quiet.Remove($q); continue }
                Hide-NewWindows $q.names $q.since
            }
            if (-not $st.quiet.Count) { $quietTimer.Stop() }
        } catch { Write-ErrorLog $_; $quietTimer.Stop() }
    })

    function Invoke-UiOptimize([bool]$auto = $false) {
        $rows = @(Get-SelectedRows)
        if (-not $rows.Count) { return }
        $ui.BtnOptimizeText.Text = 'Optimizing...'; $ui.BtnOptimize.IsEnabled = $false
        $win.Dispatcher.Invoke([Action] {}, [Windows.Threading.DispatcherPriority]::Render)
        $before = (Get-ClosedView (Get-State) (Get-SessionProcs)).FreedMB
        $res = Invoke-Optimize ($rows | ForEach-Object { $_.Data }) $auto
        foreach ($r in $rows) { $st.choice.Remove($r.Name); $st.confirmed.Remove($r.Name) }
        $count.from = [double]$before; $count.to = [double]$before + $res.FreedMB; $count.t = 0; $countTimer.Start()
        Update-AppList
        $msg = "Closed $($res.Count) apps and freed about " + (Format-Size $res.FreedMB)
        if ($res.Failed.Count) { $msg += " ($($res.Failed -join ', ') couldn't fully close)" }
        if ($res.Respawned.Count) { $msg = "Closed $($res.Count) apps, freed about " + (Format-Size $res.FreedMB) + ". $($res.Respawned -join ', ') restarted itself - moved to 'Can't be closed'" }
        Invoke-Chime 'optimize'
        Show-Toast $msg $Gly.Bolt
        Update-GameCard
    }
    function Invoke-UiRestore {
        $ui.BtnRestoreText.Text = 'Restoring...'
        $win.Dispatcher.Invoke([Action] {}, [Windows.Threading.DispatcherPriority]::Render)
        $res = Invoke-Restore
        Start-QuietWatch $res.Watch $res.Since
        Invoke-Chime 'restore'
        Show-Toast $(if (-not $res.Reopened) { 'Back to normal' } elseif ($res.Reopened -eq 1) { 'Reopened 1 app quietly in the background' } else { "Reopened $($res.Reopened) apps quietly in the background" }) $Gly.Undo
        Update-AppList
        Update-GameCard
    }
    $ui.BtnOptimize.Add_Click({ try { Invoke-UiOptimize } catch { Write-ErrorLog $_; Show-Toast 'Something went wrong - see headroom-errors.log' $Gly.Warn } })
    $ui.BtnRestore.Add_Click({ try { Invoke-UiRestore } catch { Write-ErrorLog $_; Show-Toast 'Something went wrong - see headroom-errors.log' $Gly.Warn } })
    $ui.BtnRescan.Add_Click({ try { Update-AppList; Show-Toast 'List updated' $Gly.Check } catch { Write-ErrorLog $_ } })

    # ---------------------------------------------------------- game boost
    function New-GameChip([string]$text, $brush) {
        $grid = New-Object Windows.Controls.Grid; $grid.Margin = New-Object Windows.Thickness(0, 0, 6, 6)
        $bg = New-Object Windows.Controls.Border; $bg.CornerRadius = New-Object Windows.CornerRadius(7); $bg.Background = $brush; $bg.Opacity = 0.16
        $tb = New-Object Windows.Controls.TextBlock; $tb.Text = $text; $tb.Foreground = $brush; $tb.FontSize = 11.5; $tb.FontWeight = [Windows.FontWeights]::SemiBold; $tb.Margin = New-Object Windows.Thickness(9, 3, 9, 4)
        [void]$grid.Children.Add($bg); [void]$grid.Children.Add($tb); $grid
    }
    function Update-GameCard {
        $ui.GameChips.Children.Clear()
        if ($st.gameName) {
            $ui.GameName.Text = $st.gameName
            $ui.GameSub.Text = if ($script:GameProfile) { 'Using its own rules' } else { 'Detected and boosted' }; $ui.BtnGameRules.Visibility = 'Visible'
            $ui.GameIcon.Source = $st.gameIcon; $ui.GameGlyph.Visibility = if ($st.gameIcon) { 'Collapsed' } else { 'Visible' }
            $ui.GamePulse.Visibility = 'Visible'
            $ui.GameCard.BorderBrush = $C.GaugeOk
            if (Test-GameRule 'boost') { [void]$ui.GameChips.Children.Add((New-GameChip ([Headroom.Lang]::T('High priority')) $C.Green)) }
            if ((Get-State).powerPrev -or ((Get-ActivePowerGuid) -eq $HighPerfGuid)) { [void]$ui.GameChips.Children.Add((New-GameChip ([Headroom.Lang]::T('High performance power')) $C.Sky)) }
            if ((Get-State).optimized) { [void]$ui.GameChips.Children.Add((New-GameChip ([Headroom.Lang]::T('Apps optimized')) $C.Violet)) }
        } else {
            $ui.GameName.Text = 'No game running'; $ui.BtnGameRules.Visibility = 'Collapsed'
            $ui.GameSub.Text = if ($script:Cfg.autoDetectGames) { 'Start any game - Headroom spots it and boosts it' } else { 'Add your games in Settings to boost them' }
            $ui.GameIcon.Source = $null; $ui.GameGlyph.Visibility = 'Visible'
            $ui.GamePulse.Visibility = 'Collapsed'
            $ui.GameCard.BorderBrush = New-Brush '#232D46'
        }
        Update-Status
        try { Sync-Discord; Sync-Glow; Sync-LightMode } catch { Write-ErrorLog $_ }
    }

    function Update-Games($procs) {
        $games = @(Find-Games $procs)
        $live = @{}
        foreach ($g in $games) {
            $live[$g.Id] = $true
            if ($st.boosted.ContainsKey($g.Id)) { continue }
            $st.boosted[$g.Id] = $true
            if (Test-GameRule 'boost' (Find-GameProfile (Get-ProcPath $g) $g.ProcessName)) { try { $g.PriorityClass = 'High' } catch {} }
        }
        foreach ($k in @($st.boosted.Keys)) { if (-not $live.ContainsKey($k)) { $st.boosted.Remove($k) } }
        $running = $games.Count -gt 0
        if ($running -and -not $script:GameRunning) {
            $script:GameRunning = $true
            $g = $games[0]
            $title = ''; try { $title = $g.MainWindowTitle } catch {}
            $desc = ''; try { $desc = $g.MainModule.FileVersionInfo.FileDescription } catch {}
            $st.gameName = if ($title -and $title.Length -le 40) { $title } elseif ($desc) { $desc } else { $g.ProcessName }
            $st.gameIcon = Get-IconSource (Get-ProcPath $g)
            $st.gamePath = Get-ProcPath $g; $st.gameExe = $g.ProcessName
            $script:GameProfile = Find-GameProfile $st.gamePath $st.gameExe
            [void](Sync-PowerPlan $true)
            try { Register-GameStart $g; Register-OverlayGame $true } catch { Write-ErrorLog $_ }
            if ((Test-GameRule 'optimize') -and -not (Get-State).optimized) {
                Update-AppList
                $st.suppress = $true
                foreach ($k in 'ask', 'other', 'kept') { foreach ($r in $lists[$k]) { $r.Selected = $false } }
                Set-ProfileSelection
                $st.suppress = $false
                Invoke-UiOptimize $true
            }
            Update-GameCard
            Invoke-Chime 'game'
            Show-Toast $(if ($script:GameProfile) { "$($st.gameName) detected - using its own rules" } else { "$($st.gameName) detected - boosted" }) $Gly.Game
        }
        elseif (-not $running -and $script:GameRunning) {
            $script:GameRunning = $false; $script:GameProfile = $null
            $name = $st.gameName; $st.gameName = $null; $st.gameIcon = $null
            [void](Sync-PowerPlan $false)
            try { Register-GameEnd; Register-OverlayGame $false } catch { Write-ErrorLog $_ }
            if ((Get-State).autoOptimized) { Invoke-UiRestore }
            Update-GameCard
            Show-Toast $(if ($gt.closed -ge 1) { "$name closed - you played $(Format-Play $gt.closed)" } else { "$name closed - power plan back to normal" }) $Gly.Check
        }
    }

    # ---------------------------------------------------------- danger zone
    $bloatSafe = & $NewCol; $bloatCare = & $NewCol; $removedCol = & $NewCol
    $ui.ListBloatSafe.ItemsSource = $bloatSafe; $ui.ListBloatCareful.ItemsSource = $bloatCare; $ui.ListRemoved.ItemsSource = $removedCol
    $dz = @{ job = $null; mode = ''; sync = $null; holding = $false; hold = 0.0 }
    $ui.SecBloatSafe.Visibility = 'Collapsed'; $ui.SecBloatCareful.Visibility = 'Collapsed'

    function Update-RemovedList {
        $removedCol.Clear()
        foreach ($r in @($script:Cfg.removedApps)) { if ($r -and $r.name) { $removedCol.Add([pscustomobject]@{ Name = [string]$r.name; Family = [string]$r.family }) } }
        $ui.SecRemoved.Visibility = if ($removedCol.Count) { 'Visible' } else { 'Collapsed' }
    }

    function Update-BloatButtons {
        $n = @(@($bloatSafe) + @($bloatCare) | Where-Object { $_.Selected }).Count
        $ui.BtnBloatRemove.IsEnabled = ($n -gt 0) -and -not $dz.job
        $ui.BloatRemoveText.Text = if ($n) { "Remove $n selected" } else { 'Remove selected' }
    }

    function Start-BloatScan {
        if ($dz.job) { return }
        $bloatSafe.Clear(); $bloatCare.Clear()
        $ui.SecBloatSafe.Visibility = 'Collapsed'; $ui.SecBloatCareful.Visibility = 'Collapsed'; $ui.BloatEmpty.Visibility = 'Collapsed'
        $ui.BloatLoading.Visibility = 'Visible'; $ui.BloatCount.Text = '...'
        $dz.mode = 'scan'
        $dz.job = Start-Worker $BloatScanScript (Join-Path $Here 'bloatware.json')
        $dzTimer.Start(); Update-BloatButtons
    }

    function Complete-BloatScan($found) {
        foreach ($f in @($found)) {
            $row = New-Object Headroom.BloatRow
            $row.Name = $f.Name; $row.About = $f.About; $row.Risk = $f.Risk; $row.Package = $f.Package; $row.Family = $f.Family
            $row.RiskBrush = if ($f.Risk -eq 'safe') { $C.Teal } else { $C.Amber }
            if ($f.Logo) {
                try {
                    $bmp = New-Object Windows.Media.Imaging.BitmapImage
                    $bmp.BeginInit(); $bmp.UriSource = New-Object Uri($f.Logo); $bmp.DecodePixelWidth = 48
                    $bmp.CacheOption = 'OnLoad'; $bmp.EndInit(); $bmp.Freeze(); $row.Icon = $bmp
                } catch {}
            }
            $row.Add_PropertyChanged({ Update-BloatButtons })
            if ($f.Risk -eq 'safe') { $bloatSafe.Add($row) } else { $bloatCare.Add($row) }
        }
        $ui.BloatLoading.Visibility = 'Collapsed'
        $ui.SecBloatSafe.Visibility = if ($bloatSafe.Count) { 'Visible' } else { 'Collapsed' }
        $ui.SecBloatCareful.Visibility = if ($bloatCare.Count) { 'Visible' } else { 'Collapsed' }
        $ui.CountBloatSafe.Text = "$($bloatSafe.Count)"; $ui.CountBloatCareful.Text = "$($bloatCare.Count)"
        $ui.BloatCount.Text = "$($bloatSafe.Count + $bloatCare.Count)"
        $ui.BloatEmpty.Visibility = if ($bloatSafe.Count + $bloatCare.Count) { 'Collapsed' } else { 'Visible' }
        Update-BloatButtons
    }

    function Show-DangerConfirm {
        $picked = @(@($bloatSafe) + @($bloatCare) | Where-Object { $_.Selected })
        if (-not $picked.Count) { return }
        $dz.picked = $picked
        $careful = @($picked | Where-Object { $_.Risk -ne 'safe' } | ForEach-Object { $_.Name })
        $warn = if ($careful.Count) { "Heads up: $($careful -join ', ') " + $(if ($careful.Count -eq 1) { 'is' } else { 'are' }) + " in 'Think twice' - some people use " + $(if ($careful.Count -eq 1) { 'it.' } else { 'them.' }) } else { $null }
        Show-Confirm -Title $(if ($picked.Count -eq 1) { "Remove $($picked[0].Name)?" } else { "Remove $($picked.Count) apps?" }) `
            -Lead "They'll be uninstalled from your Windows account:" -Names @($picked | ForEach-Object { $_.Name }) -Warn $warn `
            -Foot 'Their data and settings for these apps are deleted too. You can reinstall any of them from the Microsoft Store later.' -HoldText 'Hold to remove' -OnConfirm { Start-BloatRemove }
    }

    function Start-BloatRemove {
        $items = @($dz.picked | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Package = $_.Package; Family = $_.Family } })
        $sync = [hashtable]::Synchronized(@{ items = $items; done = 0; current = ''; finished = $false; dryRun = [bool]$env:HEADROOM_DRYRUN; results = [Collections.ArrayList]::Synchronized((New-Object Collections.ArrayList)) })
        $dz.sync = $sync; $dz.mode = 'remove'
        $ui.BloatBusy.Visibility = 'Visible'; $ui.BloatBar.Width = 0; $ui.BloatBusyText.Text = 'Starting...'
        $dz.job = Start-Worker $BloatRemoveScript $sync
        $dzTimer.Start(); Update-BloatButtons
    }

    function Complete-BloatRemove {
        $res = @($dz.sync.results)
        $ok = @($res | Where-Object { $_.Ok }); $bad = @($res | Where-Object { -not $_.Ok })
        $list = New-Object Collections.ArrayList
        foreach ($r in @($script:Cfg.removedApps)) { if ($r -and $r.name) { [void]$list.Add($r) } }
        foreach ($r in $ok) { if (-not @($list | Where-Object { $_.family -eq $r.Family }).Count) { [void]$list.Add([pscustomobject]@{ name = $r.Name; family = $r.Family; date = (Get-Date -Format 'yyyy-MM-dd') }) } }
        $script:Cfg.removedApps = [object[]]$list.ToArray(); Save-Config
        foreach ($r in $bad) { Write-ErrorLog ("Couldn't remove $($r.Name): $($r.Error)") }
        $ui.BloatBusy.Visibility = 'Collapsed'
        $msg = "Removed $($ok.Count) app" + $(if ($ok.Count -ne 1) { 's' } else { '' })
        if ($bad.Count) { $msg += ". Windows wouldn't remove: $(($bad | ForEach-Object { $_.Name }) -join ', ')" }
        Show-Toast $msg $(if ($bad.Count) { $Gly.Warn } else { $Gly.Check })
        Update-RemovedList
        $dz.mode = ''; Start-BloatScan
    }

    $dzTimer = New-Object Windows.Threading.DispatcherTimer
    $dzTimer.Interval = [TimeSpan]::FromMilliseconds(150)
    $dzTimer.Add_Tick({
        try {
            if ($dz.mode -eq 'remove' -and $dz.sync) {
                $total = [math]::Max(1, $dz.sync.items.Count)
                $ui.BloatBusyText.Text = "Removing $($dz.sync.current)...  ($($dz.sync.done) of $total done)"
                $ui.BloatBar.Width = [math]::Max(0, ($ui.BloatBusy.ActualWidth - 34)) * ($dz.sync.done / $total)
            }
            if (-not $dz.job -or -not $dz.job.Handle.IsCompleted) { return }
            $out = $null
            try { $out = $dz.job.PS.EndInvoke($dz.job.Handle) } catch { Write-ErrorLog $_ }
            Stop-Worker $dz.job; $dz.job = $null; $dzTimer.Stop()
            if ($dz.mode -eq 'scan') { $dz.mode = ''; Complete-BloatScan $out }
            elseif ($dz.mode -eq 'remove') { Complete-BloatRemove }
        } catch { Write-ErrorLog $_ }
    })

    # hold-to-confirm: 1.2 s of holding fills the button, letting go early cancels
    $holdTimer = New-Object Windows.Threading.DispatcherTimer
    $holdTimer.Interval = [TimeSpan]::FromMilliseconds(16)
    $holdTimer.Add_Tick({
        try {
            if ($dz.holding) { $dz.hold = [math]::Min(1.0, $dz.hold + 0.016 / 1.2) } else { $dz.hold = [math]::Max(0.0, $dz.hold - 0.06) }
            $ui.HoldScale.ScaleX = $dz.hold
            if ($dz.hold -ge 1.0) { $dz.holding = $false; $holdTimer.Stop(); $ui.HoldText.Text = 'Working...'; $ui.DangerOverlay.Visibility = 'Collapsed'; & $dz.onConfirm }
            elseif (-not $dz.holding -and $dz.hold -le 0) { $holdTimer.Stop(); $ui.HoldText.Text = $dz.holdText }
        } catch { Write-ErrorLog $_ }
    })
    $ui.HoldBtn.Add_MouseLeftButtonDown({ $dz.holding = $true; $ui.HoldBtn.CaptureMouse() | Out-Null; $ui.HoldText.Text = 'Keep holding...'; $holdTimer.Start() })

    # Shared confirmation dialog: lists what will happen, then needs a 1.2 s press-and-hold.
    function Show-Confirm([string]$Title, [string]$Lead, [string[]]$Names, [string]$Foot, [string]$Warn, [string]$HoldText = 'Hold to confirm', [scriptblock]$OnConfirm) {
        $ui.DangerTitle.Text = $Title; $ui.DangerLead.Text = $Lead; $ui.DangerFoot.Text = $Foot
        $ui.DangerNames.ItemsSource = $Names
        $ui.DangerWarn.Text = $Warn; $ui.DangerWarn.Visibility = if ($Warn) { 'Visible' } else { 'Collapsed' }
        $dz.holdText = $HoldText; $ui.HoldText.Text = $HoldText; $dz.onConfirm = $OnConfirm
        $dz.hold = 0.0; $ui.HoldScale.ScaleX = 0
        $ui.DangerOverlay.Visibility = 'Visible'
    }
    $ui.HoldBtn.Add_MouseLeftButtonUp({ $dz.holding = $false; $ui.HoldBtn.ReleaseMouseCapture() })
    $ui.HoldBtn.Add_LostMouseCapture({ $dz.holding = $false })
    $ui.BtnDangerCancel.Add_Click({ $dz.holding = $false; $ui.DangerOverlay.Visibility = 'Collapsed' })

    $ui.BtnBloatSafe.Add_Click({ foreach ($r in $bloatSafe) { $r.Selected = $true } })
    $ui.BtnBloatNone.Add_Click({ foreach ($r in @(@($bloatSafe) + @($bloatCare))) { $r.Selected = $false } })
    $ui.BtnBloatScan.Add_Click({ Start-BloatScan })
    $ui.BtnBloatRemove.Add_Click({ Show-DangerConfirm })
    $ui.ListRemoved.AddHandler([Windows.Controls.Button]::ClickEvent, [Windows.RoutedEventHandler]{
        param($s, $e)
        try { $r = $e.OriginalSource.Tag; if ($r -and $r.Family) { Start-Process "ms-windows-store://pdp/?PFN=$($r.Family)" } } catch { Write-ErrorLog $_ }
    })
    Update-RemovedList

    # ---------------------------------------------------------- games, cleanup, health, overlay, themes, updates
    . (Join-Path $Here 'Headroom.Features.ps1')
    . (Join-Path $Here 'Headroom.More.ps1')

    # ---------------------------------------------------------- live tick
    $tick = New-Object Windows.Threading.DispatcherTimer
    $tick.Interval = [TimeSpan]::FromSeconds(2)
    # Visible: refresh every 2 s. In the background: only watch for games, every 4 s,
    # and hand unused memory back to Windows about once a minute.
    $bg = @{ ticks = 0 }
    $tick.Add_Tick({
        try {
            $procs = Get-SessionProcs
            $shown = $win.IsVisible -and $win.WindowState -ne 'Minimized'
            if ($shown) {
                $tick.Interval = [TimeSpan]::FromSeconds(2)
                Update-CpuSample $procs
                Update-Games $procs
                Update-Gauges
                Update-ReopenedApps $procs
                $now = Get-State; $view = Get-ClosedView $now $procs
                if ($st.closedKey -ne "$($now.optimized)|$($view.Count)|$($view.CanRestore)") { Update-Hero }
                if ($ui.AppsPage.Visibility -eq 'Visible') { Update-RowNumbers $procs }
            } else {
                $tick.Interval = [TimeSpan]::FromSeconds(4)
                $script:CpuPrev = $null
                Update-Games $procs
                Update-ReopenedApps $procs
                $bg.ticks++
                if ($bg.ticks % 15 -eq 0) { [Headroom.Win32]::TrimMemory() }
            }
        } catch { Write-ErrorLog $_ }
    })

    # Another launch asked us to show the window (only one copy of Headroom runs).
    $showTimer = New-Object Windows.Threading.DispatcherTimer
    $showTimer.Interval = [TimeSpan]::FromMilliseconds(300)
    $showTimer.Add_Tick({
        try {
            if ($script:ShowEvent -and $script:ShowEvent.WaitOne(0)) { Show-Main }
            if ($env:HEADROOM_TEST_QUIT -and (Test-Path $env:HEADROOM_TEST_QUIT)) { Exit-Headroom }   # test hook
        } catch { Write-ErrorLog $_ }
    })

    function Send-ToBackground {
        $win.Hide(); $animTimer.Stop(); $bg.ticks = 0
        [Headroom.Win32]::TrimMemory()
    }

    # ---------------------------------------------------------- settings page
    $games = & $NewCol; foreach ($g in $script:Cfg.games) { $games.Add([string]$g) }
    $ui.GamesList.ItemsSource = $games
    $running = & $NewCol; $ui.RunningList.ItemsSource = $running
    $rules = & $NewCol
    foreach ($a in $script:Cfg.apps) { if ($a.name -eq 'System helpers') { continue }; $r = New-Object Headroom.RuleRow; $r.Name = $a.name; $r.Why = $a.why; $r.Type = $a.type; $rules.Add($r) }
    $ui.RulesList.ItemsSource = $rules
    $mem = & $NewCol; $ui.MemList.ItemsSource = $mem

    function Update-MemList {
        $mem.Clear()
        foreach ($k in @(@('alwaysKeep', 'always keep open'), @('alwaysClose', 'always close'), @('reopenedDuringGame', 'ask first (reopened)'))) {
            foreach ($n in @($script:Cfg.($k[0]))) { if ($n) { $m = New-Object Headroom.MemRow; $m.Name = $n; $m.Kind = $k[0]; $m.KindText = $k[1]; $mem.Add($m) } }
        }
        $ui.MemEmpty.Visibility = if ($mem.Count) { 'Collapsed' } else { 'Visible' }
    }
    function Update-RunningSuggestions {
        $running.Clear()
        $skip = @{}; foreach ($a in $script:Cfg.apps) { foreach ($p in $a.processes) { $skip[$p.ToLower()] = $true } }
        foreach ($g in $games) { $skip[$g.ToLower()] = $true }
        Get-SessionProcs | Where-Object {
            -not $skip.ContainsKey($_.ProcessName.ToLower()) -and ($_.MainWindowTitle) -and
            ((Get-ProcPath $_) -notmatch '\\Windows\\|\\WindowsApps\\|\\Claude-Data\\|^$')
        } |
            Sort-Object ProcessName -Unique | ForEach-Object { $running.Add($_.ProcessName) }
    }
    function Save-Games { $script:Cfg.games = @($games | ForEach-Object { $_ }); Save-Config }
    function Add-Game([string]$n) {
        $n = ($n.Trim() -replace '(?i)\.exe$', '')
        if ($n -and -not ($games -contains $n)) { $games.Add($n); Save-Games; Update-RunningSuggestions; Show-Toast "$n added to your games" $Gly.Game }
    }

    $ui.SetAutoDetect.IsChecked = [bool]$script:Cfg.autoDetectGames
    $ui.SetBoost.IsChecked = [bool]$script:Cfg.boostGames
    $ui.SetGamePower.IsChecked = [bool]$script:Cfg.gamePowerPlan
    $ui.SetAutoOptimize.IsChecked = [bool]$script:Cfg.autoOptimizeOnGame
    $ui.SetOptPower.IsChecked = [bool]$script:Cfg.optimizeUsesPowerPlan
    $ui.SetTray.IsChecked = [bool]$script:Cfg.closeToTray
    $ui.SetRestartRemind.IsChecked = [bool]$script:Cfg.restartReminder
    $runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
    if ($isExe) {
        $runVal = (Get-ItemProperty $runKey -Name 'Headroom' -ErrorAction SilentlyContinue).Headroom
        $ui.SetStartup.IsChecked = [bool]$runVal
        # Headroom.exe was moved since "Start with Windows" was switched on: point Windows at where it is now
        $runWant = "`"$env:HEADROOM_EXE`" --tray"
        if ($runVal -and $runVal -ne $runWant) { try { Set-ItemProperty $runKey -Name 'Headroom' -Value $runWant } catch { Write-ErrorLog $_ } }
    }
    else { $ui.SetStartup.Visibility = 'Collapsed' }

    $settingSwitches = @{ SetAutoDetect = 'autoDetectGames'; SetBoost = 'boostGames'; SetGamePower = 'gamePowerPlan'
                          SetAutoOptimize = 'autoOptimizeOnGame'; SetOptPower = 'optimizeUsesPowerPlan'; SetTray = 'closeToTray'
                          SetRestartRemind = 'restartReminder' }
    foreach ($kv in $settingSwitches.GetEnumerator()) {
        $ui[$kv.Key].Tag = $kv.Value
        $ui[$kv.Key].Add_Click({
            try {
                $key = [string]$this.Tag
                $script:Cfg.$key = [bool]$this.IsChecked; Save-Config
                if ($key -in 'gamePowerPlan', 'optimizeUsesPowerPlan') { [void](Sync-PowerPlan $script:GameRunning); Update-GameCard }
                if ($key -eq 'autoDetectGames') { Update-GameCard }
            } catch { Write-ErrorLog $_ }
        })
    }
    $ui.BtnBoostReset.Add_Click({
        try {
            foreach ($kv in @{ SetAutoDetect = 'autoDetectGames'; SetBoost = 'boostGames'; SetGamePower = 'gamePowerPlan'; SetAutoOptimize = 'autoOptimizeOnGame' }.GetEnumerator()) {
                $script:Cfg.($kv.Value) = [bool]$ConfigDefaults[$kv.Value]; $ui[$kv.Key].IsChecked = [bool]$ConfigDefaults[$kv.Value]
            }
            Save-Config; [void](Sync-PowerPlan $script:GameRunning); Update-GameCard
            Show-Toast 'Game boost switches are back to normal' $Gly.Undo
        } catch { Write-ErrorLog $_ }
    })
    $ui.SetStartup.Add_Click({
        try {
            if ($ui.SetStartup.IsChecked) { Set-ItemProperty $runKey -Name 'Headroom' -Value "`"$env:HEADROOM_EXE`" --tray"; Show-Toast 'Headroom will start with Windows' $Gly.Check }
            else { Remove-ItemProperty $runKey -Name 'Headroom' -ErrorAction SilentlyContinue; Show-Toast 'Headroom won''t start with Windows' $Gly.Check }
        } catch { Write-ErrorLog $_ }
    })

    $ui.GamesList.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler] {
        param($s, $e)
        $n = $e.OriginalSource.Tag
        if ($n) { [void]$games.Remove($n); Save-Games; Update-RunningSuggestions }
    })
    $ui.RunningList.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler] {
        param($s, $e) if ($e.OriginalSource.Tag) { Add-Game ([string]$e.OriginalSource.Tag) }
    })
    $ui.BtnAddGame.Add_Click({ Add-Game $ui.GameInput.Text; $ui.GameInput.Text = '' })
    $ui.GameInput.Add_KeyDown({ param($s, $e) if ($e.Key -eq 'Return') { Add-Game $ui.GameInput.Text; $ui.GameInput.Text = '' } })
    $ui.BtnBrowseGame.Add_Click({
        $dlg = New-Object Microsoft.Win32.OpenFileDialog; $dlg.Filter = 'Programs (*.exe)|*.exe'; $dlg.Title = 'Pick your game'
        if ($dlg.ShowDialog($win)) { Add-Game ([IO.Path]::GetFileNameWithoutExtension($dlg.FileName)) }
    })
    $ui.RulesList.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler] {
        param($s, $e)
        try {
            $r = $e.OriginalSource.DataContext
            if ($r -isnot [Headroom.RuleRow]) { return }
            foreach ($a in $script:Cfg.apps) { if ($a.name -eq $r.Name) { $a.type = $r.Type } }
            Save-Config
        } catch { Write-ErrorLog $_ }
    })
    $ui.MemList.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler] {
        param($s, $e)
        $m = $e.OriginalSource.Tag
        if ($m -is [Headroom.MemRow]) { $script:Cfg.($m.Kind) = @($script:Cfg.($m.Kind) | Where-Object { $_ -ne $m.Name }); Save-Config; Update-MemList }
    })
    $ui.BtnForgetAll.Add_Click({ $script:Cfg.alwaysKeep = @(); $script:Cfg.alwaysClose = @(); $script:Cfg.reopenedDuringGame = @(); Save-Config; Update-MemList; Show-Toast 'Forgot all remembered choices' $Gly.Check })
    $ui.BtnOpenFile.Add_Click({ Start-Process notepad.exe $ConfigPath })

    # ---------------------------------------------------------- navigation & chrome
    function Show-Page([string]$name) {
        foreach ($p in 'AppsPage', 'GamesPage', 'CleanupPage', 'HealthPage', 'SettingsPage', 'DangerPage') { $ui[$p].Visibility = if ($p -eq $name) { 'Visible' } else { 'Collapsed' } }
        $ui.HeroRow.Visibility = if ($name -eq 'AppsPage') { 'Visible' } else { 'Collapsed' }
    }
    $ui.NavApps.Add_Checked({ Show-Page 'AppsPage'; try { Update-AppList } catch { Write-ErrorLog $_ } })
    $ui.NavSettings.Add_Checked({ Show-Page 'SettingsPage'; Update-MemList; Update-RunningSuggestions })
    $ui.NavDanger.Add_Checked({ Show-Page 'DangerPage'; Start-BloatScan })
    try { Open-StartPage } catch { Write-ErrorLog $_ }

    $ui.BtnMin.Add_Click({ $win.WindowState = 'Minimized' })
    $ui.BtnMax.Add_Click({ $win.WindowState = if ($win.WindowState -eq 'Maximized') { 'Normal' } else { 'Maximized' } })
    $ui.BtnClose.Add_Click({ $win.Close() })
    $win.Add_StateChanged({
        $ui.Root.Margin = New-Object Windows.Thickness($(if ($win.WindowState -eq 'Maximized') { 7 } else { 0 }))
        $ui.BtnMax.Content = if ($win.WindowState -eq 'Maximized') { $Gly.Unmax } else { $Gly.Max }
    })

    function Show-Main {
        $win.Show()
        if ($win.WindowState -eq 'Minimized') { $win.WindowState = 'Normal' }
        $win.Activate(); $win.Topmost = $true; $win.Topmost = $false
        if (((Get-Date) - $st.lastScan).TotalSeconds -gt 10) { try { Update-AppList } catch { Write-ErrorLog $_ } }
    }
    function Exit-Headroom {
        $st.quitting = $true
        try { $script:GameRunning = $false; [void](Sync-PowerPlan $false) } catch {}
        try { Register-GameEnd } catch {}
        try { if ($script:Discord) { $script:Discord.Close() } } catch {}
        try { if ($script:HotkeyHwnd) { [void][Headroom.Hotkey]::UnregisterHotKey($script:HotkeyHwnd, 0x4852) }; if ($script:OverlayWin) { $script:OverlayWin.Close() } } catch {}
        if ($script:TrayIcon) { $script:TrayIcon.Visible = $false; $script:TrayIcon.Dispose() }
        $script:App.Shutdown()
    }
    $win.Add_Closing({
        param($s, $e)
        if ($st.quitting) { return }
        if ($script:Cfg.closeToTray) {
            $e.Cancel = $true; Send-ToBackground
            if (-not $st.trayTipShown) { $st.trayTipShown = $true; $script:TrayIcon.ShowBalloonTip(4000, 'Headroom is still running in the background', 'It keeps watching for games. Click the tray icon to open it, or right-click it to quit.', 'None') }
        } else { Exit-Headroom }
    })

    # ---------------------------------------------------------- tray
    $trayIco = $null
    try { if ($isExe) { $trayIco = [System.Drawing.Icon]::ExtractAssociatedIcon($env:HEADROOM_EXE) } elseif (Test-Path (Join-Path $Here 'build\Headroom.ico')) { $trayIco = New-Object System.Drawing.Icon((Join-Path $Here 'build\Headroom.ico'), 16, 16) } } catch {}
    if (-not $trayIco) { $trayIco = [System.Drawing.SystemIcons]::Application }
    $script:TrayIcon = New-Object System.Windows.Forms.NotifyIcon
    $script:TrayIcon.Icon = $trayIco; $script:TrayIcon.Text = 'Headroom'; $script:TrayIcon.Visible = $true
    $menu = New-Object System.Windows.Forms.ContextMenuStrip
    [void]$menu.Items.Add([Headroom.Lang]::T('Open Headroom'), $null, { Show-Main })
    [void]$menu.Items.Add([Headroom.Lang]::T('Optimize now'), $null, { try { if (-not $lists.suggest.Count) { Update-AppList }; Invoke-UiOptimize } catch { Write-ErrorLog $_ } })
    [void]$menu.Items.Add([Headroom.Lang]::T('Restore apps'), $null, { try { if ((Get-State).optimized) { Invoke-UiRestore } } catch { Write-ErrorLog $_ } })
    [void]$menu.Items.Add('-')
    [void]$menu.Items.Add([Headroom.Lang]::T('Quit'), $null, { Exit-Headroom })
    $menu.Add_Opening({ try { Update-TrayFavorites $menu } catch { Write-ErrorLog $_ } })
    $script:TrayIcon.ContextMenuStrip = $menu
    $script:TrayIcon.Add_MouseClick({ param($s, $e) if ($e.Button -eq 'Left') { Show-Main } })
    $script:TrayIcon.Add_BalloonTipClicked({ Show-Main })

    # ---------------------------------------------------------- start
    $script:App = New-Object Windows.Application
    $script:App.ShutdownMode = 'OnExplicitShutdown'
    $script:App.Add_DispatcherUnhandledException({ param($s, $e) Write-ErrorLog $e.Exception; $e.Handled = $true })

    $win.Add_ContentRendered({
        try {
            Update-Gauges; Update-AppList; Update-GameCard
            if ($env:HEADROOM_SNAPSHOT) { Start-SnapshotTest }
        } catch { Write-ErrorLog $_ }
    })

    # test hook: saves pictures of each screen, then quits
    function Save-Snap([string]$name) {
        $win.UpdateLayout()
        $rtb = New-Object Windows.Media.Imaging.RenderTargetBitmap([int]$ui.Root.ActualWidth, [int]$ui.Root.ActualHeight, 96, 96, [Windows.Media.PixelFormats]::Pbgra32)
        $rtb.Render($ui.Root)
        $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder; $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($rtb))
        $fs = [IO.File]::Create((Join-Path $env:HEADROOM_SNAPSHOT "$name.png")); $enc.Save($fs); $fs.Close()
    }
    function Start-SnapshotTest {
        $script:SnapStep = if ($env:HEADROOM_SNAPFROM) { [int]$env:HEADROOM_SNAPFROM } else { 0 }
        $snapTimer = New-Object Windows.Threading.DispatcherTimer
        $snapTimer.Interval = [TimeSpan]::FromMilliseconds(1300)
        $snapTimer.Add_Tick({
            try {
                switch ($script:SnapStep) {
                    0 { Save-Snap 'main' }
                    1 { $r = @($lists.ask | Where-Object { $_.Name -eq 'Discord' })[0]; if (-not $r) { $r = @($lists.ask)[0] }; if ($r) { $cb = $null; Show-Ask $r } }
                    2 { Save-Snap 'ask'; Close-Ask 'keep'; Show-Toast 'Closed 9 apps and freed about 2.4 GB' $Gly.Bolt }
                    3 { Save-Snap 'toast'; $ui.NavSettings.IsChecked = $true }
                    4 { Save-Snap 'settings'; $ui.SettingsPage.ScrollToVerticalOffset(820) }
                    5 { Save-Snap 'settings2'; $ui.NavDanger.IsChecked = $true }
                    8 { Save-Snap 'danger'; if ($env:HEADROOM_DRYRUN) { foreach ($r in $bloatSafe) { $r.Selected = $true }; $bloatCare[0].Selected = $true; Show-DangerConfirm } }
                    9 { if ($env:HEADROOM_DRYRUN) { Save-Snap 'confirm'; $dz.hold = 0.55; $dz.holding = $true; $holdTimer.Start() } }
                    10 { if ($env:HEADROOM_DRYRUN) { Save-Snap 'removing' } }
                    { $_ -in 6, 7, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20 } { }
                    21 { Save-Snap 'removed'; $ui.NavHealth.IsChecked = $true }
                    26 { Save-Snap 'health'; $ui.NavCleanup.IsChecked = $true }
                    30 { Save-Snap 'cleanup'; $ui.NavSettings.IsChecked = $true; $ui.SettingsPage.ScrollToEnd(); Show-Overlay $true }
                    33 { Save-Snap 'settings3'; $ow = $script:OverlayWin; $ow.UpdateLayout(); $rtb = New-Object Windows.Media.Imaging.RenderTargetBitmap([int]$ow.ActualWidth, [int]$ow.ActualHeight, 96, 96, [Windows.Media.PixelFormats]::Pbgra32); $rtb.Render($ow.Content); $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder; $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($rtb)); $fs = [IO.File]::Create((Join-Path $env:HEADROOM_SNAPSHOT 'overlay.png')); $enc.Save($fs); $fs.Close(); Show-Overlay $false; $ui.NavGames.IsChecked = $true }
                    56 { if ($gm.job -and $script:SnapWait++ -lt 150) { $script:SnapStep-- } else { Save-Snap 'games'; $ui.SortSize.IsChecked = $true } }
                    57 { Save-Snap 'games2'; $lastGrp = @($gameCol)[-1]; if ($lastGrp) { $ui.GameSearch.Text = @($lastGrp.Data)[0].Title } }
                    58 { Save-Snap 'games-search'; "groups=$(@($gameCol | ForEach-Object { $_.Title + ' (' + @($_.Data).Count + ')' }) -join ' | ')" | Set-Content (Join-Path $env:HEADROOM_SNAPSHOT 'games-groups.txt'); $ui.GameSearch.Text = ''; $ui.NavHealth.IsChecked = $true }
                    62 { Save-Snap 'health2'; Invoke-RestartReminder $true }
                    63 { Save-Snap 'restart'; Show-News '2.4.0' $true }
                    64 { Save-Snap 'whatsnew'; $ui.NewsOverlay.Visibility = 'Collapsed'; $ui.NavSettings.IsChecked = $true; $ui.SetRestartRemind.BringIntoView() }
                    65 { Save-Snap 'settings-restart'; $ui.BtnWhatsNew.BringIntoView() }
                    66 { Save-Snap 'settings-help'; $ui.NavCleanup.IsChecked = $true; $ui.TabLarge.IsChecked = $true; $ui.Min250.IsChecked = $true; $cl.folder = "$env:SystemDrive\"; Show-CleanTab 'large'; $script:SnapWait = 0; Start-FileScan }
                    67 {
                        if ($cl.job -and $script:SnapWait++ -lt 150) { $script:SnapStep-- }
                        else {
                            Save-Snap 'cleanup-large'
                            $bad = @($largeCol | Where-Object { Test-ProtectedFile $_.Path })
                            "listed=$($largeCol.Count) protected=$($bad.Count) scanned=$($cl.sync.scanned) top=$(@($largeCol | Select-Object -First 5 | ForEach-Object { $_.Path }) -join ' | ')" | Set-Content (Join-Path $env:HEADROOM_SNAPSHOT 'protect-check.txt')
                        }
                    }
                    68 { $ui.NavSettings.IsChecked = $true; $ui.SettingsPage.ScrollToEnd(); $up.manual = $false; Complete-UpdateCheck ([pscustomobject]@{ Ok = $true; Tag = 'v9.9.9'; Name = 'Headroom 9.9 - Test Drive'; Notes = ([IO.File]::ReadAllText((Join-Path $Here 'whats-new.txt')) + "`r`n`r`n# Small fixes`r`n- Plain bullet with no bold, long enough to wrap onto a second line in the card so we can see how it looks."); Page = 'https://github.com'; Url = 'https://github.com'; Size = 1; Digest = '' }) }
                    69 { Save-Snap 'update' }
                    70 { $ui.UpdateOverlay.Visibility = 'Collapsed' }
                    71 { Save-Snap 'update-about' }
                    72 { $ui.UpdateOverlay.Visibility = 'Collapsed'; $ui.NewsOverlay.Visibility = 'Collapsed'; $script:Cfg.nickname = 'Alex'; $ui.SetNickname.Text = 'Alex'; $ui.NavApps.IsChecked = $true; Update-Greeting; Update-Tip }
                    73 { Save-Snap 'apps-greeting'; $ui.NavHealth.IsChecked = $true; Show-Share; $script:SnapWait = 0 }
                    74 { if (($sh.specsJob -or $hl.job -or $nt.job) -and $script:SnapWait++ -lt 60) { $script:SnapStep-- } else { Update-ShareCard } }
                    75 { Save-Snap 'share'; Start-Bench; $script:SnapWait = 0 }
                    76 { if ($sh.job -and $script:SnapWait++ -lt 40) { if ($script:SnapWait -eq 6) { Save-Snap 'share-running' }; $script:SnapStep-- } }
                    77 { Save-Snap 'share-bench'; $ui.BtnShareCopy.RaiseEvent((New-Object Windows.RoutedEventArgs([Windows.Controls.Primitives.ButtonBase]::ClickEvent))); "score=$($script:Cfg.benchScore) parts=$($script:Cfg.benchParts) specs=$($sh.specs | ConvertTo-Json -Compress)" | Set-Content (Join-Path $env:HEADROOM_SNAPSHOT 'bench.txt') }
                    78 { $ui.ShareOverlay.Visibility = 'Collapsed'; Start-Tour }
                    { $_ -ge 79 -and $_ -le 89 } { Save-Snap "tour$($tr.i + 1)"; Move-Tour 1 }
                    90 { Save-Snap 'after-tour'; $ui.NavSettings.IsChecked = $true }
                    91 { $ui.SetShowTips.BringIntoView() }
                    92 { Save-Snap 'settings-you'; $ui.BtnTourAgain.BringIntoView() }
                    93 { Save-Snap 'settings-help2' }
                    94 { $ui.NavSettings.IsChecked = $true; Open-ThemeMaker $null }
                    95 { Save-Snap 'look-maker'; $ui.ThemeHex.Text = 'FF0080'; $ui.ThemeName.Text = 'Pinky'; $ui.BtnThemeSave.RaiseEvent((New-Object Windows.RoutedEventArgs([Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
                    96 { Save-Snap 'look-saved'; $ui.ThemeCodeBox.Text = 'hr-Sun_set!-FB7185-FDBA74-FDE047'; $ui.BtnThemeAdd.RaiseEvent((New-Object Windows.RoutedEventArgs([Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
                    97 {
                        Save-Snap 'look-added'
                        "accent=$($script:Cfg.accent) custom=$(@($script:Cfg.customThemes | ForEach-Object { $_.key + ':' + $_.name + ':' + ($_.colors -join ',') }) -join ' | ') code=$(Get-ThemeCode $script:Cfg.accent) aurora=$(Get-ThemeCode 'aurora') bad=$([bool](Read-ThemeCode 'hello'))" | Set-Content (Join-Path $env:HEADROOM_SNAPSHOT 'themes.txt')
                        $ui.LkCr_square.IsChecked = $true; $ui.LkTx_large.IsChecked = $true; $ui.LkFn_sporty.IsChecked = $true; $ui.LkGa_dial.IsChecked = $true
                    }
                    98 { Save-Snap 'look-style'; $ui.NavApps.IsChecked = $true }
                    99 { Save-Snap 'apps-style'; $ui.LkCr_round.IsChecked = $true; $ui.LkTx_larger.IsChecked = $true; $ui.LkFn_techy.IsChecked = $true; $ui.LkGa_thin.IsChecked = $true; $ui.LkAn_off.IsChecked = $true }
                    100 { Save-Snap 'apps-style2'; $ui.LkFn_comic.IsChecked = $true; $ui.LkTx_small.IsChecked = $true; $ui.NavSettings.IsChecked = $true; $ui.ThemesList.BringIntoView() }
                    101 { Save-Snap 'look-style2'; $ui.BtnThemeDelete.RaiseEvent((New-Object Windows.RoutedEventArgs([Windows.Controls.Primitives.ButtonBase]::ClickEvent))); $ui.BtnLookReset.RaiseEvent((New-Object Windows.RoutedEventArgs([Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
                    102 { Save-Snap 'look-reset'; "after: accent=$($script:Cfg.accent) custom=$(@($script:Cfg.customThemes).Count) corners=$($script:Cfg.corners) font=$($script:Cfg.font) anim=$($script:Cfg.animSpeed)" | Add-Content (Join-Path $env:HEADROOM_SNAPSHOT 'themes.txt') }
                    103 { $ui.NavSettings.IsChecked = $true; $ui.SettingsSearch.Text = 'tabs' }
                    104 { Save-Snap 'settings-search'; $ui.SettingsSearch.Text = 'zzzz' }
                    105 { Save-Snap 'settings-search-none'; $ui.SettingsSearch.Text = ''; $ui.TabsCard.BringIntoView() }
                    106 { Save-Snap 'tabs-card'; Move-Tab 'danger' -1; Move-Tab 'danger' -1; Move-Tab 'games' -1; Set-TabShown 'cleanup' $false; $ui.StPg_health.IsChecked = $true; $ui.TabsCard.BringIntoView() }
                    107 { Save-Snap 'tabs-changed'; "order=$(@(Get-TabOrder) -join ',') hidden=$(@($script:Cfg.hiddenTabs) -join ',') start=$($script:Cfg.startPage) nav=$(@($ui.NavBar.Children | ForEach-Object { $_.Name + ':' + $_.Visibility }) -join ',')" | Set-Content (Join-Path $env:HEADROOM_SNAPSHOT 'rearranged.txt'); Start-Tour }
                    108 { Save-Snap 'tour-tabs'; "tour steps=$($tr.steps.Count) of $($TourSteps.Count)" | Add-Content (Join-Path $env:HEADROOM_SNAPSHOT 'rearranged.txt'); Stop-Tour; $ui.NavApps.IsChecked = $true; Open-StartPage }
                    109 { Save-Snap 'startpage'; "start=$(Get-StartTab) healthChecked=$($ui.NavHealth.IsChecked)" | Add-Content (Join-Path $env:HEADROOM_SNAPSHOT 'rearranged.txt'); Set-TabShown 'health' $false; "after hiding health: start=$(Get-StartTab) settingsChecked=$($ui.NavSettings.IsChecked)" | Add-Content (Join-Path $env:HEADROOM_SNAPSHOT 'rearranged.txt'); $ui.TabsCard.BringIntoView() }
                    110 { Save-Snap 'tabs-hidden2'; $ui.BtnTabsReset.RaiseEvent((New-Object Windows.RoutedEventArgs([Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
                    111 { Save-Snap 'tabs-reset'; "reset: order=$(@(Get-TabOrder) -join ',') hidden=$(@($script:Cfg.hiddenTabs).Count) start=$($script:Cfg.startPage)" | Add-Content (Join-Path $env:HEADROOM_SNAPSHOT 'rearranged.txt'); $ui.NavGames.IsChecked = $true; $ui.GcSz_small.IsChecked = $true }
                    112 { Save-Snap 'games-compact'; $ui.GcSz_big.IsChecked = $true }
                    113 {
                        Save-Snap 'games-big'; $ui.GcSz_normal.IsChecked = $true
                        $script:SnapHid = @(@(@($gameCol)[0].Data) | Select-Object -First 2 | ForEach-Object { $_.Title })
                        $before = $ui.GamesCount.Text
                        foreach ($nm in $script:SnapHid) { Set-GameHidden $nm $true }
                        "hid=$($script:SnapHid -join ' | ') count before=$before after=$($ui.GamesCount.Text) link=$($ui.BtnGamesHidden.Content) size=$($script:Cfg.gameCardSize)" | Add-Content (Join-Path $env:HEADROOM_SNAPSHOT 'rearranged.txt')
                    }
                    114 { Save-Snap 'games-hidden'; $ui.BtnGamesHidden.RaiseEvent((New-Object Windows.RoutedEventArgs([Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
                    115 { Save-Snap 'settings-games'; if ($script:SnapHid) { Set-GameHidden $script:SnapHid[0] $false }; "unhid one: hidden=$(@($script:Cfg.hiddenGames) -join ' | ')" | Add-Content (Join-Path $env:HEADROOM_SNAPSHOT 'rearranged.txt'); $ui.BtnGamesSetReset.RaiseEvent((New-Object Windows.RoutedEventArgs([Windows.Controls.Primitives.ButtonBase]::ClickEvent))); $ui.NavGames.IsChecked = $true }
                    116 {
                        Save-Snap 'games-reset'
                        $script:Cfg.boostGames = $false; $ui.SetBoost.IsChecked = $false; $script:Cfg.overlayCorner = 'BL'; $ui.OvBL.IsChecked = $true; $script:Cfg.overlayAuto = $false
                        $ui.BtnBoostReset.RaiseEvent((New-Object Windows.RoutedEventArgs([Windows.Controls.Primitives.ButtonBase]::ClickEvent))); $ui.BtnOverlayReset.RaiseEvent((New-Object Windows.RoutedEventArgs([Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
                        "resets: hiddenGames=$(@($script:Cfg.hiddenGames).Count) size=$($script:Cfg.gameCardSize) boost=$($script:Cfg.boostGames) boostSwitch=$($ui.SetBoost.IsChecked) corner=$($script:Cfg.overlayCorner) overlayAuto=$($script:Cfg.overlayAuto) startMenu=$($script:Cfg.startMenu)" | Add-Content (Join-Path $env:HEADROOM_SNAPSHOT 'rearranged.txt')
                        $ui.NavSettings.IsChecked = $true; $ui.SettingsSearch.Text = 'overlay'
                    }
                    117 { Save-Snap 'settings-search2'; $ui.SettingsSearch.Text = '' }
                    118 {
                        $ui.NavApps.IsChecked = $true; $s = Get-State; $s.optimized = $true; $s.session = Get-SessionStamp
                        $s.closed = @(foreach ($nm in 'SnapOne', 'SnapTwo', 'SnapHelper', 'explorer') { [pscustomobject]@{ name = $nm; type = 'suggest'; relaunch = ($nm -ne 'SnapHelper'); launch = $(if ($nm -ne 'SnapHelper') { '"C:\none.exe"' } else { $null }); processes = @($nm); ramMB = 500 } })
                        Save-State $s; Update-Hero
                    }
                    119 { Save-Snap 'restore-count'; "count: $($ui.BtnRestoreText.Text) / $($ui.HeroSub.Text)" | Set-Content (Join-Path $env:HEADROOM_SNAPSHOT 'restore.txt'); $s = Get-State; $s.closed = @($s.closed | Where-Object { $_.name -eq 'explorer' }); Save-State $s }
                    { $_ -in 120, 121 } { }
                    122 { Save-Snap 'restore-none'; "none left: button=$($ui.BtnRestore.Visibility) optimized=$((Get-State).optimized)" | Add-Content (Join-Path $env:HEADROOM_SNAPSHOT 'restore.txt') }
                    { $_ -ge 59 -and $_ -le 61 } { }
                    { $_ -ge 22 -and $_ -le 55 } { }
                    default { if (-not (Step-MoreSnap $script:SnapStep)) { $this.Stop(); Exit-Headroom } }
                }
                $script:SnapStep++
            } catch { Write-ErrorLog $_; $this.Stop(); Exit-Headroom }
        })
        $snapTimer.Start()
    }

    try { $script:ShowEvent = New-Object Threading.EventWaitHandle($false, 'AutoReset', $(if ($env:HEADROOM_SNAPSHOT) { 'Local\HeadroomSnapshotShow' } else { 'Local\HeadroomShow' })) } catch {}
    $tick.Start(); $showTimer.Start()
    if (-not $startHidden) { $win.Show() } else { [Headroom.Win32]::TrimMemory() }
    [void]$script:App.Run()
}

# ================================================================== entry

Read-Config
Invoke-Migration
$script:GameRunning = $false
try { Clear-OldSession } catch { Write-ErrorLog $_ }

try {
    if ($Optimize) {
        $procs = Get-SessionProcs; Update-CpuSample $procs
        $apps = @(Get-AppScan $procs | Where-Object { $_.Group -eq 'suggest' })
        $r = Invoke-Optimize $apps
        "Closed $($r.Count) apps, freed about $(Format-Size $r.FreedMB)"
    }
    elseif ($Restore) {
        $r = Invoke-Restore
        $end = (Get-Date).AddSeconds(15)
        while ((Get-Date) -lt $end) { foreach ($n in $r.Watch) { Hide-NewWindows $n $r.Since }; Start-Sleep -Milliseconds 400 }
        "Reopened $($r.Reopened) apps in the background"
    }
    elseif ($Scan) {
        $procs = Get-SessionProcs; Update-CpuSample $procs; Start-Sleep -Milliseconds 800; Update-CpuSample (Get-SessionProcs)
        Get-AppScan (Get-SessionProcs) | Format-Table Group, Name, RamMB, Cpu, Why -AutoSize | Out-String -Width 200
        'Games: ' + ((@(Find-Games (Get-SessionProcs)) | ForEach-Object { $_.ProcessName }) -join ', ')
    }
    else { Show-Headroom $Tray.IsPresent }
}
catch {
    Write-ErrorLog $_
    if (-not ($Optimize -or $Restore -or $Scan)) {
        Add-Type -AssemblyName PresentationFramework
        [void][Windows.MessageBox]::Show("Headroom hit an error:`n`n$($_.Exception.Message)", 'Headroom')
    } else { Write-Host "Error: $($_.Exception.Message)" -ForegroundColor Red }
    exit 1
}
