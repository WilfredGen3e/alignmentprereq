# Uitleesfuncties voor apps (service principals) met hoge rechten, menuoptie 34. Alles read-only.

# Graph-rechten waarmee een app zichzelf of een ander Global Administrator kan maken.
# direct: in een stap; indirect: via een omweg (groep, credential, policy).
# Indeling volgt Maester MT.1050/MT.1051, gebaseerd op https://github.com/emiliensocchi/azure-tiering.
$script:AppPermissionRisk = @{
    'Policy.ReadWrite.ConditionalAccess'                   = 'direct'
    'PrivilegedAccess.ReadWrite.AzureADGroup'              = 'direct'
    'PrivilegedAssignmentSchedule.ReadWrite.AzureADGroup'  = 'direct'
    'RoleAssignmentSchedule.ReadWrite.Directory'           = 'direct'
    'RoleManagement.ReadWrite.Directory'                   = 'direct'
    'User.DeleteRestore.All'                               = 'direct'
    'User.EnableDisableAccount.All'                        = 'direct'
    'UserAuthenticationMethod.ReadWrite.All'               = 'direct'
    'AdministrativeUnit.ReadWrite.All'                     = 'indirect'
    'Application.ReadWrite.All'                            = 'indirect'
    'Application.ReadWrite.OwnedBy'                        = 'indirect'
    'AppRoleAssignment.ReadWrite.All'                      = 'indirect'
    'DeviceManagementConfiguration.ReadWrite.All'          = 'indirect'
    'DeviceManagementRBAC.ReadWrite.All'                   = 'indirect'
    'Directory.ReadWrite.All'                              = 'indirect'
    'Domain.ReadWrite.All'                                 = 'indirect'
    'EntitlementManagement.ReadWrite.All'                  = 'indirect'
    'Group.ReadWrite.All'                                  = 'indirect'
    'GroupMember.ReadWrite.All'                            = 'indirect'
    'Organization.ReadWrite.All'                           = 'indirect'
    'Policy.ReadWrite.AuthenticationMethod'                = 'indirect'
    'Policy.ReadWrite.PermissionGrant'                     = 'indirect'
    'PrivilegedEligibilitySchedule.ReadWrite.AzureADGroup' = 'indirect'
    'RoleEligibilitySchedule.ReadWrite.Directory'          = 'indirect'
    'RoleManagementPolicy.ReadWrite.AzureADGroup'          = 'indirect'
    'RoleManagementPolicy.ReadWrite.Directory'             = 'indirect'
    'User.ReadWrite.All'                                   = 'indirect'
    'User-PasswordProfile.ReadWrite.All'                   = 'indirect'
}

# Entra-rollen die op een app hetzelfde risico geven.
$script:AppRoleRisk = @{
    '62e90394-69f5-4237-9190-012177145e10' = @{ Name = 'Global Administrator'; Path = 'direct' }
    'e8611ab8-c189-46e8-94e1-60213ab1f814' = @{ Name = 'Privileged Role Administrator'; Path = 'direct' }
    '7be44c8a-adaf-4e2a-84d6-ab2649e08a13' = @{ Name = 'Privileged Authentication Administrator'; Path = 'direct' }
    '9b895d92-2cd3-44c7-9d02-a6ac2d5ea5c3' = @{ Name = 'Application Administrator'; Path = 'indirect' }
    '158c047a-c907-4556-b7ef-446551a6b5f7' = @{ Name = 'Cloud Application Administrator'; Path = 'indirect' }
    '8ac3fc64-6eca-42ea-9e69-59f4c7b60eb2' = @{ Name = 'Hybrid Identity Administrator'; Path = 'indirect' }
}

# Tenants waarin Microsoft zijn eigen apps registreert.
$script:MicrosoftTenantIds = @('f8cdef31-a31e-4b4a-93e4-5f571e91255a', '72f988bf-86f1-41af-91ab-2d7cd011db47')

