# Headroom

A free Windows app that frees up RAM and CPU for gaming, and keeps your PC tidy.

> **Heads up:** Headroom is vibecoded. I built it with AI (Claude), mainly for my own use. It works on my PC, but it hasn't been tested widely. Use it at your own risk, and feel free to report problems in the Issues tab.

## What it does

- **Optimize:** one click closes background apps you don't need, and **Restore** brings them back quietly later. Apps you might be using, like Discord in a voice call or music that's playing, are never closed without asking.
- **Game Boost:** spots when a game starts and gives it High CPU priority and the High performance power plan, then switches back when you stop playing.
- **Games:** lists every installed game from Steam, Epic, Riot, Xbox, GOG, Ubisoft, EA and Roblox, with when you last played it and how much space it takes.
- **Cleanup:** clears junk files and finds huge files and duplicate files.
- **PC health:** checks settings that affect gaming performance and explains how to fix them.
- **In-game overlay:** a small CPU / RAM / GPU display in the corner while you play.
- **Danger zone:** removes Windows bloatware. It only lists apps that are actually installed, and anything removed can be reinstalled from the Microsoft Store.

## Download

Get **Headroom.exe** from the [Releases](../../releases/latest) page and run it. No installer is needed, and it doesn't need admin rights.

Headroom checks for updates by itself and asks before installing one.

## Notes

- Windows 10 or 11 only.
- The exe isn't code-signed, so Windows SmartScreen may warn you the first time. Click **More info**, then **Run anyway**.
- Settings are stored in `%LOCALAPPDATA%\Headroom`.
- It never turns off Windows Defender or other security features, and never edits risky registry settings.

## Source code

Everything Headroom runs is in this repository, so you can read exactly what it does.

- `Headroom.ps1` - the main engine (closing and reopening apps, Game Boost, power plan) and the main window.
- `Headroom.Features.ps1` - Games, Cleanup, PC health, the in-game overlay, themes and updates.
- `Headroom.xaml` - the whole user interface.
- `Native.cs` - small C# helpers (list rows, hotkey, overlay window).
- `bloatware.json` - the list of apps the Danger zone can remove.
- `headroom-config.default.json` - the starting settings, including which background apps it knows about.
- `build/Launcher.cs` - the tiny program that becomes `Headroom.exe`. It unpacks the files above to `%LOCALAPPDATA%\Headroom` and runs them.

### Run or build it yourself

- Run without building: `powershell -STA -File Headroom.ps1`
- Build `Headroom.exe`: `powershell -File build\build.ps1` (uses the C# compiler that comes with Windows, nothing to install).
