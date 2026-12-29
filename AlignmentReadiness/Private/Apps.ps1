# Uitleesfuncties voor apps: hoge rechten (menuoptie 34) en client secrets (menuoptie 36). Alles read-only.

# Graph-rechten waarmee een app zichzelf of een ander Global Administrator kan maken.
# direct: in een stap; indirect: via een omweg (groep, credential, policy).
# Indeling volgt Maester MT.1050/MT.1051, gebaseerd op https://github.com/emiliensocchi/azure-tiering,
# aangevuld met rechten die Microsoft als kritiek aanmerkt:
# https://learn.microsoft.com/security/saf/scenarios/minimize-damage/ai-enabled-attacks-secure-app-identities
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
    'DelegatedPermissionGrant.ReadWrite.All'               = 'indirect'
    'DeviceManagementConfiguration.ReadWrite.All'          = 'indirect'
    'DeviceManagementRBAC.ReadWrite.All'                   = 'indirect'
    'Directory.ReadWrite.All'                              = 'indirect'
    'Domain.ReadWrite.All'                                 = 'indirect'
    'EntitlementManagement.ReadWrite.All'                  = 'indirect'
    'Group.ReadWrite.All'                                  = 'indirect'
    'GroupMember.ReadWrite.All'                            = 'indirect'
    'Organization.ReadWrite.All'                           = 'indirect'
    'Policy.ReadWrite.ApplicationConfiguration'            = 'indirect'
    'Policy.ReadWrite.AuthenticationMethod'                = 'indirect'
    'Policy.ReadWrite.CrossTenantAccess'                   = 'indirect'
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

function Get-AlignmentAppActivity {
    # Laatste gebruik per appId, of $null als het rapport niet beschikbaar is. Staat alleen in de beta-API.
    [CmdletBinding()]
    [OutputType([hashtable])]
    param()

    $activity = @{}
    try {
        foreach ($a in Invoke-AlignmentGraph -Uri '/beta/reports/servicePrincipalSignInActivities' -All) { $activity[[string] $a.appId] = $a }
    }
    catch {
        Write-Host "Laatste gebruik niet beschikbaar (vereist Entra ID P1): $($_.Exception.Message)" -ForegroundColor Yellow
        return $null
    }
    $activity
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
        [hashtable] $DetailById = @{},           # id -> @{ Owners; SecretCount; CertificateCount; SpCredentialCount; NoCredential }; owner = @{ Name; IsAdmin }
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
            # Een app met delegated rechten kan ook zonder credential werken (public client), dus die valt hierbuiten.
            $appOnly = @($group.Group | Where-Object Kind -Like 'delegated*').Count -eq 0
            if ($detail -and $detail.NoCredential -and $appOnly) { $advice += 'geen geldige credentials: waarschijnlijk op te ruimen' }
            elseif ($known -and (-not $use.Last -or $use.Last -lt $cutoff)) { $advice += 'mogelijk ongebruikt: navragen en opruimen' }
            else { $advice += 'nagaan of deze rechten nodig zijn' }
            if (@($owners | Where-Object { $_.IsAdmin -eq $false }).Count -gt 0) { $advice += 'owner zonder adminrol vervangen: die kan de app overnemen' }
            elseif (@($owners | Where-Object { $null -eq $_.IsAdmin }).Count -gt 0) { $advice += 'nagaan of de owners een adminrol hebben' }
            if ($detail -and $detail.SpCredentialCount -gt 0) { $advice += 'credentials op de service principal: nagaan wie die heeft toegevoegd' }
            if ($detail -and $detail.SecretCount -gt 0) { $advice += 'secret vervangen door certificaat' }
        }

        [pscustomobject]@{
            App              = $sp.displayName
            Soort            = $kind
            Pad              = $path
            Rechten          = ($group.Group | Sort-Object Path, Name | ForEach-Object { "$($_.Name) ($($_.Kind))" }) -join ', '
            Owners           = if ($owners.Count -gt 0) { @($owners | ForEach-Object { Format-AlignmentAppOwner $_ }) -join ', ' } elseif ($detail) { 'geen' } else { 'onbekend' }
            Secrets          = if ($detail -and $null -ne $detail.SecretCount) { $detail.SecretCount } else { '-' }
            Certificaten     = if ($detail -and $null -ne $detail.CertificateCount) { $detail.CertificateCount } else { '-' }
            CredentialsOpSP  = if ($detail -and $null -ne $detail.SpCredentialCount) { $detail.SpCredentialCount } else { '-' }
            AccountAan       = if ($sp.accountEnabled) { 'ja' } else { 'nee' }
            LaatsteAlsApp    = if ($use.App) { Format-AlignmentDate $use.App } else { $empty }
            LaatsteDelegated = if ($use.Delegated) { Format-AlignmentDate $use.Delegated } else { $empty }
            Advies           = $advice -join '; '
            AppId            = [string] $sp.appId
        }
    }
    $rows | Sort-Object @{ Expression = { $_.Pad -ne 'direct' } }, App
}