function Select-AlignmentAppGrant {
    <#
    .SYNOPSIS
        Risicovolle rechten per service principal: applicatierechten, delegated rechten en Entra-rollen.
    #>
    [CmdletBinding()]
    param(
        [object[]] $AppRoleAssignment = @(),   # appRoleAssignedTo van Microsoft Graph
        [hashtable] $AppRoleName = @{},        # appRoleId -> naam van het recht
        [object[]] $DelegatedGrant = @(),      # oauth2PermissionGrants
        [string] $GraphSpId,
        [object[]] $RoleAssignment = @()       # roleAssignments (ook van gebruikers; die vallen later af)
    )

    foreach ($a in $AppRoleAssignment) {
        $name = $AppRoleName[[string] $a.appRoleId]
        if (-not $name -or -not $script:AppPermissionRisk.ContainsKey($name)) { continue }
        [pscustomobject]@{ SpId = [string] $a.principalId; Name = $name; Kind = 'applicatie'; Path = $script:AppPermissionRisk[$name] }
    }

    $delegated = foreach ($g in $DelegatedGrant) {
        if ([string] $g.resourceId -ne $GraphSpId) { continue }
        foreach ($scope in ("$($g.scope)" -split '\s+' | Where-Object { $_ })) {
            if (-not $script:AppPermissionRisk.ContainsKey($scope)) { continue }
            [pscustomobject]@{ SpId = [string] $g.clientId; Name = $scope; All = "$($g.consentType)" -eq 'AllPrincipals' }
        }
    }
    # Toestemming per gebruiker geeft een regel per gebruiker; samenvoegen tot een telling.
    $delegated | Where-Object { $_ } | Group-Object SpId, Name | ForEach-Object {
        $first = $_.Group[0]
        $for = if (@($_.Group | Where-Object All).Count -gt 0) { 'alle gebruikers' } else { "$($_.Count) gebruiker(s)" }
        [pscustomobject]@{ SpId = $first.SpId; Name = $first.Name; Kind = "delegated, $for"; Path = $script:AppPermissionRisk[$first.Name] }
    }

    foreach ($r in $RoleAssignment) {
        $role = $script:AppRoleRisk[[string] $r.roleDefinitionId]
        # Alleen toewijzingen op de hele tenant; een rol op een enkele app of AU geeft dit pad niet.
        if (-not $role -or "$($r.directoryScopeId)" -ne '/') { continue }
        [pscustomobject]@{ SpId = [string] $r.principalId; Name = $role.Name; Kind = 'Entra-rol'; Path = $role.Path }
    }
}

function Get-AlignmentAppLastUse {
    # Laatste aanmelding waarbij de app zelf de client was. Gebruik van de app als API telt niet mee.
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([object] $Activity)

    $app = $null; $delegated = $null
    if ($Activity) {
        if ($Activity.applicationAuthenticationClientSignInActivity) { $app = $Activity.applicationAuthenticationClientSignInActivity.lastSignInDateTime }
        if ($Activity.delegatedClientSignInActivity) { $delegated = $Activity.delegatedClientSignInActivity.lastSignInDateTime }
    }
    $last = @($app, $delegated | Where-Object { $_ } | ForEach-Object { [datetime] $_ }) | Sort-Object -Descending | Select-Object -First 1
    [pscustomobject]@{ App = $app; Delegated = $delegated; Last = $last }
}

