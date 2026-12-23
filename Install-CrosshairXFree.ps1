#Requires -Version 5.1
<#
.SYNOPSIS
    Installs a permanently owned, unpacked copy of Crosshair X from the Microsoft Store trial.

.DESCRIPTION
    Crosshair X (Microsoft Store package 47492CenterpointGaming.ProSight) is a paid app with a
    Store-issued free trial. The Store enforces that trial through the MSIX package identity and
    the signed ClipSvc license store; the app itself contains no license logic.

    This script copies the installed Crosshair X payload out of WindowsApps into a normal
    user-writable folder, carries over the app's user data, creates shortcuts, and launches the
    unpacked copy. Outside the Store package there is no trial clock, so the app keeps working
    after the trial expires and needs no Store license at all.

    Run it as the Windows user who installed the Crosshair X trial. No administrator rights are
    required. If Crosshair X is not installed, the script opens its Microsoft Store page so the
    free trial can be installed first.

.PARAMETER Destination
    Folder to install the unpacked copy into. Defaults to
    "$env:LOCALAPPDATA\Programs\CrosshairX-Free".

.PARAMETER Startup
    Always create a shortcut in the current user's Startup folder, even if the packaged app's
    launch-on-startup preference is off.

.PARAMETER NoStartup
    Never create a Startup shortcut, even if the packaged app's launch-on-startup preference is on.

.PARAMETER NoLaunch
    Install and create shortcuts without starting Crosshair X.

.PARAMETER PassThru
    Emit a result object describing what was installed.

.EXAMPLE
    .\Install-CrosshairXFree.ps1
    Installs the unpacked copy, creates a desktop shortcut, and starts it.

.EXAMPLE
    .\Install-CrosshairXFree.ps1 -Startup -PassThru
    Installs, adds a Startup shortcut, and returns the result object.

.EXAMPLE
    .\Install-CrosshairXFree.ps1 -WhatIf
    Shows what would happen without changing anything.

.NOTES
    Works on Windows 10/11 with Windows PowerShell 5.1 or PowerShell 7+.
    Source package: 47492CenterpointGaming.ProSight (Crosshair X).
#>
[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
param(
    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$Destination = (Join-Path -Path ([Environment]::GetFolderPath('LocalApplicationData')) -ChildPath 'Programs\CrosshairX-Free'),

    [Parameter()]
    [switch]$Startup,

    [Parameter()]
    [switch]$NoStartup,

    [Parameter()]
    [switch]$NoLaunch,

    [Parameter()]
    [switch]$PassThru
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:PackageName = '47492CenterpointGaming.ProSight'
$script:AppDisplayName = 'Crosshair X'
$script:ExecutableName = 'CrosshairX.exe'
$script:UserDataFolderName = 'CrosshairX'
$script:StoreProductId = '9P8PRDD1ZM6L'
$script:StoreUri = "ms-windows-store://pdp/?productid=$script:StoreProductId"
$script:StoreWebUrl = "https://apps.microsoft.com/detail/$script:StoreProductId"

function Test-IsWindows {
    [CmdletBinding()]
    param()

    return ($env:OS -eq 'Windows_NT')
}

function Initialize-AppxModule {
    [CmdletBinding()]
    param()

    if (Get-Command -Name 'Get-AppxPackage' -ErrorAction SilentlyContinue) {
        return
    }

    $importParameters = @{
        Name        = 'Appx'
        ErrorAction = 'SilentlyContinue'
    }
    if ($PSVersionTable.PSVersion.Major -ge 6) {
        $importParameters['UseWindowsPowerShell'] = $true
    }
    Import-Module @importParameters
}

function Test-IsElevated {
    [CmdletBinding()]
    param()

    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = [Security.Principal.WindowsPrincipal]::new($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-CrosshairXPackage {
    [CmdletBinding()]
    param()

    $packages = @(Get-AppxPackage -Name $script:PackageName -ErrorAction SilentlyContinue)
    if ($packages.Count -eq 0) {
        $packages = @(Get-AppxPackage -ErrorAction SilentlyContinue | Where-Object {
            $_.Name -eq $script:PackageName -or $_.PackageFamilyName -like "$($script:PackageName)_*"
        })
    }

    $packages = @($packages | Where-Object {
        -not $_.IsResourcePackage -and $_.Status -eq 'Ok'
    })

    if ($packages.Count -eq 0) {
        return $null
    }

    return ($packages | Sort-Object -Property Version -Descending | Select-Object -First 1)
}

function Get-CrosshairXExecutable {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$InstallLocation
    )

    $manifestPath = Join-Path -Path $InstallLocation -ChildPath 'AppxManifest.xml'
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
        throw "AppxManifest.xml was not found in '$InstallLocation'."
    }

    [xml]$manifest = Get-Content -LiteralPath $manifestPath -Raw
    $applications = @($manifest.SelectNodes("//*[local-name()='Applications']/*[local-name()='Application']"))
    foreach ($application in $applications) {
        $executable = $application.GetAttribute('Executable')
        if ([string]::IsNullOrWhiteSpace($executable)) { continue }
        if ($executable -like '*$targetnametoken$*') { continue }

        $fullPath = Join-Path -Path $InstallLocation -ChildPath $executable
        if (Test-Path -LiteralPath $fullPath -PathType Leaf) {
            return [pscustomobject]@{
                RelativePath = $executable
                FullPath     = $fullPath
            }
        }
    }

    throw "No runnable executable was found in the Crosshair X package at '$InstallLocation'."
}

function Stop-CrosshairXProcess {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string[]]$PathPrefix
    )

    $stopped = 0
    $processes = @(Get-CimInstance -ClassName Win32_Process -ErrorAction SilentlyContinue)
    foreach ($process in $processes) {
        $matchesPath = $false
        if (-not [string]::IsNullOrEmpty($process.ExecutablePath)) {
            foreach ($prefix in $PathPrefix) {
                if ($process.ExecutablePath.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
                    $matchesPath = $true
                    break
                }
            }
        }

        if ($process.Name -ne $script:ExecutableName -and -not $matchesPath) {
            continue
        }

        try {
            Stop-Process -Id $process.ProcessId -Force -ErrorAction Stop
            $stopped++
        } catch {
            Write-Verbose "Could not stop process $($process.ProcessId): $($_.Exception.Message)"
        }
    }

    return $stopped
}

