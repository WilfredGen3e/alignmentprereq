# Vaste waarden voor de app-registratie in de klanttenant.
$script:AppTag = 'AlignmentReadiness'
$script:GraphAppId = '00000003-0000-0000-c000-000000000000'
$script:ExchangeAppId = '00000002-0000-0ff1-ce00-000000000000'
$script:GlobalReaderRoleId = 'f2ef992c-3afb-46b9-b7cf-a126ee74c451'

# Read-only applicatierechten; de schrijfrechten hieronder alleen met acties.
$script:GraphReadPermissions = @(
    'Policy.Read.All'
    'Directory.Read.All'
    'AuditLog.Read.All'
    'UserAuthenticationMethod.Read.All'
    'Reports.Read.All'
    'RoleManagement.Read.Directory'
)
$script:GraphActionPermissions = @(
    'Policy.ReadWrite.ConditionalAccess'   # optie 20
    'User.EnableDisableAccount.All'        # opties 21 en 22
    'User.Read.All'                        # hoort bij EnableDisableAccount
    'User.DeleteRestore.All'               # optie 22
)
$script:ExchangePermissions = @('Exchange.ManageAsApp')

$script:SetupScopes = @(
    'Application.ReadWrite.All'
    'AppRoleAssignment.ReadWrite.All'
    'RoleManagement.ReadWrite.Directory'
    'Organization.Read.All'
)

function Get-AlignmentResourceAccess {
    <#
    .SYNOPSIS
        Zoekt de service principal van een API (Graph, Exchange) en de app-role-ID's van de gevraagde rechten.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)] [string] $ResourceAppId,
        [Parameter(Mandatory)] [string[]] $Permission
    )

    try {
        $sp = Invoke-AlignmentGraph -Uri "/v1.0/servicePrincipals(appId='$ResourceAppId')?`$select=id,appId,displayName,appRoles"
    }
    catch {
        if ((Get-AlignmentHttpStatus $_) -eq 404) { return }
        throw
    }

    $roles = foreach ($name in $Permission) {
        $role = $sp.appRoles | Where-Object { $_.value -eq $name -and $_.allowedMemberTypes -contains 'Application' } | Select-Object -First 1
        if (-not $role) { throw "Recht '$name' niet gevonden op $($sp.displayName)." }
        [pscustomobject]@{ Name = $name; Id = $role.id }
    }

    [pscustomobject]@{
        ResourceAppId = $ResourceAppId
        ResourceSpId  = $sp.id
        DisplayName   = $sp.displayName
        Roles         = @($roles)
    }
}

