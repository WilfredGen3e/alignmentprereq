function Start-AlignmentMenu {
    <#
    .SYNOPSIS
        Start het interactieve menu. Dit is het enige commando dat je hoeft te onthouden
        (of korter: alignment).
    .DESCRIPTION
        Controleert bij het starten de vereisten en of er een nieuwere versie is,
        en toont daarna een genummerd menu. Kies een nummer; het resultaat verschijnt in de console.
    .PARAMETER TenantId
        Optioneel: tenant (domein of ID) waarmee je wilt werken.
    .PARAMETER SkipUpdateCheck
        Sla de controle op een nieuwere versie over.
    .EXAMPLE
        alignment
    .EXAMPLE
        Start-AlignmentMenu -TenantId contoso.onmicrosoft.com
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Interactief menu; acties vragen zelf om bevestiging.')]
    [CmdletBinding()]
    param(
        [string] $TenantId,
        [switch] $SkipUpdateCheck
    )

    if ($TenantId) {
        $script:Session = [pscustomobject]@{ TenantId = $null; RequestedTenantId = $TenantId }
    }

    [void] (Invoke-AlignmentPrerequisiteCheck -Quiet)

    if (-not $SkipUpdateCheck -and $env:ALIGNMENTREADINESS_NOUPDATECHECK -ne '1') {
        try {
            $newer = Test-AlignmentUpdateAvailable
            if ($newer -and (Read-AlignmentConfirmation -Prompt "Versie $newer is beschikbaar (nu $(Get-AlignmentInstalledVersion)). Nu bijwerken?")) {
                Update-AlignmentReadiness | Out-Null
                Write-Host 'Start het menu opnieuw in een nieuwe sessie met: alignment' -ForegroundColor Green
                return
            }
        }
        catch {
            Write-Verbose "Updatecontrole overgeslagen: $($_.Exception.Message)"
        }
    }

    while ($true) {
        Show-AlignmentMenu
        $choice = (Read-Host 'Keuze').Trim()

        if ($choice -in @('0', 'q', 'exit')) { break }
        if ([string]::IsNullOrEmpty($choice)) { continue }

        $number = 0
        $option = if ([int]::TryParse($choice, [ref] $number)) {
            $script:MenuOptions | Where-Object Number -EQ $number | Select-Object -First 1
        }
        if (-not $option) {
            Write-Host "Onbekende keuze: $choice" -ForegroundColor Yellow
            continue
        }

        Write-Host ''
        Write-Host "== $($option.Label) ==" -ForegroundColor Cyan
        Invoke-AlignmentMenuOption -Option $option
        [void] (Read-Host 'Enter voor het menu')
    }
}
