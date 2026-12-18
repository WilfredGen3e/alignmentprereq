function Get-AlignmentPrerequisiteStatus {
    <#
    .SYNOPSIS
        Status van PowerShell-versie en afhankelijke modules.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param()

    $required = [version] $script:Manifest.PowerShellVersion
    $current = $PSVersionTable.PSVersion
    [pscustomobject]@{
        Name     = 'PowerShell'
        Required = ">= $required"
        Found    = $current.ToString()
        Ok       = ([version] "$($current.Major).$($current.Minor)") -ge $required
    }

    foreach ($dep in $script:Manifest.PrivateData.AlignmentReadiness.DependentModules) {
        $found = Get-Module -ListAvailable -Name $dep.Name |
            Sort-Object Version -Descending |
            Select-Object -First 1
        [pscustomobject]@{
            Name     = $dep.Name
            Required = ">= $($dep.MinimumVersion)"
            Found    = if ($found) { $found.Version.ToString() } else { '-' }
            Ok       = [bool] ($found -and $found.Version -ge [version] $dep.MinimumVersion)
        }
    }
}

function Invoke-AlignmentPrerequisiteCheck {
    <#
    .SYNOPSIS
        Controleert de vereisten en biedt aan ontbrekende modules te installeren.
        Geeft $true terug als alles in orde is.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [switch] $Quiet
    )

    $status = @(Get-AlignmentPrerequisiteStatus)
    $missing = @($status | Where-Object { -not $_.Ok })

    if ($missing.Count -eq 0) {
        if (-not $Quiet) {
            $status | Format-Table Name, Required, Found -AutoSize | Out-Host
            Write-Host 'Alle vereisten zijn aanwezig.' -ForegroundColor Green
        }
        return $true
    }

    $status | Format-Table Name, Required, Found, Ok -AutoSize | Out-Host

    if ($missing | Where-Object Name -EQ 'PowerShell') {
        Write-Host "PowerShell $($script:Manifest.PowerShellVersion) of nieuwer is nodig: https://aka.ms/powershell" -ForegroundColor Red
        return $false
    }

    if (Read-AlignmentConfirmation -Prompt "Ontbrekende modules nu installeren ($($missing.Name -join ', '))?") {
        Install-AlignmentDependency
        return (@(Get-AlignmentPrerequisiteStatus | Where-Object { -not $_.Ok }).Count -eq 0)
    }

    Write-Host 'Zonder deze modules werken de opties voor tenants niet.' -ForegroundColor Yellow
    $false
}
