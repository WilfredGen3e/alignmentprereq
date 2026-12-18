function ConvertTo-AlignmentVersion {
    <#
    .SYNOPSIS
        Zet een versie of tag ('v0.2.0', '0.2.0-beta1') om naar basisversie + prerelease-label.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [string] $Value
    )

    $text = $Value.Trim()
    if ($text -match '^[vV]') { $text = $text.Substring(1) }

    if ($text -notmatch '^(?<base>\d+(\.\d+){1,3})(-(?<pre>[0-9A-Za-z.-]+))?$') {
        throw "Ongeldige versie: '$Value'"
    }

    [pscustomobject]@{
        Version    = [version] $Matches['base']
        PreRelease = $Matches['pre']
        Text       = $text
    }
}

function Compare-AlignmentVersion {
    <#
    .SYNOPSIS
        Vergelijkt twee versies. Geeft -1 (A ouder), 0 (gelijk) of 1 (A nieuwer).
        Een prerelease is ouder dan de release met dezelfde basisversie.
    #>
    [CmdletBinding()]
    [OutputType([int])]
    param(
        [Parameter(Mandatory)] [string] $ReferenceVersion,
        [Parameter(Mandatory)] [string] $DifferenceVersion
    )

    $a = ConvertTo-AlignmentVersion $ReferenceVersion
    $b = ConvertTo-AlignmentVersion $DifferenceVersion

    $result = $a.Version.CompareTo($b.Version)
    if ($result -ne 0) { return [math]::Sign($result) }

    $aPre = [string]::IsNullOrEmpty($a.PreRelease)
    $bPre = [string]::IsNullOrEmpty($b.PreRelease)
    if ($aPre -and $bPre) { return 0 }
    if ($aPre) { return 1 }
    if ($bPre) { return -1 }
    return [math]::Sign([string]::CompareOrdinal($a.PreRelease, $b.PreRelease))
}

function Get-AlignmentInstalledVersion {
    <#
    .SYNOPSIS
        Versie van de geladen module, inclusief prerelease-label uit het manifest.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()

    $version = [string] $script:Manifest.ModuleVersion
    $pre = $script:Manifest.PrivateData.PSData['Prerelease']
    if ($pre) { "$version-$pre" } else { $version }
}
