#Requires -Version 5.1
<#
.SYNOPSIS
  Set up WSL on Windows: WSL, .wslconfig, Hyper-V firewall, Ubuntu, dotfiles inside. Safe to re-run.

.DESCRIPTION
  Run in an admin PowerShell. Steps:
    1. Install or update WSL. On first enable: stops, reboot, run again.
    2. Write %USERPROFILE%\.wslconfig from windows/.wslconfig (backup if different).
    3. Hyper-V firewall for WSL: inbound Allow on Private/Domain networks, Block on Public.
    4. Install the distro (no launch) if missing.
    5. First boot: Ubuntu asks for a Linux user. Type 'exit' at the shell prompt to continue.
    5b. Windows Terminal: FiraCode Nerd Font (per user) + fragment for the distro profile
        (font, Catppuccin Mocha, padding).
    6. Inside the distro: bootstrap.sh (task setup), then task wsl (/etc/wsl.conf, Windows tools).
    7. Restart WSL to apply: --shutdown if .wslconfig changed, else --terminate the distro.

.EXAMPLE
  # Defaults (Ubuntu-26.04, main branch):
  irm https://raw.githubusercontent.com/khoahuynhdev/dotfiles/main/windows/setup-wsl.ps1 | iex

.EXAMPLE
  # With parameters:
  & ([scriptblock]::Create((irm https://raw.githubusercontent.com/khoahuynhdev/dotfiles/main/windows/setup-wsl.ps1))) -Ref my-branch

.EXAMPLE
  # From a checkout; repo files are read locally:
  .\windows\setup-wsl.ps1 -Distro Ubuntu-26.04
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '', Justification = 'Interactive console script')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingPositionalParameters', '', Justification = 'Invoke-Wsl passes wsl.exe arguments through')]
[CmdletBinding()]
param(
    # Distro name from 'wsl --list --online'.
    [string]$Distro = 'Ubuntu-26.04',
    # Git branch or tag of the dotfiles to use.
    [string]$Ref = 'main',
    [string]$Repo = 'khoahuynhdev/dotfiles',
    [switch]$SkipWslConfig,
    [switch]$SkipFirewall,
    [switch]$SkipBootstrap,
    [switch]$SkipTerminal,
    # Do not stop WSL at the end (use when running this script from inside WSL).
    [switch]$NoRestart
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$env:WSL_UTF8 = '1'   # wsl.exe prints UTF-8 instead of UTF-16
$WslVmCreator = '{40E0AC32-46A5-438A-A0B2-2B479E8F2E90}'

function Write-Step([string]$Text) { Write-Host "`n==> $Text" -ForegroundColor Cyan }

function Invoke-Wsl {
    # Run wsl.exe, throw on non-zero exit.
    & wsl.exe @args
    if ($LASTEXITCODE -ne 0) { throw "wsl.exe $($args -join ' ') failed (exit $LASTEXITCODE)" }
}

function Get-RepoFile([string]$Path) {
    # Local checkout first, else the raw file from GitHub at $Ref.
    if ($PSScriptRoot) {
        $local = Join-Path (Split-Path $PSScriptRoot -Parent) $Path
        if (Test-Path $local) { return [IO.File]::ReadAllText($local) }
    }
    return (Invoke-RestMethod "https://raw.githubusercontent.com/$Repo/$Ref/$Path")
}

# --- 0. Admin -----------------------------------------------------------------
$principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Run this script in an admin PowerShell.'
}

# --- 1. WSL -------------------------------------------------------------------
Write-Step 'WSL'
& wsl.exe --status *> $null
if ($LASTEXITCODE -ne 0) {
    Invoke-Wsl --install --no-distribution
    Write-Host 'WSL enabled. Reboot Windows, then run this script again.' -ForegroundColor Yellow
    return
}
# 'wsl --update' can restart WSL; skip it when the caller is inside WSL.
if ($NoRestart) { Write-Host 'Skipped wsl --update (-NoRestart).' } else { Invoke-Wsl --update }

# --- 2. .wslconfig ------------------------------------------------------------
$wslConfigChanged = $false
if (-not $SkipWslConfig) {
    Write-Step '.wslconfig'
    $dst = Join-Path $env:USERPROFILE '.wslconfig'
    $content = (Get-RepoFile 'windows/.wslconfig') -replace "`r`n", "`n"
    $current = if (Test-Path $dst) { [IO.File]::ReadAllText($dst) -replace "`r`n", "`n" } else { $null }
    if ($current -ne $content) {
        if ($null -ne $current) {
            Copy-Item $dst "$dst.bak.$(Get-Date -Format yyyyMMddHHmmss)"
            Write-Host "Backed up old $dst"
        }
        [IO.File]::WriteAllText($dst, $content, (New-Object Text.UTF8Encoding $false))
        $wslConfigChanged = $true
        Write-Host "Wrote $dst"
    }
    else { Write-Host 'Up to date.' }
}

# --- 3. Hyper-V firewall ------------------------------------------------------
if (-not $SkipFirewall) {
    Write-Step 'Hyper-V firewall (WSL inbound: Private/Domain Allow, Public Block)'
    # VM-level value applies to all profiles; reset it so the per-profile values decide.
    Set-NetFirewallHyperVVMSetting -Name $WslVmCreator -DefaultInboundAction NotConfigured
    foreach ($p in 'Private', 'Domain') {
        Set-NetFirewallHyperVProfile -Name $WslVmCreator -Profile $p -DefaultInboundAction Allow
    }
    Set-NetFirewallHyperVProfile -Name $WslVmCreator -Profile Public -DefaultInboundAction Block
    # Windows "Loopback Pseudo-Interface" is classed Public, so the Block above also stops
    # Windows -> WSL localhost (mirrored mode). Allow traffic whose source is loopback only.
    # IPv4 only: the Hyper-V firewall rejects ::1 in every form ("The parameter is incorrect").
    $loopbackRule = 'dotfiles-wsl-loopback-in'
    if (-not (Get-NetFirewallHyperVRule -Name $loopbackRule -ErrorAction SilentlyContinue)) {
        New-NetFirewallHyperVRule -Name $loopbackRule -DisplayName 'WSL: inbound from Windows localhost' `
            -VMCreatorId $WslVmCreator -Direction Inbound -Action Allow -RemoteAddresses '127.0.0.1' | Out-Null
    }
    Get-NetFirewallHyperVProfile -PolicyStore ActiveStore -Name $WslVmCreator |
        Format-Table Profile, Enabled, DefaultInboundAction, DefaultOutboundAction | Out-String | Write-Host
}

# --- 4. Distro ----------------------------------------------------------------
Write-Step "Distro $Distro"
$installed = @(& wsl.exe --list --quiet) | ForEach-Object { $_.Trim() }
if ($installed -notcontains $Distro) {
    Invoke-Wsl --install $Distro --no-launch --web-download
}
else { Write-Host 'Already installed.' }

# --- 5. First boot (create Linux user) ---------------------------------------
$lxss = Get-ChildItem 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss' |
    Get-ItemProperty | Where-Object { $_.DistributionName -eq $Distro }
if ($lxss -and $lxss.PSObject.Properties['RunOOBE'] -and $lxss.RunOOBE -eq 1) {
    Write-Step 'First boot'
    Write-Host 'Create your Linux user. At the shell prompt, type: exit' -ForegroundColor Yellow
    & wsl.exe -d $Distro --cd '~'
}

# --- 5b. Windows Terminal ----------------------------------------------------
if (-not $SkipTerminal) {
    Write-Step 'Windows Terminal (FiraCode Nerd Font, profile fragment)'

    # Font, per user (no admin needed for the font itself).
    $fontDir = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Fonts'
    $fontReg = 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion\Fonts'
    if (-not (Test-Path (Join-Path $fontDir 'FiraCodeNerdFont-Regular.ttf'))) {
        $zip = Join-Path $env:TEMP 'FiraCode-NerdFont.zip'
        $unz = Join-Path $env:TEMP 'FiraCode-NerdFont'
        Invoke-WebRequest -UseBasicParsing -Uri 'https://github.com/ryanoasis/nerd-fonts/releases/latest/download/FiraCode.zip' -OutFile $zip
        Expand-Archive $zip $unz -Force
        New-Item -ItemType Directory -Force $fontDir | Out-Null
        if (-not (Test-Path $fontReg)) { New-Item -Force $fontReg | Out-Null }
        # Only the "FiraCode Nerd Font" family (not Mono/Propo variants).
        foreach ($f in Get-ChildItem $unz -Filter 'FiraCodeNerdFont-*.ttf') {
            $target = Join-Path $fontDir $f.Name
            if (-not (Test-Path $target)) { Copy-Item $f.FullName $target }
            New-ItemProperty -Path $fontReg -Name "$($f.BaseName) (TrueType)" -Value $target -PropertyType String -Force | Out-Null
        }
        Remove-Item $zip, $unz -Recurse -Force
        Write-Host 'Installed FiraCode Nerd Font. Restart Windows Terminal to use it.'
    }
    else { Write-Host 'FiraCode Nerd Font already installed.' }

    # Fragment that updates the profile WSL generated for this distro.
    $wslFragments = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows Terminal\Fragments\Microsoft.WSL'
    $guid = Get-ChildItem $wslFragments -Filter '*.json' -ErrorAction SilentlyContinue |
        ForEach-Object { (Get-Content $_.FullName -Raw | ConvertFrom-Json).profiles } |
        Where-Object { $_.PSObject.Properties['name'] -and $_.name -eq $Distro } |
        Select-Object -First 1 -ExpandProperty guid
    if ($guid) {
        $fragDir = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows Terminal\Fragments\dotfiles'
        $fragFile = Join-Path $fragDir 'dotfiles.json'
        $content = (Get-RepoFile 'windows/terminal/dotfiles.json').Replace('__PROFILE_GUID__', $guid) -replace "`r`n", "`n"
        $current = if (Test-Path $fragFile) { [IO.File]::ReadAllText($fragFile) } else { $null }
        if ($current -ne $content) {
            New-Item -ItemType Directory -Force $fragDir | Out-Null
            [IO.File]::WriteAllText($fragFile, $content, (New-Object Text.UTF8Encoding $false))
            Write-Host "Wrote $fragFile (profile $guid)"
        }
        else { Write-Host 'Fragment up to date.' }
    }
    else { Write-Host "No Windows Terminal profile found for $Distro; skipped fragment." -ForegroundColor Yellow }
}

# --- 6. Dotfiles inside -------------------------------------------------------
if (-not $SkipBootstrap) {
    Write-Step 'bootstrap.sh + task setup (asks for your Linux password)'
    $bootstrap = "curl -fsSL https://raw.githubusercontent.com/$Repo/$Ref/bootstrap.sh | DOTFILES_REF=$Ref bash"
    Invoke-Wsl -d $Distro --cd '~' -e bash -c $bootstrap

    Write-Step 'task wsl (/etc/wsl.conf, Windows tools for zsh)'
    Invoke-Wsl -d $Distro --cd '~' -e bash -c 'cd ~/dotfiles && ~/.local/bin/mise exec -- task wsl'
}

# --- 7. Restart ---------------------------------------------------------------
Write-Step 'Restart WSL'
if ($NoRestart) {
    $how = if ($wslConfigChanged) { 'wsl --shutdown' } else { "wsl --terminate $Distro" }
    Write-Host "Skipped (-NoRestart). To apply settings, run: $how" -ForegroundColor Yellow
}
elseif ($wslConfigChanged) {
    Invoke-Wsl --shutdown
    Write-Host '.wslconfig changed: all distros stopped.'
}
else {
    Invoke-Wsl --terminate $Distro
}
Write-Host "`nDone. Open $Distro from Windows Terminal." -ForegroundColor Green
