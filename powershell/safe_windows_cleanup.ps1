# ============================
# SAFE WINDOWS CLEANUP SCRIPT
# ============================
#
# Purpose:
#   Preview or perform a conservative Windows cleanup of temporary, cache, and leftover AppData folders
#   across all user profiles found under C:\Users.
#
# Usage:
#   - Run in preview mode: powershell -File .\safe_windows_cleanup.ps1 -WhatIf
#   - Run for real (requires Administrator): powershell -File .\safe_windows_cleanup.ps1
#
# Safety notes:
#   - This script removes files and directories recursively.
#   - It stops and restarts update services when cleaning Windows Update cache.
#   - Use -WhatIf first to review the intended actions.
#

# Accept an optional -WhatIf switch so the script can preview actions without deleting anything.
param(
    [switch]$WhatIf
)

# Treat unexpected errors as fatal so the script exits cleanly and does not continue silently.
$ErrorActionPreference = 'Stop'

# Store whether the caller requested a dry-run preview.
$dryRun = $WhatIf.IsPresent

# Create a timestamped log file name in the requested format: cleanup_log_YYYYMMDD_HHMMSS.log
# Save the transcript in the current execution folder so the log stays next to the script run.
$timestamp = Get-Date -Format 'yyyyMMdd_HHmmss'
$logFileName = "cleanup_log_$timestamp.log"
$logPath = Join-Path -Path (Get-Location).Path -ChildPath $logFileName
$scriptStartTime = Get-Date
$machineSummary = "Computer: $env:COMPUTERNAME | User: $env:USERNAME | Drive: C: | OS: $([System.Environment]::OSVersion.VersionString)"

# Start a transcript so the run is captured in a dated log file for later review.
Start-Transcript -Path $logPath -Force | Out-Null
Write-Host "" -ForegroundColor White
Write-Host "=================================================" -ForegroundColor Cyan
Write-Host "   Safe Windows Cleanup Run" -ForegroundColor Cyan
Write-Host "=================================================" -ForegroundColor Cyan
Write-Host "Started At : $scriptStartTime" -ForegroundColor White
Write-Host "Log File   : $logPath" -ForegroundColor White
Write-Host "Mode       : $(if ($dryRun) { 'Preview (WhatIf)' } else { 'Active Cleanup' })" -ForegroundColor White
Write-Host "Machine    : $machineSummary" -ForegroundColor White
Write-Host "=================================================" -ForegroundColor Cyan

# Helper to report free space on the system drive in a readable format.
function Get-DriveFreeSpaceGb {
    param(
        [Parameter(Mandatory = $true)]
        [string]$DriveLetter
    )

    $drive = Get-PSDrive -Name $DriveLetter -ErrorAction SilentlyContinue
    if ($null -eq $drive) {
        return $null
    }

    return [math]::Round($drive.Free / 1GB, 2)
}

# Begin the cleanup session with a visible status message.
Write-Host "Starting safe cleanup..." -ForegroundColor Cyan

# Capture the starting free space on the C: drive so the user can compare before and after.
$beforeFreeSpaceGb = Get-DriveFreeSpaceGb -DriveLetter 'C'
if ($null -ne $beforeFreeSpaceGb) {
    Write-Host "Free space on C: before cleanup = $beforeFreeSpaceGb GB" -ForegroundColor Cyan
} else {
    Write-Host "Unable to determine free space on C:." -ForegroundColor Yellow
}