function Format-AlignmentAppOwner {
    # Naam van de owner, met erbij als die geen adminrol heeft of als dat niet vast te stellen is.
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] [object] $Owner)

    if ($null -eq $Owner.IsAdmin) { "$($Owner.Name) (adminrol onbekend)" }
    elseif ($Owner.IsAdmin) { [string] $Owner.Name }
    else { "$($Owner.Name) (geen adminrol)" }
}

function Get-AlignmentAppAdminId {
    <#
    .SYNOPSIS
        ID's (gebruikers, groepen, apps) met een rol op de hele tenant waarmee je elke app of Global Administrator beheert.
        Voor hen voegt eigenaarschap van een app niets toe. Eligible (PIM) telt mee.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([object[]] $RoleAssignment = @())

    $eligible = try { @(Invoke-AlignmentGraph -Uri '/v1.0/roleManagement/directory/roleEligibilitySchedules?$select=principalId,roleDefinitionId,directoryScopeId' -All) }
    catch {
        Write-Verbose "Eligible (PIM) toewijzingen niet uit te lezen: $($_.Exception.Message)"
        @()
    }
    $ids = @{}
    foreach ($a in @($RoleAssignment) + @($eligible)) {
        if ($a -and "$($a.directoryScopeId)" -eq '/' -and $script:AppRoleRisk.ContainsKey([string] $a.roleDefinitionId)) { $ids[[string] $a.principalId] = $true }
    }
    $ids
}

function Test-AlignmentAppOwnerAdmin {
    # $true of $false, of $null als de groepen van de owner niet uit te lezen zijn.
    [CmdletBinding()]
    param([Parameter(Mandatory)] [object] $Owner, [hashtable] $AdminId = @{})

    if ($AdminId.ContainsKey([string] $Owner.id)) { return $true }
    # De rol kan ook via een groep lopen.
    $type = if ("$($Owner.'@odata.type')" -eq '#microsoft.graph.servicePrincipal') { 'servicePrincipals' } else { 'users' }
    try { $memberOf = @(Invoke-AlignmentGraph -Uri "/v1.0/$type/$($Owner.id)/transitiveMemberOf?`$select=id&`$top=999" -All) }
    catch {
        Write-Verbose "Groepen van owner $($Owner.id) niet uit te lezen: $($_.Exception.Message)"
        return $null
    }
    @($memberOf | Where-Object { $_ -and $AdminId.ContainsKey([string] $_.id) }).Count -gt 0
}

