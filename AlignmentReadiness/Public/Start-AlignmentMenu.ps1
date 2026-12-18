function Start-AlignmentMenu {
    <#
    .SYNOPSIS
        Start het interactieve menu. Dit is het enige commando dat je hoeft te onthouden
        (of korter: alignment).
    .DESCRIPTION
        Controleert bij het starten de vereisten en of er een nieuwere versie is,
        en toont daarna een genummerd menu. Kies een nummer; het resultaat verschijnt in de console.
    .PARAMETER TenantId
        Optioneel: tenant (domein of ID) waarmee je direct wilt verbinden, als er een geldige app voor is.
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

    # Nieuwere versie al op schijf (bijv. bijgewerkt in een eerdere sessie)? Dan die gebruiken.
    if (Invoke-AlignmentReload) { return }

    [void] (Invoke-AlignmentPrerequisiteCheck -Quiet)

    if (-not $SkipUpdateCheck -and $env:ALIGNMENTREADINESS_NOUPDATECHECK -ne '1') {
        try {
            $newer = Test-AlignmentUpdateAvailable
            if ($newer) {
                # De cache kan achterlopen; bij een gevonden update de actuele versie opvragen.
                try { $newer = (Get-AlignmentRelease -TimeoutSec 5).Version } catch { Write-Verbose 'Actuele versie niet opgehaald.' }
            }
            if ($newer -and (Read-AlignmentConfirmation -Prompt "Versie $newer is beschikbaar (nu $(Get-AlignmentInstalledVersion)). Nu bijwerken?")) {
                Update-AlignmentReadiness | Out-Null
                if (Invoke-AlignmentReload) { return }
                Write-Host 'Start het menu opnieuw met: alignment' -ForegroundColor Green
                return
            }
        }
        catch {
            Write-Verbose "Updatecontrole overgeslagen: $($_.Exception.Message)"
        }
    }

    # Direct verbinden als dat kan: opgegeven tenant, of de enige opgeslagen tenant met geldig certificaat.
    if (-not $script:Session) {
        try {
            $valid = @(Get-AlignmentTenantConfig | Where-Object CertificateValid)
            $target = if ($TenantId) {
                $valid | Where-Object { $_.TenantId -eq $TenantId -or $_.DefaultDomain -eq $TenantId -or $_.InitialDomain -eq $TenantId } | Select-Object -First 1
            }
            elseif ($valid.Count -eq 1 -and (Read-AlignmentConfirmation -Prompt "Verbinden met $($valid[0].DefaultDomain)?")) {
                $valid[0]
            }
            if ($target) { Connect-AlignmentTenant -TenantId $target.TenantId }
            elseif ($TenantId) { Write-Host "Geen geldige app voor $TenantId op deze computer. Kies optie 1 of 2." -ForegroundColor Yellow }
        }
        catch {
            Write-Host "Verbinden mislukt: $($_.Exception.Message)" -ForegroundColor Yellow
        }
    }

    while ($true) {
        Show-AlignmentMenu
        $choice = (Read-Host 'Keuze').Trim()

        if ($choice -in @('0', 'q', 'exit')) {
            Exit-AlignmentMenu
            break
        }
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

        # Na bijwerken (optie 90) direct de nieuwe versie laden; de verbinding blijft bewaard op schijf.
        if ($option.Number -eq 90 -and (Invoke-AlignmentReload)) { return }
    }
}