function Copy-CrosshairXPayload {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$Source,

        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$Destination
    )

    $robocopy = Get-Command -Name 'robocopy.exe' -ErrorAction SilentlyContinue
    if ($robocopy) {
        $arguments = @(
            "`"$Source`"",
            "`"$Destination`"",
            '/MIR',
            '/NFL', '/NDL', '/NJH', '/NJS', '/NP',
            '/R:2', '/W:1'
        )
        $process = Start-Process -FilePath $robocopy.Source -ArgumentList $arguments -Wait -PassThru -WindowStyle Hidden
        if ($process.ExitCode -ge 8) {
            throw "robocopy failed with exit code $($process.ExitCode) while copying '$Source' to '$Destination'."
        }
        return
    }

    if (Test-Path -LiteralPath $Destination) {
        Remove-Item -LiteralPath $Destination -Recurse -Force
    }
    Copy-Item -LiteralPath $Source -Destination $Destination -Recurse -Force
}

function Copy-CrosshairXUserData {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$PackageFamilyName,

        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$Destination
    )

    $source = Join-Path -Path ([Environment]::GetFolderPath('LocalApplicationData')) -ChildPath "Packages\$PackageFamilyName\LocalCache\Roaming\$($script:UserDataFolderName)"
    if (-not (Test-Path -LiteralPath $source -PathType Container)) {
        Write-Verbose "No packaged user data found at '$source'."
        return $false
    }

    New-Item -ItemType Directory -Path $Destination -Force | Out-Null

    $robocopy = Get-Command -Name 'robocopy.exe' -ErrorAction SilentlyContinue
    if ($robocopy) {
        $arguments = @(
            "`"$source`"",
            "`"$Destination`"",
            '/E',
            '/XO',
            '/XF', 'lockfile',
            '/NFL', '/NDL', '/NJH', '/NJS', '/NP',
            '/R:2', '/W:1'
        )
        $process = Start-Process -FilePath $robocopy.Source -ArgumentList $arguments -Wait -PassThru -WindowStyle Hidden
        if ($process.ExitCode -ge 8) {
            throw "robocopy failed with exit code $($process.ExitCode) while copying user data."
        }
        return $true
    }

    Copy-Item -Path (Join-Path -Path $source -ChildPath '*') -Destination $Destination -Recurse -Force
    return $true
}

