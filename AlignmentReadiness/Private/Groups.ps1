# Actie 26: alleen leden van een groep mogen nog Microsoft 365-groepen en teams aanmaken.
# De app van de module leest alleen; wijzigen gaat met een aparte login als klantadmin.

$script:GroupUnifiedTemplateId = '62375ab9-6b52-47ed-826b-58e47e0e304b'
$script:TeamsCreatorGroupName = 'sg-Teams-Creators'
$script:GroupCreationScopes = @('GroupSettings.ReadWrite.All', 'Group.ReadWrite.All')

function Get-AlignmentGroupCreationState {
    <#
    .SYNOPSIS
        Wie mag er nu Microsoft 365-groepen maken? Setting is $null als de tenant nog nooit is ingesteld (iedereen mag).
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param()

    $setting = @(Invoke-AlignmentGraph -Uri '/v1.0/groupSettings' -All | Where-Object { $_.templateId -eq $script:GroupUnifiedTemplateId }) | Select-Object -First 1
    $values = @{}
    foreach ($v in @($setting.values | Where-Object { $_ })) { $values[[string] $v.name] = [string] $v.value }
    [pscustomobject]@{
        Setting    = $setting
        Restricted = $values['EnableGroupCreation'] -eq 'false'
        GroupId    = [string] $values['GroupCreationAllowedGroupId']
    }
}

function Merge-AlignmentSettingValue {
    # Alle waarden met de wijzigingen erin. Graph vervangt de hele lijst, dus wat hier ontbreekt raakt de tenant kwijt.
    [CmdletBinding()]
    param([object[]] $Current = @(), [Parameter(Mandatory)] [hashtable] $Change)

    $names = @($Current | Where-Object { $_ } | ForEach-Object { [string] $_.name })
    foreach ($v in $Current | Where-Object { $_ }) {
        @{ name = [string] $v.name; value = if ($Change.ContainsKey([string] $v.name)) { [string] $Change[[string] $v.name] } else { [string] $v.value } }
    }
    foreach ($name in $Change.Keys | Where-Object { $names -notcontains $_ } | Sort-Object) { @{ name = $name; value = [string] $Change[$name] } }
}

function Set-AlignmentGroupCreationSetting {
    # Schrijft alleen de twee waarden voor het aanmaken van groepen; de rest blijft gelijk. Controleert het resultaat.
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)] [bool] $Restricted, [AllowEmptyString()] [string] $GroupId = '')

    if (-not $PSCmdlet.ShouldProcess('Microsoft 365-groepen', 'Instelling voor aanmaken wijzigen')) { return }

    $change = @{ EnableGroupCreation = if ($Restricted) { 'false' } else { 'true' }; GroupCreationAllowedGroupId = $GroupId }
    # Vlak voor het schrijven opnieuw lezen, zodat een tussentijdse wijziging niet verloren gaat.
    $setting = (Get-AlignmentGroupCreationState).Setting
    if ($setting) {
        Invoke-AlignmentGraph -Uri "/v1.0/groupSettings/$($setting.id)" -Method PATCH -Body @{ values = @(Merge-AlignmentSettingValue -Current $setting.values -Change $change) } | Out-Null
    }
    else {
        $template = Invoke-AlignmentGraph -Uri "/v1.0/groupSettingTemplates/$script:GroupUnifiedTemplateId"
        $default = @($template.values | ForEach-Object { @{ name = $_.name; value = $_.defaultValue } })
        Invoke-AlignmentGraph -Uri '/v1.0/groupSettings' -Method POST -Body @{
            templateId = $script:GroupUnifiedTemplateId
            values     = @(Merge-AlignmentSettingValue -Current $default -Change $change)
        } | Out-Null
    }

    $after = Get-AlignmentGroupCreationState
    if ($after.Restricted -ne $Restricted -or $after.GroupId -ne $GroupId) {
        Write-Host 'De wijziging is verstuurd, maar nog niet terug te lezen. Controleer dit straks met optie 26.' -ForegroundColor Yellow
    }
}