function Get-AlignmentSpCredentialCount {
    <#
    .SYNOPSIS
        Aantal geldige credentials op de service principal zelf. Die horen op de app-registratie; hier zijn ze
        in Entra niet te zien en een bekende manier om toegang te houden. $null = niet van toepassing of niet uit te lezen.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [object] $ServicePrincipal)

    # Managed identity: Microsoft beheert de credentials. SAML: het ondertekeningscertificaat hoort hier.
    if ("$($ServicePrincipal.servicePrincipalType)" -eq 'ManagedIdentity' -or "$($ServicePrincipal.preferredSingleSignOnMode)" -eq 'saml') { return $null }
    try { $sp = Invoke-AlignmentGraph -Uri "/v1.0/servicePrincipals/$($ServicePrincipal.id)?`$select=id,passwordCredentials,keyCredentials" }
    catch {
        Write-Verbose "Credentials van service principal $($ServicePrincipal.id) niet uit te lezen: $($_.Exception.Message)"
        return $null
    }
    $now = Get-Date
    @(@($sp.passwordCredentials) + @($sp.keyCredentials) | Where-Object { $_ -and [datetime] $_.endDateTime -gt $now }).Count
}

function Get-AlignmentAppDetail {
    # Owners (van de app en de service principal) met of ze admin zijn, en geldige credentials op beide objecten.
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([Parameter(Mandatory)] [object] $ServicePrincipal, [string] $TenantId, [hashtable] $AdminId = @{})

    $owners = @(Invoke-AlignmentGraph -Uri "/v1.0/servicePrincipals/$($ServicePrincipal.id)/owners" -All)
    $secrets = $null; $certificates = $null; $noCredential = $false
    $now = Get-Date

    # De app-registratie (met credentials) staat alleen in deze tenant als de app van de klant zelf is.
    if ($TenantId -and [string] $ServicePrincipal.appOwnerOrganizationId -eq $TenantId) {
        try {
            $app = Invoke-AlignmentGraph -Uri "/v1.0/applications(appId='$($ServicePrincipal.appId)')?`$select=id,passwordCredentials,keyCredentials"
            $owners += @(Invoke-AlignmentGraph -Uri "/v1.0/applications/$($app.id)/owners" -All)
            $secrets = @($app.passwordCredentials | Where-Object { $_ -and [datetime] $_.endDateTime -gt $now }).Count
            $certificates = @($app.keyCredentials | Where-Object { $_ -and [datetime] $_.endDateTime -gt $now }).Count
            if ($secrets + $certificates -eq 0) {
                $noCredential = Test-AlignmentAppWithoutCredential -ApplicationId $app.id -ServicePrincipalId $ServicePrincipal.id
            }
        }
        catch {
            if ((Get-AlignmentHttpStatus $_) -ne 404) { throw }
        }
    }

    $list = @($owners | Where-Object { $_ } | Group-Object { [string] $_.id } | ForEach-Object {
            $o = $_.Group[0]
            [pscustomobject]@{
                Name    = if ($o.userPrincipalName) { $o.userPrincipalName } elseif ($o.displayName) { $o.displayName } else { [string] $o.id }
                IsAdmin = Test-AlignmentAppOwnerAdmin -Owner $o -AdminId $AdminId
            }
        } | Sort-Object Name)
    @{ Owners = $list; SpCredentialCount = Get-AlignmentSpCredentialCount -ServicePrincipal $ServicePrincipal; SecretCount = $secrets; CertificateCount = $certificates; NoCredential = $noCredential }
}

function Test-AlignmentAppWithoutCredential {
    # Ook geen federated credentials en geen credentials op de service principal? Bij twijfel $false.
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory)] [string] $ApplicationId, [Parameter(Mandatory)] [string] $ServicePrincipalId)

    try {
        $federated = @(Invoke-AlignmentGraph -Uri "/v1.0/applications/$ApplicationId/federatedIdentityCredentials" -All)
        $sp = Invoke-AlignmentGraph -Uri "/v1.0/servicePrincipals/$ServicePrincipalId`?`$select=id,passwordCredentials,keyCredentials"
    }
    catch {
        Write-Verbose "Credentials niet volledig uit te lezen: $($_.Exception.Message)"
        return $false
    }
    $now = Get-Date
    $valid = @(@($sp.passwordCredentials) + @($sp.keyCredentials) | Where-Object { $_ -and [datetime] $_.endDateTime -gt $now })
    $federated.Count -eq 0 -and $valid.Count -eq 0
}

