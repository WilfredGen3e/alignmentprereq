# Acties achter de menuopties 20+. Elke actie: selectie, bevestiging, back-up, verslag.

function Get-AlignmentBackupPath {
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] [string] $Domain)

    $dir = Join-Path (Join-Path (Join-Path (Get-AlignmentDataPath) 'backups') $Domain) (Get-Date -Format 'yyyyMMdd-HHmmss')
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $dir
}

function Assert-AlignmentActionsEnabled {
    if (-not $script:Session.Config.ActionsEnabled) {
        throw 'Deze app mag alleen lezen. Verwijder de app (optie 4) en maak hem opnieuw aan met optie 1; beantwoord "Ook acties toestaan?" met j.'
    }
}

function Remove-AlignmentDisabledCAPolicy {
    <#
    .SYNOPSIS
        Verwijdert uitgeschakelde CA-policies die de gebruiker selecteert, na bevestiging en met JSON-back-up.
        Microsoft-managed en report-only policies worden niet aangeboden.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param()

    Assert-AlignmentActionsEnabled

    $candidates = @(Invoke-AlignmentGraph -Uri '/v1.0/identity/conditionalAccess/policies' -All |
            Where-Object { $_.state -eq 'disabled' -and -not (Test-AlignmentMicrosoftManagedPolicy $_) } |
            Sort-Object { $_.displayName } |
            ForEach-Object {
                [pscustomobject]@{
                    Naam      = $_.displayName
                    Gewijzigd = Format-AlignmentDate ($(if ($_.modifiedDateTime) { $_.modifiedDateTime } else { $_.createdDateTime }))
                    Id        = $_.id
                }
            })

    if ($candidates.Count -eq 0) {
        Write-Host 'Er zijn geen uitgeschakelde CA-policies om op te ruimen.' -ForegroundColor Green
        return
    }

    Write-Host "Uitgeschakelde CA-policies ($($candidates.Count)), zonder Microsoft-managed en report-only:"
    $selected = @(Select-AlignmentItem -Items $candidates -Columns Naam, Gewijzigd -Title 'Welke verwijderen?' -Multiple)
    if ($selected.Count -eq 0) {
        Write-Host 'Niets gekozen; er is niets verwijderd.'
        return
    }

    Write-Host ''
    Write-Host 'Deze policies worden verwijderd:' -ForegroundColor Yellow
    $selected | ForEach-Object { Write-Host "  - $($_.Naam)" }
    if (-not (Read-AlignmentConfirmation -Prompt "Weet je het zeker? ($($selected.Count) policy/policies, met back-up)" -Default $false)) {
        Write-Host 'Geannuleerd; er is niets verwijderd.'
        return
    }

    $backup = Get-AlignmentBackupPath -Domain $script:Session.Domain
    $removed = 0
    foreach ($item in $selected) {
        if (-not $PSCmdlet.ShouldProcess($item.Naam, 'CA-policy verwijderen')) { continue }
        try {
            $full = Invoke-AlignmentGraph -Uri "/v1.0/identity/conditionalAccess/policies/$($item.Id)"
            $file = Join-Path $backup (($item.Naam -replace '[^\w\-. ]', '_') + ".json")
            $full | ConvertTo-Json -Depth 20 | Set-Content -Path $file -Encoding utf8

            Invoke-AlignmentGraph -Uri "/v1.0/identity/conditionalAccess/policies/$($item.Id)" -Method DELETE | Out-Null
            Write-Host "  Verwijderd: $($item.Naam)" -ForegroundColor Green
            $removed++
        }
        catch {
            Write-Host "  Niet verwijderd: $($item.Naam) - $($_.Exception.Message)" -ForegroundColor Red
        }
    }

    Write-Host ''
    Write-Host "$removed van $($selected.Count) verwijderd. Back-up: $backup"
}
