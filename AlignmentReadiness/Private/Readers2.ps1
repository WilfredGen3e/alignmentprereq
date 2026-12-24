# Uitleesfuncties achter de menuopties 30-49. Alles read-only.

# ---- 30. Licenties -------------------------------------------------------------

# Functie -> service plan(s) in subscribedSkus die die functie leveren.
$script:LicenseFeatures = [ordered]@{
    'Entra ID P1'               = @('AAD_PREMIUM')
    'Entra ID P2'               = @('AAD_PREMIUM_P2')
    'Defender for Office 365 P1' = @('ATP_ENTERPRISE')
    'Defender for Office 365 P2' = @('THREAT_INTELLIGENCE')
    'Intune'                    = @('INTUNE_A')
    'Exchange Online'           = @('EXCHANGE_S_STANDARD', 'EXCHANGE_S_ENTERPRISE', 'EXCHANGE_S_DESKLESS', 'EXCHANGE_S_ESSENTIALS')
}

# Wat elke functie in deze module mogelijk maakt.
$script:LicenseImpact = @{
    'Entra ID P1'               = 'CA, sign-in logs, aanmeldgegevens (opties 10, 12-14, 17-19)'
    'Entra ID P2'               = 'PIM (eligible rollen in optie 14)'
    'Defender for Office 365 P1' = 'impersonatiebescherming in anti-phishing (optie 11)'
    'Defender for Office 365 P2' = 'uitgebreide Defender-functies'
    'Intune'                    = 'compliant-device-policies'
    'Exchange Online'           = 'Exchange-opties (11, 15-18)'
}

function Select-AlignmentLicenseFeature {
    # Een regel per functie: aanwezig of niet, via welke licentie(s), en het aantal licenties.
    [CmdletBinding()]
    param([object[]] $Sku = @())

    foreach ($feature in $script:LicenseFeatures.Keys) {
        $plans = $script:LicenseFeatures[$feature]
        $via = @($Sku | Where-Object {
                "$($_.capabilityStatus)" -eq 'Enabled' -and
                @($_.servicePlans | Where-Object { $plans -contains $_.servicePlanName -and "$($_.provisioningStatus)" -ne 'Disabled' }).Count -gt 0
            })
        $units = ($via | ForEach-Object { [int] $_.prepaidUnits.enabled } | Measure-Object -Sum).Sum
        [pscustomobject]@{
            Functie   = $feature
            Aanwezig  = if ($via.Count -gt 0) { 'ja' } else { 'NEE' }
            Via       = ($via | ForEach-Object { $_.skuPartNumber } | Sort-Object -Unique) -join ', '
            Licenties = if ($via.Count -gt 0) { [int] $units } else { '' }
            NodigVoor = $script:LicenseImpact[$feature]
        }
    }
}

function Get-AlignmentLicenseOverview {
    [CmdletBinding()]
    param()

    $skus = @(Invoke-AlignmentGraph -Uri '/v1.0/subscribedSkus' -All)
    $rows = @(Select-AlignmentLicenseFeature -Sku $skus)
    Write-AlignmentSection -Title 'Licenties die bepalen wat mogelijk is' -Rows $rows

    $missing = @($rows | Where-Object Aanwezig -EQ 'NEE' | ForEach-Object Functie)
    if ($missing -contains 'Entra ID P1') {
        Write-Host '  Geen Entra ID P1: Conditional Access en de sign-in logs via Graph zijn niet beschikbaar.' -ForegroundColor Red
    }

    $all = @($skus | Where-Object { "$($_.capabilityStatus)" -eq 'Enabled' } | ForEach-Object {
            [pscustomobject]@{
                Licentie   = $_.skuPartNumber
                Totaal     = $_.prepaidUnits.enabled
                InGebruik  = $_.consumedUnits
            }
        } | Sort-Object Licentie)
    Write-AlignmentSection -Title 'Alle actieve licenties' -Rows $all
}

# ---- 31. Break-glass accounts -----------------------------------------------------

$script:GlobalAdminRoleId = '62e90394-69f5-4237-9190-012177145e10'
$script:BreakGlassNamePattern = 'break.?glass|emergency|nood'

