function Update-AlignmentReadiness {
    <#
    .SYNOPSIS
        Werkt de module bij naar de nieuwste (of een opgegeven) release uit de GitHub-repository.
    .DESCRIPTION
        Downloadt het release-pakket, installeert het naast de huidige versie in de
        module-map van de gebruiker, installeert ontbrekende afhankelijkheden en
        verwijdert oudere versies (tenzij -KeepOld).
    .PARAMETER Version
        Installeer een specifieke versie, bijvoorbeeld 0.2.0. Ook terug naar een oudere versie.
    .PARAMETER Prerelease
        Neem prereleases mee.
    .PARAMETER KeepOld
        Laat oudere versies staan.
    .PARAMETER Force
        Installeer ook als de versie al aanwezig of gelijk is.
    .EXAMPLE
        Update-AlignmentReadiness
    .EXAMPLE
        Update-AlignmentReadiness -Version 0.1.0 -KeepOld
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([pscustomobject])]
    param(
        [string] $Version,
        [switch] $Prerelease,
        [switch] $KeepOld,
        [switch] $Force
    )

    $installed = Get-AlignmentInstalledVersion
    $release = Get-AlignmentRelease -Version $Version -Prerelease:$Prerelease

    if (-not $Version -and -not $Force -and (Compare-AlignmentVersion $release.Version $installed) -le 0) {
        Write-Host "Je hebt al de nieuwste versie ($installed)."
        return
    }
    if (-not $release.ZipUrl) {
        throw "Release $($release.Tag) bevat geen pakket '$($release.ZipName)'."
    }

    $root = Get-AlignmentInstallRoot
    if (-not $PSCmdlet.ShouldProcess($root, "Installeren van AlignmentReadiness $($release.Version) (nu $installed)")) { return }

    $temp = Join-Path ([IO.Path]::GetTempPath()) ("alignmentreadiness-" + [guid]::NewGuid().Guid)
    New-Item -ItemType Directory -Path $temp | Out-Null
    try {
        $zip = Join-Path $temp $release.ZipName
        Invoke-WebRequest -Uri $release.ZipUrl -OutFile $zip -Headers @{ 'User-Agent' = 'AlignmentReadiness' } -ErrorAction Stop
        Expand-Archive -Path $zip -DestinationPath (Join-Path $temp 'x') -Force

        $source = Join-Path $temp 'x/AlignmentReadiness'
        $newManifestPath = Join-Path $source 'AlignmentReadiness.psd1'
        if (-not (Test-Path $newManifestPath)) { throw "Pakket bevat geen AlignmentReadiness.psd1." }
        $newManifest = Import-PowerShellDataFile $newManifestPath

        $target = Join-Path $root $newManifest.ModuleVersion
        if (Test-Path $target) {
            if (-not $Force -and -not $Version) { throw "Versie $($newManifest.ModuleVersion) staat al in $target. Gebruik -Force om te overschrijven." }
            Remove-Item $target -Recurse -Force
        }
        New-Item -ItemType Directory -Path $target -Force | Out-Null
        Copy-Item -Path (Join-Path $source '*') -Destination $target -Recurse -Force
        if ($IsWindows) {
            Get-ChildItem -Path $target -Recurse -File | Unblock-File
        }

        try {
            Install-AlignmentDependency -Dependency $newManifest.PrivateData.AlignmentReadiness.DependentModules
        }
        catch {
            Write-Warning "Module bijgewerkt, maar afhankelijke modules installeren lukte niet: $($_.Exception.Message). Controleer later met menuoptie 91."
        }
    }
    finally {
        Remove-Item $temp -Recurse -Force -ErrorAction SilentlyContinue
    }

    if (-not $KeepOld) {
        Get-ChildItem -Path $root -Directory |
            Where-Object { $_.FullName -ne (Resolve-Path $target).Path } |
            ForEach-Object {
                try {
                    Remove-Item $_.FullName -Recurse -Force -ErrorAction Stop
                    Write-Verbose "Oude versie verwijderd: $($_.Name)"
                }
                catch {
                    Write-Warning "Kon $($_.FullName) niet verwijderen (mogelijk in gebruik). Verwijder na een herstart handmatig."
                }
            }
    }

    Remove-Item (Join-Path (Get-AlignmentDataPath) 'updatecheck.json') -ErrorAction SilentlyContinue

    Write-Host "AlignmentReadiness $($release.Version) geinstalleerd. Laad opnieuw met: Import-Module AlignmentReadiness -Force" -ForegroundColor Green
    [pscustomobject]@{
        Previous = $installed
        Current  = $release.Version
        Path     = $target
    }
}

function Get-AlignmentInstallRoot {
    # Map AlignmentReadiness/ waarin de versiemappen staan.
    # Draait de module vanuit een versiemap, dan is dat de bovenliggende map;
    # anders (ontwikkelmap) de module-map van de gebruiker.
    [CmdletBinding()]
    [OutputType([string])]
    param()

    $leaf = Split-Path $script:ModuleRoot -Leaf
    $parsed = $null
    if ([version]::TryParse($leaf, [ref] $parsed)) {
        return (Split-Path $script:ModuleRoot -Parent)
    }

    $userPath = ($env:PSModulePath -split [IO.Path]::PathSeparator)[0]
    Join-Path $userPath 'AlignmentReadiness'
}