function New-AlignmentApp {
    <#
    .SYNOPSIS
        Maakt in de klanttenant een app-registratie met certificaat, rechten en Global Reader-rol.
        Vraagt een eenmalige login als klantadmin.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [string] $TenantId,
        [int] $CertificateValidityHours = 24,
        [switch] $EnableActions
    )

    $ctx = Connect-AlignmentDelegated -TenantId $TenantId -Scopes $script:SetupScopes -Reason 'app-registratie aanmaken (optie 1)'
    $cert = $null
    $app = $null
    $saved = $false
    try {
        $org = @(Invoke-AlignmentGraph -Uri '/v1.0/organization?$select=id,displayName,verifiedDomains' -All)[0]
        $initialDomain = ($org.verifiedDomains | Where-Object { $_.isInitial } | Select-Object -First 1).name
        $defaultDomain = ($org.verifiedDomains | Where-Object { $_.isDefault } | Select-Object -First 1).name
        Write-Host "Tenant: $($org.displayName) ($defaultDomain)"

        # Achtergebleven apps van een eerdere sessie opruimen.
        $existing = @(Invoke-AlignmentGraph -Uri "/v1.0/applications?`$filter=tags/any(t:t eq '$script:AppTag')&`$select=id,appId,displayName,createdDateTime" -All)
        if ($existing.Count -gt 0) {
            Write-Host "Er staan al $($existing.Count) app(s) van deze module in de tenant:" -ForegroundColor Yellow
            $existing | ForEach-Object { Write-Host "  - $($_.displayName) (aangemaakt $($_.createdDateTime))" }
            if (Read-AlignmentConfirmation -Prompt 'Deze eerst verwijderen?') {
                foreach ($app in $existing) { Remove-AlignmentAppObject -AppObjectId $app.id }
            }
        }

        $graphPermissions = $script:GraphReadPermissions
        if ($EnableActions) { $graphPermissions += $script:GraphActionPermissions }

        $access = @(Get-AlignmentResourceAccess -ResourceAppId $script:GraphAppId -Permission $graphPermissions)
        $exchange = Get-AlignmentResourceAccess -ResourceAppId $script:ExchangeAppId -Permission $script:ExchangePermissions
        if ($exchange) { $access += $exchange }
        else { Write-Host 'Exchange Online is niet actief in deze tenant; Exchange-opties werken hier niet.' -ForegroundColor Yellow }

        if (-not $PSCmdlet.ShouldProcess($defaultDomain, 'App-registratie aanmaken')) { return }

        $name = "$script:AppTag-$(Get-Date -Format 'yyyyMMdd-HHmm')"
        $cert = New-AlignmentCertificate -Name "$script:AppTag $defaultDomain" -ValidityHours $CertificateValidityHours

        $body = @{
            displayName            = $name
            signInAudience         = 'AzureADMyOrg'
            tags                   = @($script:AppTag)
            notes                  = "Tijdelijke app van AlignmentReadiness, aangemaakt door $($ctx.Account). Verwijderen via het menu (optie 4)."
            keyCredentials         = @(ConvertTo-AlignmentKeyCredential -Certificate $cert)
            requiredResourceAccess = @(foreach ($a in $access) {
                    @{
                        resourceAppId  = $a.ResourceAppId
                        resourceAccess = @($a.Roles | ForEach-Object { @{ id = $_.Id; type = 'Role' } })
                    }
                })
        }
        Write-Host "App aanmaken: $name"
        $app = Invoke-AlignmentGraph -Uri '/v1.0/applications' -Method POST -Body $body
        $sp = Invoke-AlignmentGraph -Uri '/v1.0/servicePrincipals' -Method POST -Body @{ appId = $app.appId; tags = @($script:AppTag, 'HideApp') }

        Write-Host 'Admin consent geven voor de rechten...'
        foreach ($a in $access) {
            foreach ($role in $a.Roles) {
                Invoke-AlignmentGraph -Uri "/v1.0/servicePrincipals/$($sp.id)/appRoleAssignments" -Method POST -Body @{
                    principalId = $sp.id
                    resourceId  = $a.ResourceSpId
                    appRoleId   = $role.Id
                } | Out-Null
                Write-Verbose "  $($a.DisplayName): $($role.Name)"
            }
        }

        if ($exchange) {
            Write-Host 'Rol Global Reader toewijzen (nodig voor Exchange Online)...'
            Invoke-AlignmentGraph -Uri '/v1.0/roleManagement/directory/roleAssignments' -Method POST -Body @{
                principalId      = $sp.id
                roleDefinitionId = $script:GlobalReaderRoleId
                directoryScopeId = '/'
            } | Out-Null
        }

        $config = [pscustomobject]@{
            TenantId              = $org.id
            TenantName            = $org.displayName
            DefaultDomain         = $defaultDomain
            InitialDomain         = $initialDomain
            AppId                 = $app.appId
            AppObjectId           = $app.id
            ServicePrincipalId    = $sp.id
            CertificateThumbprint = $cert.Thumbprint
            CertificateNotAfter   = $cert.NotAfter.ToString('o')
            ActionsEnabled        = [bool] $EnableActions
            ExchangeEnabled       = [bool] $exchange
            CreatedBy             = $ctx.Account
            CreatedUtc            = [datetime]::UtcNow.ToString('o')
        }
        Save-AlignmentTenantConfig -Config $config
        $saved = $true
    }
    catch {
        # Halverwege mislukt: niets achterlaten in de tenant of op deze computer.
        if (-not $saved) {
            if ($app) { Undo-AlignmentAppCreation -App $app }
            if ($cert) { Remove-AlignmentCertificate -Thumbprint $cert.Thumbprint -Confirm:$false }
        }
        throw
    }
    finally {
        Disconnect-MgGraph -ErrorAction SilentlyContinue | Out-Null
    }

    if (-not (Wait-AlignmentAppPermission -TenantId $config.TenantId -Permission $graphPermissions -Done 'aangemaakt')) { return }

    $actions = if ($config.ActionsEnabled) { 'aan' } else { 'uit' }
    Write-Host "Klaar: verbonden met $defaultDomain. Certificaat geldig tot $(([datetime] $config.CertificateNotAfter).ToString('dd-MM HH:mm')), acties $actions." -ForegroundColor Green
}

