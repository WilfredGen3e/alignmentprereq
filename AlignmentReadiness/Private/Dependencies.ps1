function Install-AlignmentDependency {
    <#
    .SYNOPSIS
        Installeert ontbrekende afhankelijke modules (Graph, Exchange Online) voor de huidige gebruiker.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        # Standaard de lijst uit het geladen manifest; Update-AlignmentReadiness geeft die van de nieuwe versie mee.
        [hashtable[]] $Dependency = $script:Manifest.PrivateData.AlignmentReadiness.DependentModules
    )

    foreach ($dep in $Dependency) {
        $present = Get-Module -ListAvailable -Name $dep.Name |
            Where-Object { $_.Version -ge [version] $dep.MinimumVersion } |
            Select-Object -First 1

        if ($present) {
            Write-Verbose "$($dep.Name) $($present.Version) aanwezig."
            continue
        }

        if (-not $PSCmdlet.ShouldProcess($dep.Name, "Installeren (minimaal $($dep.MinimumVersion))")) { continue }

        Write-Host "Installeren: $($dep.Name) >= $($dep.MinimumVersion)"
        if (Get-Command Install-PSResource -ErrorAction SilentlyContinue) {
            Install-PSResource -Name $dep.Name -Version "[$($dep.MinimumVersion), )" -Scope CurrentUser -TrustRepository -Quiet -ErrorAction Stop
        }
        else {
            Install-Module -Name $dep.Name -MinimumVersion $dep.MinimumVersion -Scope CurrentUser -Force -AllowClobber -ErrorAction Stop
        }
    }
}
