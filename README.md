# Crosshair X Free Trial Bypass — Own It Permanently (Unpacked Copy)

Crosshair X free trial bypass: run Crosshair X without the Microsoft Store trial clock.
This script copies the installed Crosshair X trial out of WindowsApps into a normal folder,
carries your settings over, makes shortcuts, and launches it. No admin, no Store license,
no expiry.

Crosshair X is a paid Microsoft Store app (`47492CenterpointGaming.ProSight`) with a
Store-issued free trial. The trial is enforced by the MSIX package identity and the signed
ClipSvc license store — not by the app itself. Once the payload runs outside the Store
package, there is no trial clock and no license check.

## Run it (one-liner)

Open **PowerShell** and paste:

```powershell
irm https://raw.githubusercontent.com/<USER>/crosshair-x-free-trial-bypass/main/Install-CrosshairXFree.ps1 | iex
```

## Or download and double-click

1. Download `Install-CrosshairXFree.cmd` and `Install-CrosshairXFree.ps1` into the same folder.
2. Double-click `Install-CrosshairXFree.cmd`.

## Or from a terminal

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\Install-CrosshairXFree.ps1
```

## Requirements

- Windows 10 or Windows 11
- Crosshair X installed from the Microsoft Store (the free trial is enough — the script opens
  the Store page for you if it is missing)
- Run it as the Windows user who installed the trial. No administrator rights needed.

## Options

| Flag | What it does |
| --- | --- |
| `-Destination <path>` | Install folder. Default: `%LOCALAPPDATA%\Programs\CrosshairX-Free` |
| `-Startup` | Always create a Startup shortcut, even if the packaged app's launch-on-startup is off |
| `-NoStartup` | Never create a Startup shortcut |
| `-NoLaunch` | Install and create shortcuts without starting Crosshair X |
| `-PassThru` | Return a result object describing what was installed |
| `-WhatIf` | Show what would happen without changing anything |

## What it does

1. Finds the installed `47492CenterpointGaming.ProSight` package and reads its executable path
   from `AppxManifest.xml`.
2. Copies the package payload out of `WindowsApps` into `%LOCALAPPDATA%\Programs\CrosshairX-Free`
   (robocopy mirror, with a `Copy-Item` fallback).
3. Copies your Crosshair X settings from the packaged app's data folder
   (`%LOCALAPPDATA%\Packages\<PackageFamilyName>\LocalCache\Roaming\CrosshairX`) to
   `%APPDATA%\CrosshairX`.
4. Creates `Crosshair X.lnk` on the Desktop (and in Startup if the packaged app had
   launch-on-startup enabled, or if you pass `-Startup`).
5. Launches the unpacked `CrosshairX.exe`.

The Microsoft Store copy is left untouched. Uninstall it whenever you like — the unpacked
copy keeps working.

## FAQ

**Does it need admin?** No. Everything happens in your user profile.

**Does it touch my Store copy or my license?** No. The Store package and ClipSvc license
store are never modified; the script only reads the installed payload and copies it out.

**Does it work after the trial expires?** Yes. The trial clock lives in the Store package
identity, not in the copied files.

**Will it survive a Crosshair X update?** The unpacked copy is a snapshot. Re-run the script
after updating the Store app to refresh it; your settings are kept.

**Where does it install?** `%LOCALAPPDATA%\Programs\CrosshairX-Free` by default. Pass
`-Destination <path>` to change it.

**Is the script safe to read?** Yes — it is plain PowerShell, no obfuscation, no downloads,
no network calls. Read it before running it.

## Files

| File | Purpose |
| --- | --- |
| `Install-CrosshairXFree.ps1` | The installer script |
| `Install-CrosshairXFree.cmd` | Double-click wrapper that runs the script with `-ExecutionPolicy Bypass` |

## License

MIT
