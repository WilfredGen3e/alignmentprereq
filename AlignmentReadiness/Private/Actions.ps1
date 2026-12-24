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

function Assert-AlignmentActionPermission {
    # Apps van voor een nieuwe actie missen het recht daarvoor; dat vooraf duidelijk melden.
    [CmdletBinding()]
    param([Parameter(Mandatory)] [string] $Permission)

    Assert-AlignmentActionsEnabled
    if (@((Get-MgContext).Scopes) -notcontains $Permission) {
        throw "Deze app mist het recht $Permission. Verwijder de app (optie 4) en maak hem opnieuw aan met optie 1, met acties toegestaan."
    }
}

function Save-AlignmentBackup {
    # Schrijft een JSON-back-up en controleert of die leesbaar op schijf staat. Lukt dat niet, dan een fout.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [object] $InputObject,
        [Parameter(Mandatory)] [string] $Path
    )

    if (Test-Path -LiteralPath $Path) { throw "Back-up $Path bestaat al." }
    $InputObject | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $Path -Encoding utf8 -ErrorAction Stop
    $check = Get-Content -LiteralPath $Path -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
    if (-not $check) { throw "Back-up $Path is leeg." }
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
            # ID in de bestandsnaam: policynamen zijn niet uniek. Zonder geldige back-up wordt er niet verwijderd.
            $name = $item.Naam -replace '[^\w\-. ]', '_'
            if ($name.Length -gt 80) { $name = $name.Substring(0, 80) }
            Save-AlignmentBackup -InputObject $full -Path (Join-Path $backup "$name-$($item.Id).json")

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

function Disable-AlignmentUnusedSharedMailbox {
    <#
    .SYNOPSIS
        Schakelt de accounts uit van shared mailboxen waarop nooit is aangemeld: gekozen nummers of alles.
        De mailbox zelf blijft werken voor iedereen met rechten erop.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param()

    Assert-AlignmentActionPermission -Permission 'User.EnableDisableAccount.All'
    Assert-AlignmentExchange

    $data = Get-AlignmentSharedMailboxData
    # Heeft geen enkele gebruiker een aanmelding, dan klopt de data niet; niet alles als 'nooit aangemeld' behandelen.
    $anyActivity = @($data.UserById.Values | Where-Object { $_.signInActivity -and $_.signInActivity.lastSignInDateTime }).Count -gt 0
    if ($data.Mailbox.Count -gt 0 -and (-not $data.SignInKnown -or -not $anyActivity)) {
        throw 'Aanmeldgegevens niet beschikbaar (vereist Entra ID P1). Zonder die gegevens is niet vast te stellen op welke accounts nooit is aangemeld.'
    }

    $found = @(Select-AlignmentUnusedSharedMailbox -Mailbox $data.Mailbox -UserById $data.UserById | Sort-Object Naam)
    $synced = @($found | Where-Object LokaleAD)
    $candidates = @($found | Where-Object { -not $_.LokaleAD })

    Write-Host "Gecontroleerd: $($data.Mailbox.Count) shared mailbox(en)." -ForegroundColor DarkGray
    if ($synced.Count -gt 0) {
        Write-Host "$($synced.Count) account(s) komen uit de lokale AD en moeten daar worden uitgeschakeld:" -ForegroundColor Yellow
        $synced | ForEach-Object { Write-Host "  - $($_.Naam) ($($_.UPN))" }
    }
    if ($candidates.Count -eq 0) {
        Write-Host 'Geen shared mailboxen met een actief cloud-account waarop nooit is aangemeld.' -ForegroundColor Green
        return
    }

    Write-Host "Account staat aan en er is nooit aangemeld ($($candidates.Count)):"
    $selected = @(Select-AlignmentItem -Items $candidates -Columns Naam, UPN, Licentie, Aangemaakt -Title 'Welke accounts uitschakelen?' -Multiple -NoConfirmAll)
    if ($selected.Count -eq 0) {
        Write-Host 'Niets gekozen; er is niets uitgeschakeld.'
        return
    }

    Write-Host ''
    Write-Host 'Deze accounts worden uitgeschakeld (de mailbox blijft werken):' -ForegroundColor Yellow
    $selected | ForEach-Object { Write-Host "  - $($_.Naam) ($($_.UPN))" }
    if (-not (Read-AlignmentConfirmation -Prompt "Deze $($selected.Count) account(s) uitschakelen?" -Default $false)) {
        Write-Host 'Geannuleerd; er is niets uitgeschakeld.'
        return
    }

    $disabled = [System.Collections.Generic.List[object]]::new()
    foreach ($item in $selected) {
        if (-not $PSCmdlet.ShouldProcess($item.UPN, 'Account uitschakelen')) { continue }
        try {
            Invoke-AlignmentGraph -Uri "/v1.0/users/$($item.Id)" -Method PATCH -Body @{ accountEnabled = $false } | Out-Null
            Write-Host "  Uitgeschakeld: $($item.Naam)" -ForegroundColor Green
            $disabled.Add(($item | Select-Object Naam, UPN, Id))
        }
        catch {
            Write-Host "  Niet uitgeschakeld: $($item.Naam) - $($_.Exception.Message)" -ForegroundColor Red
        }
    }

    Write-Host ''
    Write-Host "$($disabled.Count) van $($selected.Count) uitgeschakeld."
    if ($disabled.Count -gt 0) {
        $file = Join-Path (Get-AlignmentBackupPath -Domain $script:Session.Domain) 'uitgeschakelde-accounts.json'
        try {
            Save-AlignmentBackup -InputObject @($disabled) -Path $file
            Write-Host "Lijst om terug te kunnen draaien: $file"
        }
        catch {
            Write-Host "Lijst opslaan lukte niet: $($_.Exception.Message)" -ForegroundColor Yellow
        }
    }
}