function Get-AlignmentPrivilegedApp {
    [CmdletBinding()]
    param([int] $Days = 90)

    Write-Host 'Apps en rechten ophalen...' -ForegroundColor DarkGray
    $graph = Invoke-AlignmentGraph -Uri "/v1.0/servicePrincipals(appId='$script:GraphAppId')?`$select=id,appRoles"
    $roleName = @{}
    foreach ($r in $graph.appRoles) { $roleName[[string] $r.id] = [string] $r.value }

    $spById = @{}
    foreach ($sp in Invoke-AlignmentGraph -Uri '/v1.0/servicePrincipals?$select=id,appId,displayName,appOwnerOrganizationId,accountEnabled,servicePrincipalType,preferredSingleSignOnMode&$top=999' -All) {
        $spById[[string] $sp.id] = $sp
    }

    $roleAssignments = @(Invoke-AlignmentGraph -Uri '/v1.0/roleManagement/directory/roleAssignments?$select=principalId,roleDefinitionId,directoryScopeId' -All)
    $grants = @(Select-AlignmentAppGrant -GraphSpId ([string] $graph.id) -AppRoleName $roleName `
            -AppRoleAssignment @(Invoke-AlignmentGraph -Uri "/v1.0/servicePrincipals/$($graph.id)/appRoleAssignedTo?`$top=999" -All) `
            -DelegatedGrant @(Invoke-AlignmentGraph -Uri '/v1.0/oauth2PermissionGrants?$top=999' -All) `
            -RoleAssignment $roleAssignments |
            Where-Object { $spById.ContainsKey($_.SpId) })

    $activity = Get-AlignmentAppActivity

    $tenantId = [string] $script:Session.TenantId
    $adminId = Get-AlignmentAppAdminId -RoleAssignment $roleAssignments
    $detail = @{}
    foreach ($id in @($grants | ForEach-Object SpId | Sort-Object -Unique)) {
        $detail[$id] = Get-AlignmentAppDetail -ServicePrincipal $spById[$id] -TenantId $tenantId -AdminId $adminId
    }

    $rows = @(Select-AlignmentPrivilegedApp -Grant $grants -SpById $spById -DetailById $detail -ActivityByAppId $activity `
            -TenantId $tenantId -OwnAppId ([string] $script:Session.Config.AppId) -Days $Days)
    Write-AlignmentSection -Title 'Apps met een pad naar Global Administrator' -Rows $rows -Empty 'Geen apps met zulke rechten gevonden.'
    Write-Host "  Gecontroleerd: $($spById.Count) app(s); alleen rechten op Microsoft Graph en Entra-rollen op de hele tenant." -ForegroundColor DarkGray
    if ($rows.Count -eq 0) { return }

    $direct = @($rows | Where-Object Pad -EQ 'direct').Count
    Write-Host "  $direct app(s) met een direct pad, $($rows.Count - $direct) met een indirect pad." -ForegroundColor Yellow
    Write-Host '  Delegated rechten werken alleen als de aangemelde gebruiker die rechten zelf ook heeft.' -ForegroundColor DarkGray
    Write-Host '  Adminrol bij owners = een rol op de hele tenant waarmee iemand apps of Global Administrators al kan beheren.' -ForegroundColor DarkGray
    if ($null -ne $activity) {
        Write-Host '  "niet gevonden" = geen aanmelding in het rapport; geen bewijs dat de app nooit gebruikt is.' -ForegroundColor DarkGray
    }

    if (Read-AlignmentConfirmation -Prompt 'Lijst (app, rechten en advies) naar het klembord kopieren?') {
        $text = ($rows | ForEach-Object { "$($_.App) [$($_.Pad)] - $($_.Rechten) - $($_.Advies)" }) -join [Environment]::NewLine
        Copy-AlignmentToClipboard -Text $text -Description "$($rows.Count) apps"
    }
}