function Test-CrosshairXLaunchOnStartup {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$PreferencesPath
    )

    if (-not (Test-Path -LiteralPath $PreferencesPath -PathType Leaf)) {
        return $false
    }

    try {
        $preferences = Get-Content -LiteralPath $PreferencesPath -Raw | ConvertFrom-Json
        $property = $preferences.PSObject.Properties['launchOnStartup']
        if ($null -ne $property) {
            return [bool]$property.Value
        }
    } catch {
        Write-Verbose "Could not read launchOnStartup preference: $($_.Exception.Message)"
    }

    return $false
}

function New-CrosshairXShortcut {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$ShortcutPath,

        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$TargetPath,

        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$WorkingDirectory
    )

    $shell = New-Object -ComObject WScript.Shell
    try {
        $shortcut = $shell.CreateShortcut($ShortcutPath)
        $shortcut.TargetPath = $TargetPath
        $shortcut.WorkingDirectory = $WorkingDirectory
        $shortcut.IconLocation = "$TargetPath,0"
        $shortcut.Description = $script:AppDisplayName
        $shortcut.Save()
    } finally {
        [void][Runtime.InteropServices.Marshal]::ReleaseComObject($shell)
    }
}

function Find-CrosshairXExecutable {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$Root
    )

    if (-not (Test-Path -LiteralPath $Root -PathType Container)) {
        return $null
    }

    return (Get-ChildItem -LiteralPath $Root -Filter $script:ExecutableName -Recurse -File -ErrorAction SilentlyContinue | Select-Object -First 1)
}

