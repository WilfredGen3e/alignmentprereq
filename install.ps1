<#
.SYNOPSIS
    Installeert de AlignmentReadiness PowerShell-module vanuit GitHub (Windows, macOS, Linux).
.DESCRIPTION
    Uitvoeren in PowerShell 7.4 of nieuwer (pwsh):

        irm https://raw.githubusercontent.com/WilfredGen3e/alignmentprereq/main/install.ps1 | iex

    Met opties:

        & ([scriptblock]::Create((irm https://raw.githubusercontent.com/WilfredGen3e/alignmentprereq/main/install.ps1))) -Version 0.1.0
        & ([scriptblock]::Create((irm https://raw.githubusercontent.com/WilfredGen3e/alignmentprereq/main/install.ps1))) -Branch main
.PARAMETER Version
    Specifieke release, bijvoorbeeld 0.1.0. Zonder: de nieuwste release.
.PARAMETER Branch
    Direct vanaf een branch installeren (ontwikkeling, geen release nodig).
.PARAMETER NoDeps
    Afhankelijke modules niet installeren.
#>
[CmdletBinding()]
param(
    [string] $Version,
    [string] $Branch,
    [switch] $NoDeps
)

$ErrorActionPreference = 'Stop'
$repo = 'WilfredGen3e/alignmentprereq'
$module = 'AlignmentReadiness'

# Deze controle gebruikt bewust alleen syntax die ook Windows PowerShell 5.1 begrijpt.
if ($PSVersionTable.PSVersion -lt [version] '7.4') {
    Write-Host "Deze module vereist PowerShell 7.4 of nieuwer. Je gebruikt nu $($PSVersionTable.PSVersion)." -ForegroundColor Red
    Write-Host 'Installeren:  winget install --id Microsoft.PowerShell --source winget'
    Write-Host 'Open daarna "PowerShell 7" (pwsh) en voer deze installatie opnieuw uit.'
    return
}

if ($Version -and $Branch) { throw 'Gebruik -Version of -Branch, niet allebei.' }

$headers = @{ 'User-Agent' = 'AlignmentReadiness-installer' }
$temp = Join-Path ([IO.Path]::GetTempPath()) ("alignmentreadiness-" + [guid]::NewGuid().Guid)
New-Item -ItemType Directory -Path $temp | Out-Null

try {
    $zip = Join-Path $temp 'pkg.zip'

    if ($Branch) {
        Write-Host "Ophalen van branch '$Branch'..."
        Invoke-WebRequest -Uri "https://codeload.github.com/$repo/zip/refs/heads/$Branch" -OutFile $zip -Headers $headers
    }
    else {
        if (-not $Version) {
            try {
                $latest = Invoke-RestMethod -Uri "https://api.github.com/repos/$repo/releases/latest" -Headers $headers
            }
            catch {
                throw "Geen release gevonden. Installeer vanaf een branch met -Branch main."
            }
            $Version = $latest.tag_name
        }
        $Version = $Version.TrimStart('v', 'V')
        Write-Host "Ophalen van $module $Version..."
        Invoke-WebRequest -Uri "https://github.com/$repo/releases/download/v$Version/$module-$Version.zip" -OutFile $zip -Headers $headers
    }

    $extract = Join-Path $temp 'x'
    Expand-Archive -Path $zip -DestinationPath $extract -Force
    $manifestFile = Get-ChildItem -Path $extract -Recurse -Filter "$module.psd1" -File |
        Where-Object { $_.Directory.Name -eq $module } |
        Select-Object -First 1
    if (-not $manifestFile) { throw "Pakket bevat geen $module.psd1." }

    $source = $manifestFile.Directory.FullName
    $moduleVersion = (Import-PowerShellDataFile $manifestFile.FullName).ModuleVersion

    $userModules = ($env:PSModulePath -split [IO.Path]::PathSeparator)[0]
    $root = Join-Path $userModules $module
    $dest = Join-Path $root $moduleVersion

    # Een geladen oude versie eerst uit de sessie halen.
    Remove-Module $module -ErrorAction SilentlyContinue

    if (Test-Path $dest) { Remove-Item $dest -Recurse -Force }
    New-Item -ItemType Directory -Path $dest -Force | Out-Null
    Copy-Item -Path (Join-Path $source '*') -Destination $dest -Recurse -Force
    if ($IsWindows) {
        Get-ChildItem -Path $dest -Recurse -File | Unblock-File
    }
    Write-Host "Geinstalleerd in $dest"

    Get-ChildItem -Path $root -Directory | Where-Object { $_.Name -ne $moduleVersion } | ForEach-Object {
        try {
            Remove-Item $_.FullName -Recurse -Force
            Write-Host "Oude versie verwijderd: $($_.Name)"
        }
        catch {
            Write-Warning "Kon oude versie $($_.Name) niet verwijderen (in gebruik?). Sluit andere PowerShell-vensters en verwijder handmatig."
        }
    }

    $env:ALIGNMENTREADINESS_NOUPDATECHECK = '1'
    try {
        $loaded = Import-Module (Join-Path $dest "$module.psd1") -Force -PassThru
        if (-not $NoDeps) {
            & $loaded { Install-AlignmentDependency }
        }
    }
    finally {
        Remove-Item Env:\ALIGNMENTREADINESS_NOUPDATECHECK -ErrorAction SilentlyContinue
    }

    Write-Host ''
    Write-Host "Klaar. Start met:  alignment" -ForegroundColor Green
}
finally {
    Remove-Item $temp -Recurse -Force -ErrorAction SilentlyContinue
}