function Select-AlignmentPrivilegedApp {
    <#
    .SYNOPSIS
        Een regel per app met een pad naar Global Administrator, met owners, credentials, laatste gebruik en advies.
    #>
    [CmdletBinding()]
    param(
        [object[]] $Grant = @(),                 # uitvoer van Select-AlignmentAppGrant
        [hashtable] $SpById = @{},               # id -> service principal
        [hashtable] $DetailById = @{},           # id -> @{ Owners; SecretCount; CertificateCount }
        [hashtable] $ActivityByAppId,            # $null = rapport niet beschikbaar
        [string] $TenantId,
        [string] $OwnAppId,
        [int] $Days = 90,
        [datetime] $Now = (Get-Date)
    )

    $cutoff = $Now.AddDays(-$Days)
    $rows = foreach ($group in $Grant | Where-Object { $SpById.ContainsKey($_.SpId) } | Group-Object SpId) {
        $sp = $SpById[$group.Name]
        $detail = $DetailById[$group.Name]
        $owners = @(if ($detail) { $detail.Owners })
        $path = if (@($group.Group | Where-Object Path -EQ 'direct').Count -gt 0) { 'direct' } else { 'indirect' }
        $isOwn = $OwnAppId -and [string] $sp.appId -eq $OwnAppId

        $kind = if ($isOwn) { 'deze module' }
        elseif ("$($sp.servicePrincipalType)" -eq 'ManagedIdentity') { 'managed identity' }
        elseif ($TenantId -and [string] $sp.appOwnerOrganizationId -eq $TenantId) { 'eigen' }
        elseif ($script:MicrosoftTenantIds -contains [string] $sp.appOwnerOrganizationId) { 'Microsoft' }
        else { 'extern' }

        $known = $null -ne $ActivityByAppId
        $use = Get-AlignmentAppLastUse -Activity $(if ($known) { $ActivityByAppId[[string] $sp.appId] })
        $empty = if ($known) { 'niet gevonden' } else { 'onbekend' }

        $advice = @()
        if ($isOwn) { $advice += 'opruimen met optie 4 als je klaar bent' }
        else {
            if ($known -and (-not $use.Last -or $use.Last -lt $cutoff)) { $advice += 'mogelijk ongebruikt: navragen en opruimen' }
            else { $advice += 'nagaan of deze rechten nodig zijn' }
            if ($owners.Count -gt 0) { $advice += 'owners verwijderen: die kunnen de app overnemen' }
            if ($detail -and $detail.SecretCount -gt 0) { $advice += 'secret vervangen door certificaat' }
        }

        [pscustomobject]@{
            App              = $sp.displayName
            Soort            = $kind
            Pad              = $path
            Rechten          = ($group.Group | Sort-Object Path, Name | ForEach-Object { "$($_.Name) ($($_.Kind))" }) -join ', '
            Owners           = if ($owners.Count -gt 0) { $owners -join ', ' } elseif ($detail) { 'geen' } else { 'onbekend' }
            Secrets          = if ($detail -and $null -ne $detail.SecretCount) { $detail.SecretCount } else { '-' }
            Certificaten     = if ($detail -and $null -ne $detail.CertificateCount) { $detail.CertificateCount } else { '-' }
            AccountAan       = if ($sp.accountEnabled) { 'ja' } else { 'nee' }
            LaatsteAlsApp    = if ($use.App) { Format-AlignmentDate $use.App } else { $empty }
            LaatsteDelegated = if ($use.Delegated) { Format-AlignmentDate $use.Delegated } else { $empty }
            Advies           = $advice -join '; '
            AppId            = [string] $sp.appId
        }
    }
    $rows | Sort-Object @{ Expression = { $_.Pad -ne 'direct' } }, App
}

function Get-AlignmentAppDetail {
    # Owners (van de app en de service principal) en geldige credentials van de app-registratie.
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([Parameter(Mandatory)] [object] $ServicePrincipal, [string] $TenantId)

    $owners = @(Invoke-AlignmentGraph -Uri "/v1.0/servicePrincipals/$($ServicePrincipal.id)/owners" -All)
    $secrets = $null; $certificates = $null

    # De app-registratie (met credentials) staat alleen in deze tenant als de app van de klant zelf is.
    if ($TenantId -and [string] $ServicePrincipal.appOwnerOrganizationId -eq $TenantId) {
        try {
            $app = Invoke-AlignmentGraph -Uri "/v1.0/applications(appId='$($ServicePrincipal.appId)')?`$select=id,passwordCredentials,keyCredentials"
            $owners += @(Invoke-AlignmentGraph -Uri "/v1.0/applications/$($app.id)/owners" -All)
            $now = Get-Date
            $secrets = @($app.passwordCredentials | Where-Object { $_ -and [datetime] $_.endDateTime -gt $now }).Count
            $certificates = @($app.keyCredentials | Where-Object { $_ -and [datetime] $_.endDateTime -gt $now }).Count
        }
        catch {
            if ((Get-AlignmentHttpStatus $_) -ne 404) { throw }
        }
    }

    $names = $owners | Where-Object { $_ } | ForEach-Object { if ($_.userPrincipalName) { $_.userPrincipalName } elseif ($_.displayName) { $_.displayName } else { [string] $_.id } }
    @{ Owners = @($names | Sort-Object -Unique); SecretCount = $secrets; CertificateCount = $certificates }
}

