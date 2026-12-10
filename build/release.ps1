<#
  Publishes a new version of Headroom to GitHub Releases.
  Every copy of Headroom checks there once a day and offers the update.

  Usage (from PowerShell):
    .\release.ps1 -Version 2.1.0 -Notes "- New Games tab`n- Cleanup tab"

  Needs the GitHub CLI, signed in once with:  gh auth login
#>
param(
    [Parameter(Mandatory)] [string]$Version,
    [string]$Notes = 'Bug fixes and improvements.',
    [string]$Repo = 'gushthefish/Headroom'
)
$ErrorActionPreference = 'Stop'
$build = Split-Path -Parent $MyInvocation.MyCommand.Path
$src = Split-Path -Parent $build

if ($Version -notmatch '^\d+\.\d+\.\d+$') { throw 'Version must look like 2.1.0' }
if (-not (Get-Command gh -ErrorAction SilentlyContinue)) { throw 'GitHub CLI not found. Install it with:  winget install --id GitHub.cli   then run:  gh auth login' }
gh auth status 2>$null | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'Not signed in to GitHub. Run:  gh auth login' }

# stamp the version into the exe
$launcher = Join-Path $build 'Launcher.cs'
$code = Get-Content $launcher -Raw
$code = $code -replace 'AssemblyVersion\("[\d.]+"\)', "AssemblyVersion(`"$Version.0`")" -replace 'AssemblyFileVersion\("[\d.]+"\)', "AssemblyFileVersion(`"$Version.0`")"
Set-Content $launcher $code -NoNewline

& (Join-Path $build 'build.ps1')
$exe = Join-Path $src 'Headroom.exe'

Write-Host "Publishing Headroom $Version to github.com/$Repo ..."
gh release create "v$Version" $exe --repo $Repo --title "Headroom $Version" --notes $Notes
if ($LASTEXITCODE -ne 0) { throw 'Publishing failed (see the message above).' }
Write-Host "Done. Everyone's Headroom will offer version $Version within a day (or right away with 'Check for updates now')."