function Wait-AlignmentAppPermission {
    # Consent en rollen hebben even nodig voordat ze werken. Een token bevat alleen de rechten
    # die actief waren bij uitgifte; daarom wachten tot alle gevraagde rechten in het token staan.
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)] [string] $TenantId,
        [Parameter(Mandatory)] [string[]] $Permission,
        # Wat er met de app is gebeurd, voor de melding als het te lang duurt.
        [Parameter(Mandatory)] [string] $Done
    )

    Write-Host 'Wachten tot de app kan inloggen met alle rechten (kan 1-3 minuten duren)...'
    $deadline = (Get-Date).AddMinutes(5)
    $missing = @()
    while ($true) {
        try {
            Connect-AlignmentTenant -TenantId $TenantId -Quiet
            $granted = @((Get-MgContext).Scopes)
            $missing = @($Permission | Where-Object { $granted -notcontains $_ })
            if ($missing.Count -eq 0) { return $true }
            Write-Verbose "Nog niet in token: $($missing -join ', ')"
        }
        catch {
            Write-Verbose "Inloggen nog niet gelukt: $($_.Exception.Message)"
        }
        if ((Get-Date) -gt $deadline) {
            $what = if ($missing.Count -gt 0) { "nog niet alle rechten actief ($($missing -join ', '))" } else { 'inloggen lukt nog niet' }
            Write-Host "App is $Done, maar $what. Probeer over een paar minuten optie 5." -ForegroundColor Yellow
            return $false
        }
        Start-Sleep -Seconds 15
    }
}