# ---- 36. Client secrets en het blokkeren daarvan -----------------------------------

function Get-AlignmentSecretRestriction {
    <#
    .SYNOPSIS
        Status van 'nieuwe secrets blokkeren' (passwordAddition) in de standaard app management policy.
        After is de ingangsdatum: alleen apps die daarna zijn aangemaakt vallen eronder ($null = alle apps).
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [object] $Policy,
        [Parameter(Mandatory)] [ValidateSet('applicationRestrictions', 'servicePrincipalRestrictions')] [string] $Scope
    )

    $restriction = $null
    if ($Policy -and $Policy.$Scope) {
        $restriction = $Policy.$Scope.passwordCredentials | Where-Object { $_.restrictionType -eq 'passwordAddition' } | Select-Object -First 1
    }
    $enabled = [bool] ($Policy -and $Policy.isEnabled -and $restriction -and "$($restriction.state)" -ne 'disabled')
    $after = if ($enabled -and $restriction.restrictForAppsCreatedAfterDateTime) { [datetime] $restriction.restrictForAppsCreatedAfterDateTime }
    # Graph gebruikt het jaar 1 voor 'geen datum'.
    if ($after -and $after.Year -le 1) { $after = $null }
    [pscustomobject]@{ Enabled = $enabled; After = $after }
}

function Select-AlignmentAppSecret {
    <#
    .SYNOPSIS
        Een regel per app of service principal met een geldig secret, eerst verlopende bovenaan.
    #>
    [CmdletBinding()]
    param(
        [object[]] $Item = @(),
        [Parameter(Mandatory)] [string] $Location,
        [Parameter(Mandatory)] [object] $Restriction,
        [hashtable] $ActivityByAppId,            # $null = rapport niet beschikbaar
        [int] $Days = 90,
        [datetime] $Now = (Get-Date)
    )

    $known = $null -ne $ActivityByAppId
    foreach ($i in $Item) {
        # Bij SAML-apps hoort het 'secret' bij het ondertekeningscertificaat; dat is geen client secret.
        if ("$($i.preferredSingleSignOnMode)" -eq 'saml') { continue }
        $valid = @($i.passwordCredentials | Where-Object { $_ -and [datetime] $_.endDateTime -gt $Now } | ForEach-Object { [datetime] $_.endDateTime } | Sort-Object)
        if ($valid.Count -eq 0) { continue }
        $hasCertificate = @($i.keyCredentials | Where-Object { $_ -and [datetime] $_.endDateTime -gt $Now }).Count -gt 0

        $use = Get-AlignmentAppLastUse -Activity $(if ($known) { $ActivityByAppId[[string] $i.appId] })
        $unused = $known -and (-not $use.Last -or $use.Last -lt $Now.AddDays(-$Days))
        $blocked = $Restriction.Enabled -and (-not $Restriction.After -or ($i.createdDateTime -and [datetime] $i.createdDateTime -gt $Restriction.After))

        [pscustomobject]@{
            App             = $i.displayName
            Plek            = $Location
            Secrets         = $valid.Count
            EersteVerloopt  = $valid[0].ToLocalTime().ToString('dd-MM-yyyy')
            LaatsteVerloopt = $valid[-1].ToLocalTime().ToString('dd-MM-yyyy')
            DagenOver       = [int] [math]::Floor(($valid[-1] - $Now).TotalDays)
            Certificaat     = if ($hasCertificate) { 'ja' } else { 'nee' }
            NieuwSecretMag  = if ($blocked) { 'NEE' } else { 'ja' }
            LaatsteGebruik  = if ($use.Last) { Format-AlignmentDate $use.Last } elseif ($known) { 'niet gevonden' } else { 'onbekend' }
            Advies          = if ($unused) { 'mogelijk ongebruikt: navragen en opruimen' }
            elseif ($hasCertificate) { 'nagaan of het secret nog nodig is' }
            else { 'overzetten op certificaat, of uitzondering maken' }
            AppId           = [string] $i.appId
        }
    }
}

