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
        [string[]] $GlobalAdminId = @()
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
            GlobalAdmin        = if ($GlobalAdminId -contains $id) { 'ja' } else { 'NEE' }
            Uitgesloten        = "$($excluded.Count) van $total"
            NietUitgeslotenIn  = if ($notExcluded.Count -eq 0) { '-' } elseif ($notExcluded.Count -le 3) { $notExcluded -join ', ' } else { "$(($notExcluded | Select-Object -First 3) -join ', ') en $($notExcluded.Count - 3) meer" }
            Bron               = if ($user.onPremisesSyncEnabled) { 'lokale AD' } else { 'cloud' }
            AccountAan         = if ($user.accountEnabled) { 'ja' } else { 'nee' }
            LaatsteInteractief = if ($activity -and $activity.lastSignInDateTime) { Format-AlignmentDate $activity.lastSignInDateTime } else { 'nooit' }
        }
    }
}

function Get-AlignmentBreakGlass {
    [CmdletBinding()]
    param()

    $policies = @(Invoke-AlignmentGraph -Uri '/v1.0/identity/conditionalAccess/policies' -All |
            Where-Object { $_.state -ne 'disabled' -and -not (Test-AlignmentMicrosoftManagedPolicy $_) })
    $map = Get-AlignmentCAExclusionMap -Policy $policies

    $gaIds = @(Invoke-AlignmentGraph -Uri "/v1.0/roleManagement/directory/roleAssignments?`$filter=roleDefinitionId eq '$script:GlobalAdminRoleId'&`$select=principalId" -All |
            ForEach-Object { [string] $_.principalId })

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

    $rows = @(Select-AlignmentBreakGlassCandidate -Policy $policies -ExclusionMap $map -UserById $userById -GlobalAdminId $gaIds | Sort-Object Account)
    Write-Host ''
    Write-Host "Actieve en report-only CA-policies (zonder Microsoft-managed): $($policies.Count)" -ForegroundColor Cyan
    Write-AlignmentSection -Title 'Mogelijke break-glass accounts' -Rows $rows -Empty 'Geen break-glass account gevonden (geen passende naam en niemand breed uitgesloten).'

    if ($rows.Count -eq 0) {
        Write-Host '  Zonder break-glass account kan een fout in CA iedereen buitensluiten. Maak er minstens een aan voordat je CA-policies aanzet.' -ForegroundColor Red
        return
    }
    $issues = @($rows | Where-Object { $_.NietUitgeslotenIn -ne '-' -or $_.GlobalAdmin -eq 'NEE' -or $_.Bron -eq 'lokale AD' })
    if ($issues.Count -gt 0) {
        Write-Host '  Let op: een break-glass account hoort cloud-only en Global Admin te zijn, en uitgesloten in alle CA-policies.' -ForegroundColor Yellow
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