function Select-AlignmentGroupCreator {
    <#
    .SYNOPSIS
        Gebruikers die een Microsoft 365-groep of team maakten, uit de audit logs. Meeste eerst.
    #>
    [CmdletBinding()]
    param([object[]] $Audit = @())

    $hits = foreach ($a in $Audit) {
        if (-not $a.initiatedBy -or -not $a.initiatedBy.user -or -not $a.initiatedBy.user.id) { continue }
        if ($a.result -and $a.result -ne 'success') { continue }
        $unified = @($a.targetResources | Where-Object {
                $_.groupType -eq 'unifiedGroups' -or
                @($_.modifiedProperties | Where-Object { $_.displayName -like 'GroupType*' -and "$($_.newValue)" -match 'Unified' }).Count -gt 0
            }).Count -gt 0
        if ($unified) { [pscustomobject]@{ Id = [string] $a.initiatedBy.user.id; Datum = [datetime] $a.activityDateTime } }
    }
    $hits | Where-Object { $_ } | Group-Object Id | ForEach-Object {
        [pscustomobject]@{ Id = $_.Name; Aantal = $_.Count; Laatste = ($_.Group.Datum | Sort-Object -Descending | Select-Object -First 1) }
    } | Sort-Object @{ Expression = 'Aantal'; Descending = $true }, Id
}

function Resolve-AlignmentMemberUser {
    # Zoekt een gebruiker op ID of UPN. Gasten en uitgeschakelde accounts geven een melding en niets terug.
    [CmdletBinding()]
    param([Parameter(Mandatory)] [string] $Identity)

    try { $u = Invoke-AlignmentGraph -Uri "/v1.0/users/$([uri]::EscapeDataString($Identity))?`$select=id,displayName,userPrincipalName,accountEnabled,userType" }
    catch {
        if ((Get-AlignmentHttpStatus $_) -notin 400, 404) { throw }
        Write-Host "  Niet gevonden: $Identity" -ForegroundColor Yellow
        return
    }
    if ("$($u.userType)" -eq 'Guest') { Write-Host "  Overgeslagen, gastaccount: $($u.userPrincipalName)" -ForegroundColor Yellow; return }
    if (-not $u.accountEnabled) { Write-Host "  Overgeslagen, account staat uit: $($u.userPrincipalName)" -ForegroundColor Yellow; return }
    [pscustomobject]@{ Id = [string] $u.id; Naam = $u.displayName; UPN = $u.userPrincipalName }
}

function Get-AlignmentGroupCreatorCandidate {
    # Wie maakte de laatste 30 dagen groepen of teams? Zonder audit logs een melding en een lege lijst.
    [CmdletBinding()]
    param([int] $Days = 30)

    $from = (Get-Date).ToUniversalTime().AddDays(-$Days).ToString('yyyy-MM-ddTHH:mm:ssZ')
    try { $audit = @(Invoke-AlignmentGraph -Uri "/v1.0/auditLogs/directoryAudits?`$filter=activityDisplayName eq 'Add group' and activityDateTime ge $from&`$top=999" -All) }
    catch {
        Write-Host "Audit logs niet beschikbaar: $($_.Exception.Message)" -ForegroundColor Yellow
        return
    }
    foreach ($c in @(Select-AlignmentGroupCreator -Audit $audit)) {
        $user = Resolve-AlignmentMemberUser -Identity $c.Id
        if ($user) { [pscustomobject]@{ Id = $user.Id; Naam = $user.Naam; UPN = $user.UPN; Gemaakt = "$($c.Aantal)x"; Laatste = Format-AlignmentDate $c.Laatste } }
    }
}