function Get-AlignmentAppSecretOverview {
    [CmdletBinding()]
    param([int] $Days = 90)

    $policy = Invoke-AlignmentGraph -Uri '/v1.0/policies/defaultAppManagementPolicy'
    $scopes = @(
        @{ Name = 'applicationRestrictions'; Label = 'App-registraties:   ' }
        @{ Name = 'servicePrincipalRestrictions'; Label = 'Service principals: ' }
    )
    $restriction = @{}
    Write-Host ''
    Write-Host 'Nieuwe client secrets blokkeren (standaard app management policy)' -ForegroundColor Cyan
    foreach ($s in $scopes) {
        $r = Get-AlignmentSecretRestriction -Policy $policy -Scope $s.Name
        $restriction[$s.Name] = $r
        $text = if (-not $r.Enabled) { 'uit' } elseif ($r.After) { "aan voor apps aangemaakt na $($r.After.ToLocalTime().ToString('dd-MM-yyyy'))" } else { 'aan voor alle apps' }
        Write-Host "  $($s.Label)" -NoNewline
        Write-Host $text -ForegroundColor $(if ($r.Enabled) { 'Green' } else { 'Yellow' })
    }

    try {
        $custom = @(Invoke-AlignmentGraph -Uri '/v1.0/policies/appManagementPolicies' -All).Count
        if ($custom -gt 0) { Write-Host "  $custom eigen app-policy/policies; uitzonderingen per app zijn hieronder niet verwerkt." -ForegroundColor Yellow }
    }
    catch {
        Write-Host '  Uitzonderingen per app niet uit te lezen.' -ForegroundColor DarkGray
    }

    Write-Host 'Apps en secrets ophalen...' -ForegroundColor DarkGray
    $apps = @(Invoke-AlignmentGraph -Uri '/v1.0/applications?$select=id,appId,displayName,createdDateTime,passwordCredentials,keyCredentials&$top=999' -All)
    $sps = @(Invoke-AlignmentGraph -Uri '/v1.0/servicePrincipals?$select=id,appId,displayName,createdDateTime,preferredSingleSignOnMode,passwordCredentials,keyCredentials&$top=999' -All)
    $activity = Get-AlignmentAppActivity

    $rows = @(
        Select-AlignmentAppSecret -Item $apps -Location 'app-registratie' -Restriction $restriction.applicationRestrictions -ActivityByAppId $activity -Days $Days
        Select-AlignmentAppSecret -Item $sps -Location 'service principal' -Restriction $restriction.servicePrincipalRestrictions -ActivityByAppId $activity -Days $Days
    ) | Sort-Object DagenOver, App
    $rows = @($rows)
    Write-AlignmentSection -Title 'Apps met een geldig client secret' -Rows $rows -Empty 'Geen apps met een geldig client secret: nieuwe secrets blokkeren raakt geen bestaande app.'
    Write-Host "  Gecontroleerd: $($apps.Count) app-registratie(s) en $($sps.Count) service principal(s)." -ForegroundColor DarkGray
    if ($rows.Count -eq 0) { return }

    Write-Host '  Blokkeren voor alle apps laat bestaande secrets werken tot ze verlopen; daarna loopt de app vast.' -ForegroundColor Yellow
    Write-Host '  Veilig begin: alleen blokkeren voor apps die vanaf vandaag worden aangemaakt.' -ForegroundColor Green
    if (Read-AlignmentConfirmation -Prompt 'Lijst (app, verloopdatum en advies) naar het klembord kopieren?') {
        $text = ($rows | ForEach-Object { "$($_.App) - secret verloopt $($_.LaatsteVerloopt) - $($_.Advies)" }) -join [Environment]::NewLine
        Copy-AlignmentToClipboard -Text $text -Description "$($rows.Count) apps"
    }
}