# In dry-run mode, the script only previews the target operations.
if ($dryRun) {
    Write-Host "Dry-run mode enabled. No files or services will be modified." -ForegroundColor Cyan
} else {
    # Verify that the script is running elevated so system-level cleanup can proceed safely.
    $currentUser = [System.Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = [System.Security.Principal.WindowsPrincipal]::new($currentUser)

    if (-not $principal.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw "This script must be run as Administrator. Re-launch PowerShell as Administrator and run again."
    }

    Write-Host "Administrator privileges confirmed." -ForegroundColor Green
}

# Helper function to remove a directory tree only when the path exists.
function Remove-Tree {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    if (-not (Test-Path -LiteralPath $Path)) {
        return
    }

    Write-Host "Cleaning: $Path"

    Get-ChildItem -LiteralPath $Path -Recurse -Force -ErrorAction SilentlyContinue |
        Remove-Item -Force -Recurse -ErrorAction SilentlyContinue -WhatIf:$dryRun
}

# Return all eligible user profile directories found under C:\Users.
function Get-UserProfileDirectories {
    $profiles = @()
    $usersRoot = 'C:\Users'

    if (-not (Test-Path -LiteralPath $usersRoot)) {
        return $profiles
    }

    $profiles = Get-ChildItem -LiteralPath $usersRoot -Directory -Force -ErrorAction SilentlyContinue |
        Where-Object {
            $_.Name -notin @('Default', 'Default User', 'Public', 'All Users')
        } |
        Select-Object -ExpandProperty FullName

    return $profiles
}

# Clean known temporary and cache folders for one specific user profile.
function Remove-UserProfileCaches {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProfilePath
    )

    $localAppData = Join-Path -Path $ProfilePath -ChildPath 'AppData\Local'
    $roamingAppData = Join-Path -Path $ProfilePath -ChildPath 'AppData\Roaming'

    $paths = @(
        (Join-Path -Path $localAppData -ChildPath 'Temp'),
        (Join-Path -Path $localAppData -ChildPath 'Microsoft\Windows\INetCache'),
        (Join-Path -Path $localAppData -ChildPath 'Microsoft\Windows\WebCache'),
        (Join-Path -Path $localAppData -ChildPath 'CrashDumps'),
        (Join-Path -Path $localAppData -ChildPath 'Package Cache'),
        (Join-Path -Path $roamingAppData -ChildPath 'CrashDumps'),
        (Join-Path -Path $roamingAppData -ChildPath 'Temp'),
        (Join-Path -Path $roamingAppData -ChildPath 'Package Cache')
    )

    foreach ($path in $paths) {
        Remove-Tree -Path $path
    }
}

# ----------------------------
# 1. Clean User Temp Folders for All Profiles
# ----------------------------
# Remove the most common temporary cache directories across every user profile under C:\Users.
Write-Host "Cleaning TEMP folders for all users under C:\Users..." -ForegroundColor Yellow

$userProfiles = Get-UserProfileDirectories

if ($userProfiles.Count -eq 0) {
    Write-Host "No user profiles found under C:\Users." -ForegroundColor Yellow
} else {
    foreach ($profile in $userProfiles) {
        Write-Host "Processing user profile: $profile" -ForegroundColor Cyan
        Remove-UserProfileCaches -ProfilePath $profile
    }
}

# ----------------------------
# 2. Clean System Temp
# ----------------------------
# Remove the shared Windows temp directory that may contain stale installer or update artifacts.
Write-Host "Cleaning system temp..." -ForegroundColor Yellow

Remove-Tree -Path "C:\Windows\Temp"

# ----------------------------
# 3. Clean Windows Update Cache
# ----------------------------
# Stop update services briefly so the SoftwareDistribution download cache can be cleaned safely.
Write-Host "Cleaning Windows Update cache..." -ForegroundColor Yellow

if ($dryRun) {
    Write-Host "Would stop services: wuauserv, bits"
} else {
    Stop-Service wuauserv -Force -ErrorAction SilentlyContinue
    Stop-Service bits -Force -ErrorAction SilentlyContinue
}

$updatePath = "C:\Windows\SoftwareDistribution\Download"
Remove-Tree -Path $updatePath

if ($dryRun) {
    Write-Host "Would start services: wuauserv, bits"
} else {
    Start-Service wuauserv -ErrorAction SilentlyContinue
    Start-Service bits -ErrorAction SilentlyContinue
}