function Invoke-CrosshairXFreeInstall {
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
    param(
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$Destination,

        [Parameter()]
        [switch]$Startup,

        [Parameter()]
        [switch]$NoStartup,

        [Parameter()]
        [switch]$NoLaunch
    )

    if (-not (Test-IsWindows)) {
        throw 'This script only runs on Windows.'
    }

    if (Test-IsElevated) {
        Write-Warning 'Running elevated: shortcuts and user data will be created for the elevated account, not the account that owns the trial. Run this script as the normal user instead.'
    }

    $package = Get-CrosshairXPackage
    $desktopFolder = [Environment]::GetFolderPath('Desktop')
    $startupFolder = [Environment]::GetFolderPath('Startup')
    $appDataFolder = [Environment]::GetFolderPath('ApplicationData')

    if (-not $package) {
        $existingExecutable = Find-CrosshairXExecutable -Root $Destination
        if ($existingExecutable) {
            if (-not $PSCmdlet.ShouldProcess($Destination, "Reuse existing unpacked $($script:AppDisplayName) at '$($existingExecutable.FullName)'")) {
                return
            }

            $desktopShortcut = Join-Path -Path $desktopFolder -ChildPath "$($script:AppDisplayName).lnk"
            New-CrosshairXShortcut -ShortcutPath $desktopShortcut -TargetPath $existingExecutable.FullName -WorkingDirectory $existingExecutable.DirectoryName

            $startupShortcut = $null
            $preferencesPath = Join-Path -Path $appDataFolder -ChildPath "$($script:UserDataFolderName)\crosshairx-user-preferences.json"
            $launchOnStartup = Test-CrosshairXLaunchOnStartup -PreferencesPath $preferencesPath
            if (($Startup -or $launchOnStartup) -and -not $NoStartup) {
                $startupShortcut = Join-Path -Path $startupFolder -ChildPath "$($script:AppDisplayName).lnk"
                New-CrosshairXShortcut -ShortcutPath $startupShortcut -TargetPath $existingExecutable.FullName -WorkingDirectory $existingExecutable.DirectoryName
            }

            $launched = $false
            if (-not $NoLaunch) {
                Start-Process -FilePath $existingExecutable.FullName -WorkingDirectory $existingExecutable.DirectoryName
                $launched = $true
            }

            return [pscustomobject]@{
                AppName         = $script:AppDisplayName
                Version         = 'existing'
                SourcePackage   = $null
                Destination     = $Destination
                Executable      = $existingExecutable.FullName
                UserDataCopied  = $false
                DesktopShortcut = $desktopShortcut
                StartupShortcut = $startupShortcut
                Launched        = $launched
            }
        }

        if ($PSCmdlet.ShouldProcess($script:StoreUri, "Open the $($script:AppDisplayName) Microsoft Store page")) {
            try {
                Start-Process -FilePath $script:StoreUri
            } catch {
                Write-Verbose "Could not open the Microsoft Store page: $($_.Exception.Message)"
            }
        }

        throw "$($script:AppDisplayName) is not installed for this user. Install the free trial from the Microsoft Store ($($script:StoreWebUrl)), then run this script again."
    }

    $sourceExecutable = Get-CrosshairXExecutable -InstallLocation $package.InstallLocation
    $destinationExecutable = Join-Path -Path $Destination -ChildPath $sourceExecutable.RelativePath

    if (-not $PSCmdlet.ShouldProcess($Destination, "Install unpacked $($script:AppDisplayName) $($package.Version) from '$($package.InstallLocation)'")) {
        return
    }

    if (Test-Path -LiteralPath $Destination -PathType Container) {
        $existingItems = @(Get-ChildItem -LiteralPath $Destination -Force -ErrorAction SilentlyContinue)
        if ($existingItems.Count -gt 0 -and -not (Find-CrosshairXExecutable -Root $Destination)) {
            throw "Destination '$Destination' already exists and does not look like a Crosshair X installation. Choose another -Destination or remove it first."
        }
    }

    $stopped = Stop-CrosshairXProcess -PathPrefix @($package.InstallLocation, $Destination)
    if ($stopped -gt 0) {
        Write-Verbose "Stopped $stopped running Crosshair X process(es)."
        Start-Sleep -Milliseconds 800
    }

    Copy-CrosshairXPayload -Source $package.InstallLocation -Destination $Destination

    if (-not (Test-Path -LiteralPath $destinationExecutable -PathType Leaf)) {
        throw "Installation failed: '$destinationExecutable' was not found after copying."
    }

    $userDataDestination = Join-Path -Path $appDataFolder -ChildPath $script:UserDataFolderName
    $userDataCopied = Copy-CrosshairXUserData -PackageFamilyName $package.PackageFamilyName -Destination $userDataDestination

    $workingDirectory = Split-Path -Path $destinationExecutable -Parent
    $desktopShortcut = Join-Path -Path $desktopFolder -ChildPath "$($script:AppDisplayName).lnk"
    New-CrosshairXShortcut -ShortcutPath $desktopShortcut -TargetPath $destinationExecutable -WorkingDirectory $workingDirectory

    $startupShortcut = $null
    $packagedPreferencesPath = Join-Path -Path ([Environment]::GetFolderPath('LocalApplicationData')) -ChildPath "Packages\$($package.PackageFamilyName)\LocalCache\Roaming\$($script:UserDataFolderName)\crosshairx-user-preferences.json"
    $launchOnStartup = Test-CrosshairXLaunchOnStartup -PreferencesPath $packagedPreferencesPath
    if (($Startup -or $launchOnStartup) -and -not $NoStartup) {
        $startupShortcut = Join-Path -Path $startupFolder -ChildPath "$($script:AppDisplayName).lnk"
        New-CrosshairXShortcut -ShortcutPath $startupShortcut -TargetPath $destinationExecutable -WorkingDirectory $workingDirectory
    }

    $launched = $false
    if (-not $NoLaunch) {
        Start-Process -FilePath $destinationExecutable -WorkingDirectory $workingDirectory
        $launched = $true
    }

    return [pscustomobject]@{
        AppName         = $script:AppDisplayName
        Version         = [string]$package.Version
        SourcePackage   = $package.PackageFamilyName
        Destination     = $Destination
        Executable      = $destinationExecutable
        UserDataCopied  = $userDataCopied
        DesktopShortcut = $desktopShortcut
        StartupShortcut = $startupShortcut
        Launched        = $launched
    }
}

try {
    $savedWhatIfPreference = $WhatIfPreference
    $WhatIfPreference = $false
    try {
        Initialize-AppxModule
    } finally {
        $WhatIfPreference = $savedWhatIfPreference
    }

    $result = Invoke-CrosshairXFreeInstall -Destination $Destination -Startup:$Startup -NoStartup:$NoStartup -NoLaunch:$NoLaunch
    if ($result) {
        Write-Output "$($result.AppName) $($result.Version) is installed and owned."
        Write-Output "  Executable : $($result.Executable)"
        Write-Output "  Shortcut   : $($result.DesktopShortcut)"
        if ($result.StartupShortcut) {
            Write-Output "  Startup    : $($result.StartupShortcut)"
        }
        Write-Output "  Launched   : $($result.Launched)"
        if ($PassThru) {
            Write-Output $result
        }
    }
} catch {
    Write-Error -Message $_.Exception.Message -ErrorAction Continue
    exit 1
}