function Get-AlignmentGuestCleanupCandidate {
    # Op te ruimen gasten met hun groepen. Gasten met een adminrol of onleesbare lidmaatschappen vallen af.
    [CmdletBinding()]
    param()

    $select = 'id,displayName,mail,userPrincipalName,accountEnabled,createdDateTime,externalUserState,onPremisesSyncEnabled,signInActivity'
    try {
        $guests = @(Invoke-AlignmentGraph -Uri "/v1.0/users?`$filter=userType eq 'Guest'&`$select=$select&`$top=999" -All)
        # Controle dat de tenant echt aanmeldgegevens levert; anders lijkt iedereen 'nooit aangemeld'.
        $known = @($guests | Where-Object { $_.signInActivity }).Count -gt 0 -or
            @((Invoke-AlignmentGraph -Uri "/v1.0/users?`$filter=signInActivity/lastSignInDateTime ge 2020-01-01T00:00:00Z&`$select=id,signInActivity&`$top=1").value | Where-Object { $_ }).Count -gt 0
    }
    catch {
        if ((Get-AlignmentHttpStatus $_) -eq 403) { throw 'Aanmeldgegevens niet beschikbaar. Dit vereist Entra ID P1 in de tenant.' }
        throw
    }
    if (-not $known) { throw 'De tenant geeft geen aanmeldgegevens; daardoor is niet vast te stellen welke gasten ongebruikt zijn.' }

    $found = @(Select-AlignmentGuestCleanup -Guest $guests | Sort-Object Volgorde, Naam)
    Write-Host "Gecontroleerd: $($guests.Count) gastaccount(s)." -ForegroundColor DarkGray
    if ($found.Count -gt 0) { Write-Host "Groepen ophalen van $($found.Count) gast(en)..." -ForegroundColor DarkGray }

    $skipped = 0
    foreach ($guest in $found) {
        try { $memberOf = @(Invoke-AlignmentGraph -Uri "/v1.0/users/$($guest.Id)/memberOf?`$top=999" -All) }
        catch { $skipped++; continue }
        if (@($memberOf | Where-Object { $_.'@odata.type' -eq '#microsoft.graph.directoryRole' -or $_.isAssignableToRole }).Count -gt 0) { $skipped++; continue }

        $mail = @($memberOf | Where-Object { $_.mailEnabled }).Count
        $guest.Groepen = if ($mail -gt 0) { "krijgt mail via $mail groep(en)/team(s)" } else { "$($memberOf.Count) groep(en)" }
        $guest.Lidmaatschappen = @($memberOf | ForEach-Object { [pscustomobject]@{ Id = $_.id; Naam = $_.displayName } })
        $guest
    }
    if ($skipped -gt 0) {
        Write-Host "$skipped gast(en) niet aangeboden: adminrol, of lidmaatschappen niet uit te lezen." -ForegroundColor Yellow
    }
}