function Update-AlignmentAppPermission {
    <#
    .SYNOPSIS
        Geeft een bestaande app de rechten die deze versie van de module nodig heeft. App en certificaat blijven gelijk.
        Voegt alleen toe wat ontbreekt; bestaande rechten blijven staan. Vraagt een login als klantadmin.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)] [pscustomobject] $Config,
        # Ook schrijfrechten voor acties. Een app waarop acties al aan staan, houdt en krijgt die altijd.
        [switch] $EnableActions
    )

    $actions = [bool] ($EnableActions -or $Config.ActionsEnabled)
    $permissions = @($script:GraphReadPermissions)
    if ($actions) { $permissions += $script:GraphActionPermissions }

    $reconnect = [bool] $script:Session
    if ($script:Session) { Disconnect-AlignmentTenant }
    try {
        Connect-AlignmentDelegated -TenantId $Config.TenantId -Scopes $script:SetupScopes -Reason "rechten van de app voor $($Config.DefaultDomain) bijwerken (optie 6)" | Out-Null

        try { $app = Invoke-AlignmentGraph -Uri "/v1.0/applications/$($Config.AppObjectId)?`$select=id,appId,displayName,tags,requiredResourceAccess" }
        catch {
            if ((Get-AlignmentHttpStatus $_) -eq 404) { throw 'De app bestaat niet meer in de tenant. Maak een nieuwe aan met optie 1.' }
            throw
        }
        if ($app.tags -notcontains $script:AppTag) { throw "App $($app.displayName) is niet door deze module aangemaakt; niet gewijzigd." }
        $sp = @(Invoke-AlignmentGraph -Uri "/v1.0/servicePrincipals?`$filter=appId eq '$($app.appId)'&`$select=id" -All) | Select-Object -First 1
        if (-not $sp) { throw 'De service principal van de app ontbreekt in de tenant. Maak de app opnieuw aan met optie 1.' }

        $access = @(Get-AlignmentResourceAccess -ResourceAppId $script:GraphAppId -Permission $permissions)
        $exchange = Get-AlignmentResourceAccess -ResourceAppId $script:ExchangeAppId -Permission $script:ExchangePermissions
        if ($exchange) { $access += $exchange }

        $granted = @(Invoke-AlignmentGraph -Uri "/v1.0/servicePrincipals/$($sp.id)/appRoleAssignments" -All | ForEach-Object { "$($_.resourceId)/$($_.appRoleId)" })
        $missing = @(foreach ($a in $access) {
                foreach ($role in $a.Roles) {
                    if ($granted -notcontains "$($a.ResourceSpId)/$($role.Id)") {
                        [pscustomobject]@{ Name = $role.Name; Id = $role.Id; ResourceSpId = $a.ResourceSpId; DisplayName = $a.DisplayName }
                    }
                }
            })
        $needsReader = $exchange -and @(Invoke-AlignmentGraph -Uri "/v1.0/roleManagement/directory/roleAssignments?`$filter=principalId eq '$($sp.id)'" -All |
                Where-Object { $_.roleDefinitionId -eq $script:GlobalReaderRoleId }).Count -eq 0

        if ($missing.Count -gt 0 -or $needsReader) {
            Write-Host "Toe te voegen aan $($app.displayName):" -ForegroundColor Yellow
            $missing | ForEach-Object { Write-Host "  - $($_.Name) ($($_.DisplayName))" }
            if ($needsReader) { Write-Host '  - Entra-rol Global Reader (nodig voor Exchange Online)' }
            if (-not (Read-AlignmentConfirmation -Prompt 'Deze rechten toevoegen?' -Default $false)) {
                Write-Host 'Geannuleerd; er is niets gewijzigd.'
                return
            }
            if (-not $PSCmdlet.ShouldProcess($Config.DefaultDomain, 'Rechten van de app bijwerken')) { return }

            # PATCH vervangt de hele lijst; daarom samenvoegen met wat er al in staat.
            $required = [ordered]@{}
            foreach ($r in $app.requiredResourceAccess) {
                $required[[string] $r.resourceAppId] = @($r.resourceAccess | ForEach-Object { @{ id = $_.id; type = $_.type } })
            }
            foreach ($a in $access) {
                $have = @($required[$a.ResourceAppId] | Where-Object { $_ })
                $add = @($a.Roles | Where-Object { @($have | ForEach-Object { $_.id }) -notcontains $_.Id } | ForEach-Object { @{ id = $_.Id; type = 'Role' } })
                $required[$a.ResourceAppId] = $have + $add
            }
            Invoke-AlignmentGraph -Uri "/v1.0/applications/$($app.id)" -Method PATCH -Body @{
                requiredResourceAccess = @($required.Keys | ForEach-Object { @{ resourceAppId = $_; resourceAccess = @($required[$_]) } })
            } | Out-Null

            Write-Host 'Admin consent geven voor de nieuwe rechten...'
            foreach ($m in $missing) {
                Invoke-AlignmentGraph -Uri "/v1.0/servicePrincipals/$($sp.id)/appRoleAssignments" -Method POST -Body @{
                    principalId = $sp.id
                    resourceId  = $m.ResourceSpId
                    appRoleId   = $m.Id
                } | Out-Null
            }
            if ($needsReader) {
                Invoke-AlignmentGraph -Uri '/v1.0/roleManagement/directory/roleAssignments' -Method POST -Body @{
                    principalId      = $sp.id
                    roleDefinitionId = $script:GlobalReaderRoleId
                    directoryScopeId = '/'
                } | Out-Null
            }
        }
        else {
            Write-Host 'De app heeft al alle rechten.' -ForegroundColor Green
        }

        $Config.ActionsEnabled = $actions
        $Config.ExchangeEnabled = [bool] $exchange
        Save-AlignmentTenantConfig -Config $Config
        # Hieronder wordt opnieuw verbonden, met controle op de rechten.
        $reconnect = $false
    }
    finally {
        Disconnect-MgGraph -ErrorAction SilentlyContinue | Out-Null
        if ($reconnect) {
            # Geannuleerd of mislukt: terug naar de verbinding van daarvoor.
            try { Connect-AlignmentTenant -TenantId $Config.TenantId -Quiet }
            catch { Write-Host "Opnieuw verbinden lukte niet: $($_.Exception.Message)" -ForegroundColor Yellow }
        }
    }

    if ([datetime] $Config.CertificateNotAfter -le (Get-Date)) {
        Write-Host 'De rechten zijn in orde, maar het certificaat is verlopen. Verleng het met optie 2.' -ForegroundColor Yellow
        return
    }
    if (-not (Wait-AlignmentAppPermission -TenantId $Config.TenantId -Permission $permissions -Done 'bijgewerkt')) { return }
    Write-Host "Klaar: verbonden met $($Config.DefaultDomain), acties $(if ($actions) { 'aan' } else { 'uit' })." -ForegroundColor Green
}

