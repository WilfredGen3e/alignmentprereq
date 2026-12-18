function Get-AlignmentReadinessVersion {
    <#
    .SYNOPSIS
        Toont de geinstalleerde versie en, met -Online, de nieuwste versie in de repository.
    .EXAMPLE
        Get-AlignmentReadinessVersion -Online
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [switch] $Online
    )

    $installed = Get-AlignmentInstalledVersion
    $result = [ordered]@{
        Installed  = $installed
        Path       = $script:ModuleRoot
        Repository = "https://github.com/$script:Repository"
    }

    if ($Online) {
        try {
            $latest = Get-AlignmentRelease
            $result.Latest = $latest.Version
            $result.UpdateAvailable = (Compare-AlignmentVersion $latest.Version $installed) -gt 0
        }
        catch {
            $result.Latest = 'onbekend (geen release of geen verbinding)'
            $result.UpdateAvailable = $false
        }
    }

    [pscustomobject] $result
}