function Get-AlignmentCAExclusionMap {
    <#
    .SYNOPSIS
        Per gebruikers-ID: in welke ingeschakelde (of report-only) CA-policies de gebruiker is uitgesloten,
        direct of via een groep.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([object[]] $Policy = @())

    $map = @{}
    $groupCache = @{}
    foreach ($p in $Policy) {
        $users = $p.conditions.users
        $ids = [System.Collections.Generic.HashSet[string]]::new()
        foreach ($u in @($users.excludeUsers)) { if ($u -and $u -ne 'GuestsOrExternalUsers') { [void] $ids.Add([string] $u) } }
        foreach ($g in @($users.excludeGroups)) {
            if (-not $g) { continue }
            if (-not $groupCache.ContainsKey($g)) {
                $groupCache[$g] = @(Invoke-AlignmentGraph -Uri "/v1.0/groups/$g/transitiveMembers/microsoft.graph.user?`$select=id&`$top=999" -All | ForEach-Object { [string] $_.id })
            }
            foreach ($m in $groupCache[$g]) { [void] $ids.Add($m) }
        }
        foreach ($id in $ids) {
            if (-not $map.ContainsKey($id)) { $map[$id] = [System.Collections.Generic.List[string]]::new() }
            $map[$id].Add([string] $p.displayName)
        }
    }
    $map
}

function Select-AlignmentBreakGlassCandidate {
    # Kandidaten: naam lijkt op break-glass, of uitgesloten in minstens de helft van de policies.
    [CmdletBinding()]
    param(
        [object[]] $Policy = @(),
        [hashtable] $ExclusionMap = @{},
        [hashtable] $UserById = @{},
        [string[]] $GlobalAdminId = @(),
        # Alleen eligible via PIM: rol moet eerst geactiveerd worden.
        [string[]] $EligibleGlobalAdminId = @()
    )

    $total = @($Policy).Count
    $names = @($Policy | ForEach-Object { [string] $_.displayName })
    foreach ($id in $UserById.Keys) {
        $user = $UserById[$id]
        $excluded = if ($ExclusionMap.ContainsKey($id)) { @($ExclusionMap[$id]) } else { @() }
        $nameMatch = "$($user.userPrincipalName) $($user.displayName)" -match $script:BreakGlassNamePattern
        $broad = $total -gt 0 -and $excluded.Count -ge [math]::Ceiling($total / 2)
        if (-not $nameMatch -and -not $broad) { continue }

        $notExcluded = @($names | Where-Object { $excluded -notcontains $_ })
        $activity = $user.signInActivity
        [pscustomobject]@{
            Account            = $user.userPrincipalName
            Naam               = $user.displayName
            GlobalAdmin        = if ($GlobalAdminId -contains $id) { 'ja' } elseif ($EligibleGlobalAdminId -contains $id) { 'eligible (PIM)' } else { 'NEE' }
            Uitgesloten        = "$($excluded.Count) van $total"
            NietUitgeslotenIn  = if ($notExcluded.Count -eq 0) { '-' } elseif ($notExcluded.Count -le 3) { $notExcluded -join ', ' } else { "$(($notExcluded | Select-Object -First 3) -join ', ') en $($notExcluded.Count - 3) meer" }
            Bron               = if ($user.onPremisesSyncEnabled) { 'lokale AD' } else { 'cloud' }
            AccountAan         = if ($user.accountEnabled) { 'ja' } else { 'nee' }
            LaatsteInteractief = if ($activity -and $activity.lastSignInDateTime) { Format-AlignmentDate $activity.lastSignInDateTime } else { 'nooit' }
        }
    }
}

function Get-AlignmentGlobalAdminId {
    <#
    .SYNOPSIS
        Gebruikers-ID's met Global Administrator, direct of als lid van een groep met die rol.
    .PARAMETER Eligible
        Geef de PIM-eligible toewijzingen in plaats van de actieve.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param([switch] $Eligible)

    $source = if ($Eligible) { 'roleEligibilitySchedules' } else { 'roleAssignments' }
    $items = @(Invoke-AlignmentGraph -Uri "/v1.0/roleManagement/directory/$source`?`$filter=roleDefinitionId eq '$script:GlobalAdminRoleId'&`$expand=principal" -All)
    $ids = foreach ($item in $items) {
        if ("$($item.principal.'@odata.type')" -eq '#microsoft.graph.group') {
            Invoke-AlignmentGraph -Uri "/v1.0/groups/$($item.principalId)/transitiveMembers/microsoft.graph.user?`$select=id&`$top=999" -All | ForEach-Object { [string] $_.id }
        }
        else { [string] $item.principalId }
    }
    @($ids | Sort-Object -Unique)
}