function Undo-AlignmentAppCreation {
    # Ruimt een half aangemaakte app op. Een net aangemaakte app is soms nog niet overal zichtbaar; daarom een paar pogingen.
    [CmdletBinding()]
    param([Parameter(Mandatory)] [object] $App)

    Write-Host 'Aanmaken is niet gelukt; de app weer verwijderen...' -ForegroundColor Yellow
    foreach ($attempt in 1..3) {
        try {
            Remove-AlignmentAppObject -AppObjectId $App.id -Confirm:$false
            return
        }
        catch {
            $reason = $_.Exception.Message
            if ($attempt -lt 3) { Start-Sleep -Seconds 5 }
        }
    }
    Write-Host "Let op: app $($App.displayName) (AppId $($App.appId)) staat nog in de tenant: $reason" -ForegroundColor Red
    Write-Host 'Verwijder hem in Entra, of kies optie 1 opnieuw; die biedt aan oude apps op te ruimen.' -ForegroundColor Red
}

function Remove-AlignmentAppObject {
    <#
    .SYNOPSIS
        Verwijdert een app van deze module uit de tenant (rol, service principal, app en prullenbak).
        Vereist een delegated sessie met Application.ReadWrite.All en RoleManagement.ReadWrite.Directory.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)] [string] $AppObjectId)

    $app = Invoke-AlignmentGraph -Uri "/v1.0/applications/$AppObjectId`?`$select=id,appId,displayName,tags"
    if ($app.tags -notcontains $script:AppTag) {
        throw "App $($app.displayName) is niet door deze module aangemaakt; niet verwijderd."
    }
    if (-not $PSCmdlet.ShouldProcess($app.displayName, 'Verwijderen uit tenant')) { return }

    $sp = @(Invoke-AlignmentGraph -Uri "/v1.0/servicePrincipals?`$filter=appId eq '$($app.appId)'&`$select=id" -All) | Select-Object -First 1
    if ($sp) {
        foreach ($ra in @(Invoke-AlignmentGraph -Uri "/v1.0/roleManagement/directory/roleAssignments?`$filter=principalId eq '$($sp.id)'" -All)) {
            Invoke-AlignmentGraph -Uri "/v1.0/roleManagement/directory/roleAssignments/$($ra.id)" -Method DELETE | Out-Null
        }
        Invoke-AlignmentGraph -Uri "/v1.0/servicePrincipals/$($sp.id)" -Method DELETE | Out-Null
    }

    Invoke-AlignmentGraph -Uri "/v1.0/applications/$($app.id)" -Method DELETE | Out-Null
    try {
        Invoke-AlignmentGraph -Uri "/v1.0/directory/deletedItems/$($app.id)" -Method DELETE | Out-Null
    }
    catch {
        Write-Verbose "Permanent verwijderen overgeslagen: $($_.Exception.Message)"
    }
    Write-Host "Verwijderd: $($app.displayName)"
}