function Find-AlignmentCreatorGroup {
    # Bestaande groep met deze naam, of niets. Weigert als de naam niet uniek is of de groep niet geschikt is.
    [CmdletBinding()]
    param([Parameter(Mandatory)] [string] $Name)

    $filter = [uri]::EscapeDataString("displayName eq '$($Name -replace "'", "''")'")
    $found = @(Invoke-AlignmentGraph -Uri "/v1.0/groups?`$filter=$filter&`$select=id,displayName,securityEnabled,groupTypes,onPremisesSyncEnabled" -All | Where-Object { $_ })
    if ($found.Count -eq 0) { return }
    if ($found.Count -gt 1) { throw "Er zijn $($found.Count) groepen met de naam '$Name'. Kies een andere naam." }
    $group = $found[0]
    if (-not $group.securityEnabled -and $group.groupTypes -notcontains 'Unified') { throw "'$Name' is een distributielijst. Kies een beveiligingsgroep of Microsoft 365-groep." }
    $group
}

function Add-AlignmentGroupMember {
    # Voegt leden toe; een net gemaakte groep is soms nog niet overal bekend. Geeft het aantal gelukte terug.
    [CmdletBinding()]
    [OutputType([int])]
    param([Parameter(Mandatory)] [string] $GroupId, [object[]] $Member = @())

    $count = 0
    foreach ($m in $Member) {
        for ($attempt = 1; $true; $attempt++) {
            try {
                Invoke-AlignmentGraph -Uri "/v1.0/groups/$GroupId/members/`$ref" -Method POST -Body @{ '@odata.id' = "https://graph.microsoft.com/v1.0/directoryObjects/$($m.Id)" } | Out-Null
                Write-Host "  Toegevoegd: $($m.Naam)" -ForegroundColor Green
                $count++
                break
            }
            catch {
                if ((Get-AlignmentHttpStatus $_) -eq 404 -and $attempt -lt 6) { Start-Sleep -Seconds 5; continue }
                Write-Host "  Niet toegevoegd: $($m.Naam) - $($_.Exception.Message)" -ForegroundColor Red
                break
            }
        }
    }
    $count
}

function Invoke-AlignmentAsAdmin {
    # Voert een blok uit met een login als klantadmin en gaat daarna terug naar de verbinding van de app.
    [CmdletBinding()]
    param([Parameter(Mandatory)] [string[]] $Scopes, [Parameter(Mandatory)] [string] $Reason, [Parameter(Mandatory)] [scriptblock] $Script)

    $tenantId = $script:Session.TenantId
    try {
        Connect-AlignmentDelegated -TenantId $tenantId -Scopes $Scopes -Reason $Reason | Out-Null
        & $Script
    }
    finally {
        try { Connect-AlignmentTenant -TenantId $tenantId -Quiet }
        catch {
            Write-Host "Opnieuw verbinden met de app lukte niet: $($_.Exception.Message)" -ForegroundColor Yellow
            Disconnect-AlignmentTenant
        }
    }
}

function Set-AlignmentTeamsCreator {
    <#
    .SYNOPSIS
        Beperkt het aanmaken van Microsoft 365-groepen en teams tot leden van een groep, of heft die beperking op.
        Toont eerst de huidige stand en wie er nu groepen maakt. Wijzigt pas na bevestiging en met back-up.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param()

    $domain = $script:Session.Domain
    $state = Get-AlignmentGroupCreationState
    $currentName = ''
    if ($state.GroupId) {
        try { $currentName = (Invoke-AlignmentGraph -Uri "/v1.0/groups/$($state.GroupId)?`$select=id,displayName").displayName }
        catch {
            if ((Get-AlignmentHttpStatus $_) -ne 404) { throw }
            $currentName = "verwijderde groep $($state.GroupId)"
        }
    }

    Write-Host 'Wie mag nu Microsoft 365-groepen en teams aanmaken? ' -NoNewline
    if (-not $state.Restricted) { Write-Host 'iedereen' -ForegroundColor Yellow }
    elseif ($currentName) { Write-Host "alleen beheerders en leden van $currentName" -ForegroundColor Green }
    else { Write-Host 'alleen beheerders' -ForegroundColor Green }
    Write-Host '  Dit geldt ook voor groepen vanuit Outlook, SharePoint, Planner en Viva Engage. Bestaande teams blijven werken.' -ForegroundColor DarkGray

    $lift = $false
    if ($state.Restricted) {
        switch ((Read-Host 'Wat doen? 1 = groep of leden wijzigen, 2 = beperking opheffen (iedereen mag weer), Enter = annuleren').Trim()) {
            '1' { }
            '2' { $lift = $true }
            default { Write-Host 'Er is niets gewijzigd.'; return }
        }
    }

    $group = $null; $name = ''; $members = @(); $add = @()
    if (-not $lift) {
        $name = (Read-Host "Naam van de groep (Enter = $script:TeamsCreatorGroupName)").Trim()
        if (-not $name) { $name = $script:TeamsCreatorGroupName }
        $group = Find-AlignmentCreatorGroup -Name $name
        if ($group) {
            $members = @(Invoke-AlignmentGraph -Uri "/v1.0/groups/$($group.id)/members?`$select=id,displayName&`$top=999" -All | Where-Object { $_ })
            Write-Host "$name bestaat al, met $($members.Count) lid/leden."
        }
        else { Write-Host "$name bestaat nog niet en wordt aangemaakt als beveiligingsgroep." }

        if ($group -and ($group.onPremisesSyncEnabled -or $group.groupTypes -contains 'DynamicMembership')) {
            Write-Host 'De leden van deze groep beheer je in de lokale AD of via de dynamische regel; toevoegen kan hier niet.' -ForegroundColor Yellow
        }
        else {
            $have = @($members | ForEach-Object { [string] $_.id })
            Write-Host 'Audit logs lezen...' -ForegroundColor DarkGray
            $candidates = @(Get-AlignmentGroupCreatorCandidate | Where-Object { $have -notcontains $_.Id })
            if ($candidates.Count -gt 0) {
                Write-Host 'Maakten de laatste 30 dagen een groep of team en zijn nog geen lid:'
                $add = @(Select-AlignmentItem -Items $candidates -Columns Naam, UPN, Gemaakt, Laatste -Title 'Wie toevoegen?' -Multiple -NoConfirmAll)
            }
            else { Write-Host 'Geen nieuwe kandidaten gevonden in de audit logs van de laatste 30 dagen.' }

            foreach ($upn in (Read-Host 'Anderen toevoegen? UPN''s met een komma ertussen (Enter = geen)') -split '[,;\s]+' | Where-Object { $_ }) {
                $user = Resolve-AlignmentMemberUser -Identity $upn
                if ($user -and $have -notcontains $user.Id) { $add += $user }
            }
            $add = @($add | Where-Object { $_ } | Sort-Object Id -Unique | Sort-Object Naam)
        }

        if ($members.Count + $add.Count -eq 0) {
            Write-Host 'De groep zou leeg zijn: dan kan geen enkele gewone gebruiker nog een team maken. Er is niets gewijzigd.' -ForegroundColor Yellow
            return
        }
    }

    Write-Host ''
    Write-Host 'Dit gaat er gebeuren:' -ForegroundColor Yellow
    if ($lift) { Write-Host '  - Iedereen mag weer groepen en teams aanmaken. De groep zelf blijft bestaan.' }
    else {
        if (-not $group) { Write-Host "  - Beveiligingsgroep $name aanmaken" }
        $add | ForEach-Object { Write-Host "  - Lid toevoegen: $($_.Naam) ($($_.UPN))" }
        Write-Host "  - Alleen leden van $name (en beheerders) mogen nog groepen en teams aanmaken"
        if ($state.Restricted -and $currentName -and (-not $group -or [string] $group.id -ne $state.GroupId)) { Write-Host "  - Let op: dit vervangt de huidige groep $currentName" -ForegroundColor Yellow }
        Write-Host '  De beheerder en de leden van de groep hebben Entra ID P1 nodig (zit in Business Premium).' -ForegroundColor DarkGray
    }
    if (-not (Read-AlignmentConfirmation -Prompt 'Doorgaan? (vraagt een login als klantadmin)' -Default $false)) {
        Write-Host 'Geannuleerd; er is niets gewijzigd.'
        return
    }
    if (-not $PSCmdlet.ShouldProcess($domain, 'Aanmaken van Microsoft 365-groepen instellen')) { return }

    # Eerst de huidige instellingen op schijf; lukt dat niet, dan gebeurt er niets.
    $file = Join-Path (Get-AlignmentBackupPath -Domain $domain) 'groepsinstellingen.json'
    Save-AlignmentBackup -InputObject $state -Path $file

    Invoke-AlignmentAsAdmin -Scopes $script:GroupCreationScopes -Reason 'aanmaken van teams instellen (optie 26)' -Script {
        if ($lift) {
            Set-AlignmentGroupCreationSetting -Restricted $false -GroupId '' -Confirm:$false
            Write-Host 'Opgeheven: iedereen mag weer groepen en teams aanmaken.' -ForegroundColor Green
            return
        }

        $id = if ($group) { [string] $group.id } else {
            $new = Invoke-AlignmentGraph -Uri '/v1.0/groups' -Method POST -Body @{
                displayName     = $name
                description     = 'Leden mogen Microsoft 365-groepen en teams aanmaken.'
                mailEnabled     = $false
                mailNickname    = "sg$([guid]::NewGuid().ToString('N').Substring(0, 12))"
                securityEnabled = $true
            }
            Write-Host "  Groep aangemaakt: $name" -ForegroundColor Green
            [string] $new.id
        }
        $added = Add-AlignmentGroupMember -GroupId $id -Member $add
        # Pas beperken als er echt iemand in de groep zit.
        if ($members.Count + $added -eq 0) { throw "Geen enkel lid toegevoegd aan $name; het aanmaken van teams is niet beperkt." }

        Set-AlignmentGroupCreationSetting -Restricted $true -GroupId $id -Confirm:$false
        Write-Host "Ingesteld: alleen leden van $name mogen nog groepen en teams aanmaken." -ForegroundColor Green
    }
    Write-Host 'Het kan 30 minuten of langer duren voordat dit overal werkt.' -ForegroundColor DarkGray
    Write-Host "Vorige instellingen: $file"
}