function Get-AlignmentBreakGlass {
    [CmdletBinding()]
    param()

    $policies = @(Invoke-AlignmentGraph -Uri '/v1.0/identity/conditionalAccess/policies' -All |
            Where-Object { $_.state -ne 'disabled' -and -not (Test-AlignmentMicrosoftManagedPolicy $_) })
    $map = Get-AlignmentCAExclusionMap -Policy $policies

    $gaIds = @(Get-AlignmentGlobalAdminId)
    $eligibleIds = @()
    try { $eligibleIds = @(Get-AlignmentGlobalAdminId -Eligible) } catch { Write-Host 'Eligible (PIM) toewijzingen niet uit te lezen; alleen actieve rollen tellen mee.' -ForegroundColor DarkGray }

    # Gebruikers om te beoordelen: alle uitgeslotenen plus accounts met een break-glass-achtige naam.
    $select = 'id,displayName,userPrincipalName,accountEnabled,onPremisesSyncEnabled,signInActivity'
    $userById = @{}
    foreach ($id in $map.Keys) {
        try { $userById[$id] = Invoke-AlignmentGraph -Uri "/v1.0/users/$id`?`$select=$select" } catch { Write-Verbose "Gebruiker $id niet gevonden." }
    }
    foreach ($term in 'breakglass', 'break-glass', 'emergency', 'nood') {
        foreach ($u in Invoke-AlignmentGraph -Uri "/v1.0/users?`$filter=startswith(userPrincipalName,'$term') or startswith(displayName,'$term')&`$select=$select" -All) {
            $userById[[string] $u.id] = $u
        }
    }

    $rows = @(Select-AlignmentBreakGlassCandidate -Policy $policies -ExclusionMap $map -UserById $userById -GlobalAdminId $gaIds -EligibleGlobalAdminId $eligibleIds | Sort-Object Account)
    Write-Host ''
    Write-Host "Actieve en report-only CA-policies (zonder Microsoft-managed): $($policies.Count)" -ForegroundColor Cyan
    Write-AlignmentSection -Title 'Mogelijke break-glass accounts' -Rows $rows -Empty 'Geen break-glass account gevonden (geen passende naam en niemand breed uitgesloten).'

    if ($rows.Count -eq 0) {
        Write-Host '  Zonder break-glass account kan een fout in CA iedereen buitensluiten. Maak er minstens een aan voordat je CA-policies aanzet.' -ForegroundColor Red
        return
    }
    $issues = @($rows | Where-Object { $_.NietUitgeslotenIn -ne '-' -or $_.GlobalAdmin -ne 'ja' -or $_.Bron -eq 'lokale AD' })
    if ($issues.Count -gt 0) {
        Write-Host '  Let op: een break-glass account hoort cloud-only en permanent (niet eligible) Global Admin te zijn, en uitgesloten in alle CA-policies.' -ForegroundColor Yellow
    }
    else {
        Write-Host '  Break-glass account(s) zijn in alle policies uitgesloten.' -ForegroundColor Green
    }
}

# ---- 32. Gebruikers zonder MFA ----------------------------------------------------