function Remove-AlignmentApp {
    <#
    .SYNOPSIS
        Verwijdert de app uit de tenant en het certificaat en de config van deze computer.
        Vraagt een login als klantadmin.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)] [pscustomobject] $Config)

    if (-not $PSCmdlet.ShouldProcess($Config.DefaultDomain, 'App-registratie verwijderen')) { return }

    if ($script:Session -and $script:Session.TenantId -eq $Config.TenantId) {
        Disconnect-AlignmentTenant
    }

    Connect-AlignmentDelegated -TenantId $Config.TenantId -Scopes 'Application.ReadWrite.All', 'RoleManagement.ReadWrite.Directory' -Reason "app voor $($Config.DefaultDomain) verwijderen" | Out-Null
    try {
        try {
            Remove-AlignmentAppObject -AppObjectId $Config.AppObjectId -Confirm:$false
        }
        catch {
            if ((Get-AlignmentHttpStatus $_) -ne 404) { throw }
            Write-Host 'App bestond al niet meer in de tenant.'
        }
    }
    finally {
        Disconnect-MgGraph -ErrorAction SilentlyContinue | Out-Null
    }

    Remove-AlignmentCertificate -Thumbprint $Config.CertificateThumbprint -Confirm:$false
    Remove-AlignmentTenantConfig -TenantId $Config.TenantId -Confirm:$false
    Write-Host "App, certificaat en lokale gegevens voor $($Config.DefaultDomain) zijn verwijderd." -ForegroundColor Green
}