function Get-AlignmentPrivilegedApp {
    [CmdletBinding()]
    param([int] $Days = 90)

    Write-Host 'Apps en rechten ophalen...' -ForegroundColor DarkGray
    $graph = Invoke-AlignmentGraph -Uri "/v1.0/servicePrincipals(appId='$script:GraphAppId')?`$select=id,appRoles"
    $roleName = @{}
    foreach ($r in $graph.appRoles) { $roleName[[string] $r.id] = [string] $r.value }

    $spById = @{}
    foreach ($sp in Invoke-AlignmentGraph -Uri '/v1.0/servicePrincipals?$select=id,appId,displayName,appOwnerOrganizationId,accountEnabled,servicePrincipalType&$top=999' -All) {
        $spById[[string] $sp.id] = $sp
    }

    $grants = @(Select-AlignmentAppGrant -GraphSpId ([string] $graph.id) -AppRoleName $roleName `
            -AppRoleAssignment @(Invoke-AlignmentGraph -Uri "/v1.0/servicePrincipals/$($graph.id)/appRoleAssignedTo?`$top=999" -All) `
            -DelegatedGrant @(Invoke-AlignmentGraph -Uri '/v1.0/oauth2PermissionGrants?$top=999' -All) `
            -RoleAssignment @(Invoke-AlignmentGraph -Uri '/v1.0/roleManagement/directory/roleAssignments?$select=principalId,roleDefinitionId,directoryScopeId' -All) |
            Where-Object { $spById.ContainsKey($_.SpId) })

    # Het gebruiksrapport staat alleen in de beta-API.
    $activity = @{}
    try {
        foreach ($a in Invoke-AlignmentGraph -Uri '/beta/reports/servicePrincipalSignInActivities' -All) { $activity[[string] $a.appId] = $a }
    }
    catch {
        $activity = $null
        Write-Host "Laatste gebruik niet beschikbaar (vereist Entra ID P1): $($_.Exception.Message)" -ForegroundColor Yellow
    }

    $tenantId = [string] $script:Session.TenantId
    $detail = @{}
    foreach ($id in @($grants | ForEach-Object SpId | Sort-Object -Unique)) {
        $detail[$id] = Get-AlignmentAppDetail -ServicePrincipal $spById[$id] -TenantId $tenantId
    }

    $rows = @(Select-AlignmentPrivilegedApp -Grant $grants -SpById $spById -DetailById $detail -ActivityByAppId $activity `
            -TenantId $tenantId -OwnAppId ([string] $script:Session.Config.AppId) -Days $Days)
    Write-AlignmentSection -Title 'Apps met een pad naar Global Administrator' -Rows $rows -Empty 'Geen apps met zulke rechten gevonden.'
    Write-Host "  Gecontroleerd: $($spById.Count) app(s); alleen rechten op Microsoft Graph en Entra-rollen op de hele tenant." -ForegroundColor DarkGray
    if ($rows.Count -eq 0) { return }

    $direct = @($rows | Where-Object Pad -EQ 'direct').Count
    Write-Host "  $direct app(s) met een direct pad, $($rows.Count - $direct) met een indirect pad." -ForegroundColor Yellow
    Write-Host '  Delegated rechten werken alleen als de aangemelde gebruiker die rechten zelf ook heeft.' -ForegroundColor DarkGray
    if ($null -ne $activity) {
        Write-Host '  "niet gevonden" = geen aanmelding in het rapport; geen bewijs dat de app nooit gebruikt is.' -ForegroundColor DarkGray
    }

    if (Read-AlignmentConfirmation -Prompt 'Lijst (app, rechten en advies) naar het klembord kopieren?') {
        $text = ($rows | ForEach-Object { "$($_.App) [$($_.Pad)] - $($_.Rechten) - $($_.Advies)" }) -join [Environment]::NewLine
        Copy-AlignmentToClipboard -Text $text -Description "$($rows.Count) apps"
    }
}