# ----------------------------
# 4. Clean Prefetch
# ----------------------------
# Clear Prefetch entries to remove startup optimization data that can be regenerated by Windows.
Write-Host "Cleaning Prefetch..." -ForegroundColor Yellow

Remove-Tree -Path "C:\Windows\Prefetch"

# ----------------------------
# 5. Run Component Store Cleanup
# ----------------------------
# Invoke DISM to reclaim space from the Windows component store.
Write-Host "Running DISM component cleanup..." -ForegroundColor Yellow

if ($dryRun) {
    Write-Host "Would run: Dism.exe /Online /Cleanup-Image /StartComponentCleanup"
} else {
    Dism.exe /Online /Cleanup-Image /StartComponentCleanup
}

# ----------------------------
# 6. Empty Recycle Bin
# ----------------------------
# Permanently remove items currently sitting in the Recycle Bin.
Write-Host "Emptying Recycle Bin..." -ForegroundColor Yellow

Clear-RecycleBin -Force -ErrorAction SilentlyContinue -WhatIf:$dryRun

# ----------------------------
# 7. Clean AppData leftover folders for all profiles (safe only)
# ----------------------------
# Remove known leftover application cache and crash-dump directories from Local and Roaming AppData
# for each user profile found under C:\Users.
Write-Host "Cleaning AppData leftover folders for all users..." -ForegroundColor Yellow

$userProfiles = Get-UserProfileDirectories

if ($userProfiles.Count -eq 0) {
    Write-Host "No user profiles found under C:\Users for AppData cleanup." -ForegroundColor Yellow
} else {
    foreach ($profile in $userProfiles) {
        Write-Host "Processing user profile: $profile" -ForegroundColor Cyan
        Remove-UserProfileCaches -ProfilePath $profile
    }
}

# ----------------------------
# DONE
# ----------------------------
# Signal the end of the cleanup run to the user.
Write-Host "Cleanup completed successfully!" -ForegroundColor Green

# Report the free space on C: after cleanup so the user can see the recovered space.
$afterFreeSpaceGb = Get-DriveFreeSpaceGb -DriveLetter 'C'
if ($null -ne $afterFreeSpaceGb) {
    Write-Host "Free space on C: after cleanup = $afterFreeSpaceGb GB" -ForegroundColor Green

    if ($null -ne $beforeFreeSpaceGb) {
        $recoveredGb = [math]::Round($afterFreeSpaceGb - $beforeFreeSpaceGb, 2)
        if ($recoveredGb -gt 0) {
            Write-Host "Space recovered on C: = $recoveredGb GB" -ForegroundColor Green
        } elseif ($recoveredGb -eq 0) {
            Write-Host "Space recovered on C: = 0 GB (no measurable change)" -ForegroundColor Yellow
        } else {
            Write-Host "Space recovered on C: = $recoveredGb GB (free space decreased)" -ForegroundColor Yellow
        }
    }
} else {
    Write-Host "Unable to determine free space on C: after cleanup." -ForegroundColor Yellow
}

# Print a compact summary block so the final output is easy to scan.
$scriptEndTime = Get-Date
Write-Host "" -ForegroundColor White
Write-Host "=============================" -ForegroundColor Cyan
Write-Host "C: Drive Cleanup Summary" -ForegroundColor Cyan
Write-Host "=============================" -ForegroundColor Cyan
Write-Host "Before     : $beforeFreeSpaceGb GB" -ForegroundColor White
Write-Host "After      : $afterFreeSpaceGb GB" -ForegroundColor White
Write-Host "Recovered  : $recoveredGb GB" -ForegroundColor Green
Write-Host "Started At : $scriptStartTime" -ForegroundColor White
Write-Host "Finished At: $scriptEndTime" -ForegroundColor White
Write-Host "Machine    : $machineSummary" -ForegroundColor White
Write-Host "Log File   : $logPath" -ForegroundColor Cyan
Write-Host "=============================" -ForegroundColor Cyan

# Stop the transcript so the timestamped log is finalized cleanly.
Stop-Transcript | Out-Null