function Update-AlignmentAppCertificate {
    <#
    .SYNOPSIS
        Vervangt het certificaat door een nieuw (standaard 24 uur). Eerst zonder klantadmin via addKey;
        lukt dat niet, dan met een login als klantadmin.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)] [pscustomobject] $Config,
        [int] $ValidityHours = 24
    )

    if (-not $PSCmdlet.ShouldProcess($Config.DefaultDomain, 'Certificaat vernieuwen')) { return }

    $old = Get-AlignmentCertificate -Thumbprint $Config.CertificateThumbprint
    $new = New-AlignmentCertificate -Name "$script:AppTag $($Config.DefaultDomain)" -ValidityHours $ValidityHours
    $done = $false

    if ($old -and $Config.CertificateValid) {
        try {
            Connect-AlignmentTenant -TenantId $Config.TenantId -Quiet
            $added = Invoke-AlignmentGraph -Uri "/v1.0/applications/$($Config.AppObjectId)/addKey" -Method POST -Body @{
                keyCredential      = ConvertTo-AlignmentKeyCredential -Certificate $new
                passwordCredential = $null
                proof              = New-AlignmentKeyProof -Certificate $old -ApplicationObjectId $Config.AppObjectId
            }
            $app = Invoke-AlignmentGraph -Uri "/v1.0/applications/$($Config.AppObjectId)?`$select=keyCredentials"
            foreach ($key in @($app.keyCredentials | Where-Object { $_.keyId -ne $added.keyId })) {
                Invoke-AlignmentGraph -Uri "/v1.0/applications/$($Config.AppObjectId)/removeKey" -Method POST -Body @{
                    keyId = $key.keyId
                    proof = New-AlignmentKeyProof -Certificate $new -ApplicationObjectId $Config.AppObjectId
                } | Out-Null
            }
            $done = $true
        }
        catch {
            Write-Host "Vernieuwen zonder klantadmin lukte niet ($($_.Exception.Message))." -ForegroundColor Yellow
        }
    }

    if (-not $done) {
        Write-Host 'Vernieuwen met een login als klantadmin.'
        if ($script:Session) { Disconnect-AlignmentTenant }
        Connect-AlignmentDelegated -TenantId $Config.TenantId -Scopes 'Application.ReadWrite.All' -Reason 'certificaat vernieuwen (zonder login lukte niet)' | Out-Null
        try {
            Invoke-AlignmentGraph -Uri "/v1.0/applications/$($Config.AppObjectId)" -Method PATCH -Body @{
                keyCredentials = @(ConvertTo-AlignmentKeyCredential -Certificate $new)
            } | Out-Null
        }
        catch {
            Remove-AlignmentCertificate -Thumbprint $new.Thumbprint -Confirm:$false
            throw
        }
        finally {
            Disconnect-MgGraph -ErrorAction SilentlyContinue | Out-Null
        }
    }

    $Config.CertificateThumbprint = $new.Thumbprint
    $Config.CertificateNotAfter = $new.NotAfter.ToString('o')
    Save-AlignmentTenantConfig -Config $Config
    if ($old) { Remove-AlignmentCertificate -Thumbprint $old.Thumbprint -Confirm:$false }

    # Nieuwe sleutel kan even nodig hebben.
    $deadline = (Get-Date).AddMinutes(2)
    while ($true) {
        try { Connect-AlignmentTenant -TenantId $Config.TenantId -Quiet; break }
        catch {
            if ((Get-Date) -gt $deadline) { throw }
            Start-Sleep -Seconds 10
        }
    }
    Write-Host "Certificaat vernieuwd, geldig tot $($new.NotAfter.ToString('dd-MM HH:mm'))." -ForegroundColor Green
}

function Get-AlignmentAppStatus {
    <#
    .SYNOPSIS
        Overzicht van de apps op deze computer en, als je verbonden bent, de apps van deze module in de tenant.
    #>
    [CmdletBinding()]
    param()

    $configs = @(Get-AlignmentTenantConfig)
    if ($configs.Count -eq 0) {
        Write-Host 'Geen apps opgeslagen op deze computer.'
    }
    else {
        $configs | ForEach-Object {
            $left = [datetime] $_.CertificateNotAfter - (Get-Date)
            [pscustomobject]@{
                Tenant        = $_.DefaultDomain
                Verbonden     = [bool] ($script:Session -and $script:Session.TenantId -eq $_.TenantId)
                CertGeldigTot = ([datetime] $_.CertificateNotAfter).ToString('dd-MM HH:mm')
                Resterend     = if ($left.TotalMinutes -gt 0) { '{0}u {1}m' -f [int][math]::Floor($left.TotalHours), $left.Minutes } else { 'verlopen' }
                Acties        = if ($_.ActionsEnabled) { 'aan' } else { 'uit' }
                Exchange      = if ($_.ExchangeEnabled) { 'ja' } else { 'nee' }
                AppId         = $_.AppId
            }
        } | Format-Table -AutoSize | Out-Host
    }

    if ($script:Session) {
        $apps = @(Invoke-AlignmentGraph -Uri "/v1.0/applications?`$filter=tags/any(t:t eq '$script:AppTag')&`$select=id,appId,displayName,createdDateTime" -All)
        if ($apps.Count -gt 1) {
            Write-Host "Let op: er staan $($apps.Count) apps van deze module in $($script:Session.Domain). Ruim oude op via optie 1 (aanbod bij aanmaken) of optie 4." -ForegroundColor Yellow
            $apps | ForEach-Object { [pscustomobject]@{ Naam = $_.displayName; AppId = $_.appId; Aangemaakt = $_.createdDateTime } } |
                Format-Table -AutoSize | Out-Host
        }
    }
}