function Remove-AlignmentStaleGuest {
    <#
    .SYNOPSIS
        Verwijdert of blokkeert ongebruikte gastaccounts: gekozen nummers of alles, na bevestiging en met een lijst op schijf.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param()

    Assert-AlignmentActionPermission -Permission 'User.EnableDisableAccount.All'
    Assert-AlignmentActionPermission -Permission 'User.DeleteRestore.All'

    $candidates = @(Get-AlignmentGuestCleanupCandidate)
    if ($candidates.Count -eq 0) {
        Write-Host 'Geen gastaccounts om op te ruimen.' -ForegroundColor Green
        return
    }

    Write-Host "Gastaccounts om op te ruimen ($($candidates.Count)):"
    $candidates | Group-Object Reden | ForEach-Object { Write-Host "  $($_.Count)x $($_.Name)" }
    $selected = @(Select-AlignmentItem -Items $candidates -Columns Naam, Mail, Reden, Aangemaakt, Laatste, Groepen -Title 'Welke gasten?' -Multiple -NoConfirmAll)
    if ($selected.Count -eq 0) {
        Write-Host 'Niets gekozen; er is niets gewijzigd.'
        return
    }

    $delete = switch ((Read-Host 'Wat doen? 1 = verwijderen (30 dagen terug te halen), 2 = alleen uitschakelen, Enter = annuleren').Trim()) {
        '1' { $true }
        '2' { $false }
        default { $null }
    }
    if ($null -eq $delete) {
        Write-Host 'Geannuleerd; er is niets gewijzigd.'
        return
    }
    if (-not $delete) {
        $selected = @($selected | Where-Object AccountAan)
        if ($selected.Count -eq 0) {
            Write-Host 'De gekozen accounts staan al uit.'
            return
        }
    }
    $verb = if ($delete) { 'verwijderen' } else { 'uitschakelen' }
    $done = if ($delete) { 'verwijderd' } else { 'uitgeschakeld' }

    Write-Host ''
    Write-Host "Deze gasten $($verb):" -ForegroundColor Yellow
    $selected | ForEach-Object { Write-Host "  - $($_.Naam) <$($_.Mail)>" }
    $mail = @($selected | Where-Object Groepen -Like 'krijgt mail*').Count
    if ($delete -and $mail -gt 0) {
        Write-Host "Let op: $mail van hen krijgen mail via een groep of team, ook zonder aan te melden. Die mail stopt." -ForegroundColor Yellow
    }
    if (-not (Read-AlignmentConfirmation -Prompt "Deze $($selected.Count) gast(en) $($verb)?" -Default $false)) {
        Write-Host 'Geannuleerd; er is niets gewijzigd.'
        return
    }
    if (-not $PSCmdlet.ShouldProcess("$($selected.Count) gast(en)", $verb)) { return }

    # Eerst de lijst met groepen op schijf; lukt dat niet, dan gebeurt er niets.
    $file = Join-Path (Get-AlignmentBackupPath -Domain $script:Session.Domain) "gasten-$verb.json"
    Save-AlignmentBackup -InputObject @($selected | Select-Object Naam, Mail, Id, Reden, Aangemaakt, Laatste, Lidmaatschappen) -Path $file

    $count = 0
    foreach ($item in $selected) {
        try {
            if ($delete) { Invoke-AlignmentGraph -Uri "/v1.0/users/$($item.Id)" -Method DELETE | Out-Null }
            else { Invoke-AlignmentGraph -Uri "/v1.0/users/$($item.Id)" -Method PATCH -Body @{ accountEnabled = $false } | Out-Null }
            Write-Host "  $($done): $($item.Naam)" -ForegroundColor Green
            $count++
        }
        catch {
            Write-Host "  Niet $($done): $($item.Naam) - $($_.Exception.Message)" -ForegroundColor Red
        }
    }

    Write-Host ''
    Write-Host "$count van $($selected.Count) $done. Lijst met groepen: $file"
    if ($delete -and $count -gt 0) {
        Write-Host 'Terughalen kan 30 dagen in Entra: Gebruikers > Verwijderde gebruikers.'
    }
}