function Select-AlignmentUserWithoutMfa {
    # Actieve, gelicentieerde leden zonder MFA-registratie.
    [CmdletBinding()]
    param(
        [object[]] $Registration = @(),
        [hashtable] $UserById = @{}
    )

    foreach ($r in $Registration) {
        if ($r.isMfaRegistered) { continue }
        if ("$($r.userType)" -eq 'guest') { continue }
        $user = $UserById[[string] $r.id]
        if (-not $user -or -not $user.accountEnabled) { continue }
        if (@($user.assignedLicenses).Count -eq 0) { continue }

        $activity = $user.signInActivity
        [pscustomobject]@{
            Gebruiker              = $r.userPrincipalName
            Naam                   = $user.displayName
            Methoden               = if (@($r.methodsRegistered).Count -gt 0) { @($r.methodsRegistered) -join ', ' } else { 'geen' }
            Admin                  = if ($r.isAdmin) { 'ja' } else { 'nee' }
            LaatsteInteractief     = if ($activity -and $activity.lastSignInDateTime) { Format-AlignmentDate $activity.lastSignInDateTime } else { 'nooit' }
            LaatsteNietInteractief = if ($activity -and $activity.lastNonInteractiveSignInDateTime) { Format-AlignmentDate $activity.lastNonInteractiveSignInDateTime } else { 'nooit' }
        }
    }
}

function Get-AlignmentUserWithoutMfa {
    [CmdletBinding()]
    param()

    try {
        $registrations = @(Invoke-AlignmentGraph -Uri '/v1.0/reports/authenticationMethods/userRegistrationDetails?$top=999' -All)
    }
    catch {
        if ((Get-AlignmentHttpStatus $_) -eq 403) { throw 'Registratiegegevens niet beschikbaar. Dit vereist Entra ID P1 in de tenant.' }
        throw
    }

    $userById = @{}
    foreach ($u in Invoke-AlignmentGraph -Uri '/v1.0/users?$select=id,displayName,accountEnabled,assignedLicenses,signInActivity&$top=999' -All) {
        $userById[[string] $u.id] = $u
    }

    $rows = @(Select-AlignmentUserWithoutMfa -Registration $registrations -UserById $userById | Sort-Object Gebruiker)
    Write-AlignmentSection -Title 'Actieve, gelicentieerde gebruikers zonder MFA-registratie' -Rows $rows -Empty 'Iedereen met een licentie heeft MFA geregistreerd.'
    Write-Host '  Uitgeschakelde accounts, gasten en accounts zonder licentie (zoals shared mailboxen) zijn niet meegenomen.' -ForegroundColor DarkGray
    if ($rows.Count -gt 0) {
        Write-Host "  Deze $($rows.Count) gebruiker(s) worden geblokkeerd of moeten registreren zodra MFA verplicht wordt." -ForegroundColor Yellow
        if (Read-AlignmentConfirmation -Prompt 'Lijst (naam en account) naar het klembord kopieren?') {
            $text = ($rows | ForEach-Object { "$($_.Naam) <$($_.Gebruiker)>" }) -join [Environment]::NewLine
            Copy-AlignmentToClipboard -Text $text -Description "$($rows.Count) gebruikers"
        }
    }
}

# ---- 33. Geen interactieve MFA-aanmelding -------------------------------------------

function Get-AlignmentMfaSignInUserId {
    # Gebruikers-ID's met minstens een geslaagde interactieve aanmelding waarbij MFA is gevraagd.
    # authenticationRequirement staat alleen in de beta-API; die geeft standaard alleen interactieve aanmeldingen.
    [CmdletBinding()]
    [OutputType([System.Collections.Generic.HashSet[string]])]
    param([Parameter(Mandatory)] [int] $Days)

    $since = [datetime]::UtcNow.AddDays(-$Days).ToString('yyyy-MM-ddTHH:mm:ssZ')
    $base = "/beta/auditLogs/signIns?`$filter=createdDateTime ge $since and status/errorCode eq 0"
    $set = [System.Collections.Generic.HashSet[string]]::new()

    try {
        $items = Invoke-AlignmentGraph -Uri "$base and authenticationRequirement eq 'multiFactorAuthentication'&`$select=userId&`$top=999" -All
    }
    catch {
        $status = Get-AlignmentHttpStatus $_
        if ($status -eq 403) { throw 'Geen toegang tot de sign-in logs via Graph. Dit vereist Entra ID P1; tenants met alleen security defaults hebben dat vaak niet.' }
        if ($status -ne 400) { throw }
        Write-Host 'Serverfilter op MFA niet geaccepteerd; alle geslaagde aanmeldingen ophalen en lokaal filteren (kan even duren)...' -ForegroundColor DarkGray
        $items = Invoke-AlignmentGraph -Uri "$base&`$select=userId,authenticationRequirement&`$top=999" -All |
            Where-Object { $_.authenticationRequirement -eq 'multiFactorAuthentication' }
    }
    foreach ($i in $items) { if ($i.userId) { [void] $set.Add([string] $i.userId) } }
    , $set
}

function Select-AlignmentUserWithoutRecentMfa {
    # Actieve, gelicentieerde leden die niet in de MFA-set zitten.
    [CmdletBinding()]
    param(
        [object[]] $User = @(),
        [System.Collections.Generic.HashSet[string]] $MfaUserId = [System.Collections.Generic.HashSet[string]]::new(),
        [hashtable] $RegistrationById = @{}
    )

    foreach ($u in $User) {
        if (-not $u.accountEnabled) { continue }
        if ("$($u.userType)" -eq 'Guest') { continue }
        if (@($u.assignedLicenses).Count -eq 0) { continue }
        if ($MfaUserId.Contains([string] $u.id)) { continue }

        $reg = $RegistrationById[[string] $u.id]
        $activity = $u.signInActivity
        [pscustomobject]@{
            Gebruiker              = $u.userPrincipalName
            Naam                   = $u.displayName
            MfaGeregistreerd       = if ($reg) { if ($reg.isMfaRegistered) { 'ja' } else { 'NEE' } } else { 'onbekend' }
            LaatsteInteractief     = if ($activity -and $activity.lastSignInDateTime) { Format-AlignmentDate $activity.lastSignInDateTime } else { 'nooit' }
            LaatsteNietInteractief = if ($activity -and $activity.lastNonInteractiveSignInDateTime) { Format-AlignmentDate $activity.lastNonInteractiveSignInDateTime } else { 'nooit' }
        }
    }
}

function Get-AlignmentUserWithoutRecentMfa {
    [CmdletBinding()]
    param([int] $Days = 30)

    $sd = try { (Invoke-AlignmentGraph -Uri '/v1.0/policies/identitySecurityDefaultsEnforcementPolicy').isEnabled } catch { $null }
    Write-Host ''
    Write-Host "Security defaults: $(if ($sd) { 'aan' } elseif ($sd -eq $false) { 'uit' } else { 'onbekend' })" -ForegroundColor Cyan

    Write-Host "Aanmeldingen met MFA ophalen (laatste $Days dagen)..." -ForegroundColor DarkGray
    $mfa = Get-AlignmentMfaSignInUserId -Days $Days

    $users = @(Invoke-AlignmentGraph -Uri '/v1.0/users?$select=id,displayName,userPrincipalName,userType,accountEnabled,assignedLicenses,signInActivity&$top=999' -All)
    $registration = @{}
    try {
        foreach ($r in Invoke-AlignmentGraph -Uri '/v1.0/reports/authenticationMethods/userRegistrationDetails?$select=id,isMfaRegistered&$top=999' -All) {
            $registration[[string] $r.id] = $r
        }
    }
    catch {
        Write-Verbose 'Registratiegegevens niet beschikbaar.'
    }

    $rows = @(Select-AlignmentUserWithoutRecentMfa -User $users -MfaUserId $mfa -RegistrationById $registration | Sort-Object Gebruiker)
    Write-AlignmentSection -Title "Actieve, gelicentieerde gebruikers zonder interactieve MFA-aanmelding in de laatste $Days dagen" -Rows $rows -Empty 'Iedereen heeft zich in deze periode met MFA aangemeld.'
    Write-Host "  Gebruikers met een MFA-aanmelding: $($mfa.Count). Uitgeschakelde accounts, gasten en accounts zonder licentie zijn niet meegenomen." -ForegroundColor DarkGray
    if ($rows.Count -gt 0) {
        Write-Host '  Bij deze gebruikers is de MFA-registratie mogelijk niet meer actueel (bijv. ander toestel). "nooit" bij Laatste = account wordt niet gebruikt.' -ForegroundColor Yellow
        if (Read-AlignmentConfirmation -Prompt 'Lijst (naam en account) naar het klembord kopieren?') {
            $text = ($rows | ForEach-Object { "$($_.Naam) <$($_.Gebruiker)>" }) -join [Environment]::NewLine
            Copy-AlignmentToClipboard -Text $text -Description "$($rows.Count) gebruikers"
        }
    }
}
