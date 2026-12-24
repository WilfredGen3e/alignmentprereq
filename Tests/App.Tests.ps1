BeforeAll {
    $env:ALIGNMENTREADINESS_NOUPDATECHECK = '1'
    # Niet elke runner heeft de Graph-module; Mock heeft een bestaand commando nodig.
    if (-not (Get-Command Disconnect-MgGraph -ErrorAction SilentlyContinue)) {
        function global:Disconnect-MgGraph { }
    }
    Import-Module (Join-Path $PSScriptRoot '../AlignmentReadiness/AlignmentReadiness.psd1') -Force
}

Describe 'ConvertFrom-AlignmentSelection' {
    It '<Text> uit <Count> = <Expected>' -ForEach @(
        @{ Text = '2'; Count = 5; Expected = '2' }
        @{ Text = '2,5'; Count = 5; Expected = '2,5' }
        @{ Text = '1-3'; Count = 5; Expected = '1,2,3' }
        @{ Text = '1-2, 4'; Count = 5; Expected = '1,2,4' }
        @{ Text = 'alle'; Count = 3; Expected = '1,2,3' }
        @{ Text = 'a'; Count = 3; Expected = '1,2,3' }
        @{ Text = '1,3,5,6,7 en 8'; Count = 9; Expected = '1,3,5,6,7,8' }
        @{ Text = 'en'; Count = 5; Expected = '' }
        @{ Text = '6'; Count = 5; Expected = '' }
        @{ Text = '0'; Count = 5; Expected = '' }
        @{ Text = 'x'; Count = 5; Expected = '' }
        @{ Text = '3-1'; Count = 5; Expected = '' }
    ) {
        InModuleScope AlignmentReadiness -Parameters $_ {
            (@(ConvertFrom-AlignmentSelection -Text $Text -Count $Count) -join ',') | Should -Be $Expected
        }
    }
}

Describe 'Tenantconfig' {
    It 'slaat op en leest terug, zonder CertificateValid op te slaan' {
        InModuleScope AlignmentReadiness {
            $dir = Join-Path ([IO.Path]::GetTempPath()) ("ar-cfg-" + [guid]::NewGuid().Guid)
            New-Item -ItemType Directory -Path $dir | Out-Null
            Mock Get-AlignmentDataPath { $dir }

            Save-AlignmentTenantConfig -Config ([pscustomobject]@{
                    TenantId = 't1'; DefaultDomain = 'contoso.nl'; CertificateNotAfter = (Get-Date).AddHours(1).ToString('o')
                    CertificateValid = $true
                })
            $raw = Get-Content (Join-Path $dir 'tenants/t1.json') -Raw
            $raw | Should -Not -Match 'CertificateValid'

            $cfg = Get-AlignmentTenantConfig -TenantId 't1'
            $cfg.DefaultDomain | Should -Be 'contoso.nl'
            $cfg.CertificateValid | Should -BeTrue

            Remove-Item $dir -Recurse -Force
        }
    }

    It 'markeert een verlopen certificaat' {
        InModuleScope AlignmentReadiness {
            $dir = Join-Path ([IO.Path]::GetTempPath()) ("ar-cfg-" + [guid]::NewGuid().Guid)
            New-Item -ItemType Directory -Path $dir | Out-Null
            Mock Get-AlignmentDataPath { $dir }

            Save-AlignmentTenantConfig -Config ([pscustomobject]@{ TenantId = 't2'; CertificateNotAfter = (Get-Date).AddHours(-1).ToString('o') })
            (Get-AlignmentTenantConfig -TenantId 't2').CertificateValid | Should -BeFalse

            Remove-Item $dir -Recurse -Force
        }
    }
}

Describe 'Certificaat en proof' -Skip:($IsMacOS) {
    # macOS-runners hebben geen ontgrendelde keychain; daar wordt dit handmatig getest.
    It 'maakt een certificaat met privesleutel en een geldige, ondertekende proof' {
        InModuleScope AlignmentReadiness {
            $cert = New-AlignmentCertificate -Name 'AlignmentReadiness pester' -ValidityHours 1
            try {
                $stored = Get-AlignmentCertificate -Thumbprint $cert.Thumbprint
                $stored | Should -Not -BeNullOrEmpty
                $stored.HasPrivateKey | Should -BeTrue
                ($stored.NotAfter - (Get-Date)).TotalMinutes | Should -BeLessOrEqual 61

                $jwt = New-AlignmentKeyProof -Certificate $stored -ApplicationObjectId 'obj-1'
                $parts = $jwt.Split('.')
                $parts.Count | Should -Be 3

                $decode = {
                    param($x)
                    $x = $x.Replace('-', '+').Replace('_', '/')
                    switch ($x.Length % 4) { 2 { $x += '==' } 3 { $x += '=' } }
                    [Convert]::FromBase64String($x)
                }
                $payload = [Text.Encoding]::UTF8.GetString((& $decode $parts[1])) | ConvertFrom-Json
                $payload.iss | Should -Be 'obj-1'
                $payload.aud | Should -Be '00000002-0000-0000-c000-000000000000'

                $rsa = [System.Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPublicKey($stored)
                $rsa.VerifyData([Text.Encoding]::UTF8.GetBytes("$($parts[0]).$($parts[1])"), (& $decode $parts[2]),
                    [System.Security.Cryptography.HashAlgorithmName]::SHA256,
                    [System.Security.Cryptography.RSASignaturePadding]::Pkcs1) | Should -BeTrue
            }
            finally {
                Remove-AlignmentCertificate -Thumbprint $cert.Thumbprint -Confirm:$false
            }
            Get-AlignmentCertificate -Thumbprint $cert.Thumbprint | Should -BeNullOrEmpty
        }
    }
}

Describe 'New-AlignmentApp' {
    BeforeEach {
        InModuleScope AlignmentReadiness {
            $script:Posted = [System.Collections.Generic.List[object]]::new()
            $script:FakeCert = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new(
                [System.Security.Cryptography.X509Certificates.CertificateRequest]::new(
                    'CN=fake', [System.Security.Cryptography.RSA]::Create(2048),
                    [System.Security.Cryptography.HashAlgorithmName]::SHA256,
                    [System.Security.Cryptography.RSASignaturePadding]::Pkcs1
                ).CreateSelfSigned([datetimeoffset]::Now, [datetimeoffset]::Now.AddHours(24)).RawData)

            Mock Connect-AlignmentDelegated { [pscustomobject]@{ Account = 'admin@contoso.nl'; TenantId = 't1' } }
            Mock Disconnect-MgGraph { }
            Mock Connect-AlignmentTenant { }
            if (-not (Get-Command Get-MgContext -ErrorAction SilentlyContinue)) { function global:Get-MgContext { } }
            Mock Get-MgContext { [pscustomobject]@{ AuthType = 'AppOnly'; Scopes = @('Policy.Read.All', 'Directory.Read.All', 'AuditLog.Read.All', 'UserAuthenticationMethod.Read.All', 'Reports.Read.All', 'RoleManagement.Read.Directory', 'Policy.ReadWrite.ConditionalAccess', 'User.EnableDisableAccount.All', 'User.Read.All', 'User.DeleteRestore.All') } }
            Mock Save-AlignmentTenantConfig { }
            Mock New-AlignmentCertificate { $script:FakeCert }
            Mock Write-Host { }
            Mock Invoke-AlignmentGraph {
                switch -Regex ($Uri) {
                    '/organization' {
                        @{ id = 't1'; displayName = 'Contoso'; verifiedDomains = @(
                                @{ name = 'contoso.onmicrosoft.com'; isInitial = $true; isDefault = $false }
                                @{ name = 'contoso.nl'; isInitial = $false; isDefault = $true }) }
                    }
                    "applications\?\`$filter" { }
                    "appId='00000003" {
                        @{ id = 'graph-sp'; displayName = 'Microsoft Graph'; appRoles = @(
                                foreach ($n in 'Policy.Read.All', 'Directory.Read.All', 'AuditLog.Read.All', 'UserAuthenticationMethod.Read.All', 'Reports.Read.All', 'RoleManagement.Read.Directory', 'Policy.ReadWrite.ConditionalAccess', 'User.EnableDisableAccount.All', 'User.Read.All', 'User.DeleteRestore.All') {
                                    @{ id = "role-$n"; value = $n; allowedMemberTypes = @('Application') }
                                }) }
                    }
                    "appId='00000002" {
                        @{ id = 'exo-sp'; displayName = 'Office 365 Exchange Online'; appRoles = @(
                                @{ id = 'role-exo'; value = 'Exchange.ManageAsApp'; allowedMemberTypes = @('Application') }) }
                    }
                    '^/v1.0/applications$' { $script:Posted.Add(@{ Uri = $Uri; Body = $Body }); @{ id = 'app-obj'; appId = 'app-id' } }
                    '^/v1.0/servicePrincipals$' { $script:Posted.Add(@{ Uri = $Uri; Body = $Body }); @{ id = 'sp-id' } }
                    default { $script:Posted.Add(@{ Uri = $Uri; Body = $Body }); @{} }
                }
            }
        }
    }

    It 'maakt een read-only app met tag, Exchange-recht en Global Reader' {
        InModuleScope AlignmentReadiness {
            New-AlignmentApp -TenantId 'contoso.nl' -Confirm:$false

            $app = ($script:Posted | Where-Object Uri -EQ '/v1.0/applications').Body
            $app.tags | Should -Contain 'AlignmentReadiness'
            $app.signInAudience | Should -Be 'AzureADMyOrg'
            $app.keyCredentials.Count | Should -Be 1

            $graphRoles = ($app.requiredResourceAccess | Where-Object { $_.resourceAppId -eq '00000003-0000-0000-c000-000000000000' }).resourceAccess.id
            $graphRoles | Should -Contain 'role-Policy.Read.All'
            $graphRoles | Should -Not -Contain 'role-Policy.ReadWrite.ConditionalAccess'

            @($script:Posted | Where-Object Uri -Match 'appRoleAssignments').Count | Should -Be 7
            ($script:Posted | Where-Object Uri -Match 'roleAssignments$' | Where-Object Uri -NotMatch 'appRole').Body.roleDefinitionId |
                Should -Be 'f2ef992c-3afb-46b9-b7cf-a126ee74c451'

            Should -Invoke Save-AlignmentTenantConfig -Times 1 -ParameterFilter {
                $Config.InitialDomain -eq 'contoso.onmicrosoft.com' -and $Config.ActionsEnabled -eq $false
            }
        }
    }

    It 'voegt schrijfrecht op CA alleen toe met -EnableActions' {
        InModuleScope AlignmentReadiness {
            New-AlignmentApp -TenantId 'contoso.nl' -EnableActions -Confirm:$false

            $app = ($script:Posted | Where-Object Uri -EQ '/v1.0/applications').Body
            $graphRoles = ($app.requiredResourceAccess | Where-Object { $_.resourceAppId -eq '00000003-0000-0000-c000-000000000000' }).resourceAccess.id
            $graphRoles | Should -Contain 'role-Policy.ReadWrite.ConditionalAccess'
            $graphRoles | Should -Contain 'role-User.EnableDisableAccount.All'
        }
    }

    It 'ruimt app en certificaat op als een stap na het aanmaken mislukt' {
        InModuleScope AlignmentReadiness {
            Mock Save-AlignmentTenantConfig { throw 'schijf vol' }
            Mock Remove-AlignmentAppObject { }
            Mock Remove-AlignmentCertificate { }

            { New-AlignmentApp -TenantId 'contoso.nl' -Confirm:$false } | Should -Throw '*schijf vol*'
            Should -Invoke Remove-AlignmentAppObject -Times 1 -Exactly -ParameterFilter { $AppObjectId -eq 'app-obj' }
            Should -Invoke Remove-AlignmentCertificate -Times 1 -Exactly
        }
    }

    It 'meldt de oorspronkelijke fout, ook als opruimen niet lukt' {
        InModuleScope AlignmentReadiness {
            Mock Save-AlignmentTenantConfig { throw 'schijf vol' }
            Mock Remove-AlignmentAppObject { throw 'geen rechten' }
            Mock Remove-AlignmentCertificate { }
            Mock Start-Sleep { }

            { New-AlignmentApp -TenantId 'contoso.nl' -Confirm:$false } | Should -Throw '*schijf vol*'
            Should -Invoke Remove-AlignmentAppObject -Times 3 -Exactly
            Should -Invoke Write-Host -ParameterFilter { "$Object" -like '*staat nog in de tenant*' }
        }
    }
}

Describe 'Invoke-AlignmentGraph bij 403' {
    It 'haalt als app een keer een nieuw token op en probeert opnieuw' {
        InModuleScope AlignmentReadiness {
            if (-not (Get-Command Get-MgContext -ErrorAction SilentlyContinue)) { function global:Get-MgContext { } }
            if (-not (Get-Command Invoke-MgGraphRequest -ErrorAction SilentlyContinue)) { function global:Invoke-MgGraphRequest { } }
            $script:Session = [pscustomobject]@{ TenantId = 't1' }
            $script:Calls = 0
            Mock Get-MgContext { [pscustomobject]@{ AuthType = 'AppOnly' } }
            Mock Connect-AlignmentTenant { }
            Mock Invoke-MgGraphRequest {
                $script:Calls++
                if ($script:Calls -eq 1) { throw 'Response status code does not indicate success: 403 (Forbidden).' }
                @{ ok = $true }
            }
            (Invoke-AlignmentGraph -Uri '/v1.0/identity/conditionalAccess/policies').ok | Should -BeTrue
            Should -Invoke Connect-AlignmentTenant -Times 1
            $script:Session = $null
        }
    }

    It 'probeert niet opnieuw bij een delegated login' {
        InModuleScope AlignmentReadiness {
            if (-not (Get-Command Get-MgContext -ErrorAction SilentlyContinue)) { function global:Get-MgContext { } }
            if (-not (Get-Command Invoke-MgGraphRequest -ErrorAction SilentlyContinue)) { function global:Invoke-MgGraphRequest { } }
            $script:Session = [pscustomobject]@{ TenantId = 't1' }
            Mock Get-MgContext { [pscustomobject]@{ AuthType = 'Delegated' } }
            Mock Connect-AlignmentTenant { }
            Mock Invoke-MgGraphRequest { throw 'Response status code does not indicate success: 403 (Forbidden).' }
            { Invoke-AlignmentGraph -Uri '/v1.0/applications' } | Should -Throw '*403*'
            Should -Invoke Connect-AlignmentTenant -Times 0
            $script:Session = $null
        }
    }
}

Describe 'Remove-AlignmentAppObject' {
    It 'weigert een app zonder tag van deze module' {
        InModuleScope AlignmentReadiness {
            Mock Invoke-AlignmentGraph {
                if ($Method -eq 'DELETE') { throw 'mag niet verwijderen' }
                @{ id = 'x'; appId = 'y'; displayName = 'Andere app'; tags = @() }
            }
            { Remove-AlignmentAppObject -AppObjectId 'x' -Confirm:$false } | Should -Throw '*niet door deze module*'
            Should -Invoke Invoke-AlignmentGraph -Times 0 -ParameterFilter { $Method -eq 'DELETE' }
        }
    }
}

Describe 'Update-AlignmentAppPermission' {
    BeforeEach {
        InModuleScope AlignmentReadiness {
            $script:Session = $null
            $script:Writes = [System.Collections.Generic.List[object]]::new()
            $script:Tags = @('AlignmentReadiness')
            $script:Granted = @($script:GraphReadPermissions) + 'Policy.ReadWrite.ConditionalAccess'
            $script:ReaderRole = $script:GlobalReaderRoleId
            $script:TestConfig = [pscustomobject]@{
                TenantId = 't1'; DefaultDomain = 'contoso.nl'; AppObjectId = 'app-obj'; ActionsEnabled = $true; ExchangeEnabled = $true
                CertificateNotAfter = (Get-Date).AddHours(5).ToString('o')
            }
            if (-not (Get-Command Disconnect-MgGraph -ErrorAction SilentlyContinue)) { function global:Disconnect-MgGraph { } }
            Mock Connect-AlignmentDelegated { }
            Mock Disconnect-MgGraph { }
            Mock Disconnect-AlignmentTenant { $script:Session = $null }
            Mock Connect-AlignmentTenant { }
            Mock Wait-AlignmentAppPermission { $true }
            Mock Save-AlignmentTenantConfig { }
            Mock Read-AlignmentConfirmation { $true }
            Mock Write-Host { }
            Mock Invoke-AlignmentGraph {
                if ($Method -and $Method -ne 'GET') { $script:Writes.Add(@{ Method = $Method; Uri = $Uri; Body = $Body }); return }
                switch -Regex ($Uri) {
                    '/applications/app-obj' {
                        @{ id = 'app-obj'; appId = 'app-id'; displayName = 'App'; tags = $script:Tags; requiredResourceAccess = @(
                                @{ resourceAppId = $script:GraphAppId; resourceAccess = @(@{ id = 'role-Policy.Read.All'; type = 'Role' }, @{ id = 'eigen-scope'; type = 'Scope' }) }
                                @{ resourceAppId = 'andere-api'; resourceAccess = @(@{ id = 'iets'; type = 'Role' }) }) }
                    }
                    "appId='00000003" {
                        @{ id = 'graph-sp'; displayName = 'Microsoft Graph'; appRoles = @(
                                foreach ($n in $script:GraphReadPermissions + $script:GraphActionPermissions) { @{ id = "role-$n"; value = $n; allowedMemberTypes = @('Application') } }) }
                    }
                    "appId='00000002" { @{ id = 'exo-sp'; displayName = 'Exchange'; appRoles = @(@{ id = 'role-exo'; value = 'Exchange.ManageAsApp'; allowedMemberTypes = @('Application') }) } }
                    'servicePrincipals\?' { @{ id = 'sp-id' } }
                    'appRoleAssignments' {
                        $script:Granted | ForEach-Object { @{ resourceId = 'graph-sp'; appRoleId = "role-$_" } }
                        @{ resourceId = 'exo-sp'; appRoleId = 'role-exo' }
                    }
                    'directory/roleAssignments' { @{ roleDefinitionId = $script:ReaderRole } }
                }
            }
        }
    }
    AfterEach { InModuleScope AlignmentReadiness { $script:Session = $null } }

    It 'voegt alleen ontbrekende rechten toe en behoudt wat er al staat' {
        InModuleScope AlignmentReadiness {
            Update-AlignmentAppPermission -Config $script:TestConfig -Confirm:$false

            @($script:Writes | Where-Object Method -EQ 'POST' | ForEach-Object { $_.Body.appRoleId }) |
                Should -Be @('role-User.EnableDisableAccount.All', 'role-User.Read.All', 'role-User.DeleteRestore.All')
            $rra = @($script:Writes | Where-Object Method -EQ 'PATCH')[0].Body.requiredResourceAccess
            $graph = ($rra | Where-Object { $_.resourceAppId -eq $script:GraphAppId }).resourceAccess
            @($graph | Where-Object { $_.id -eq 'eigen-scope' }).type | Should -Be 'Scope'
            @($graph | Where-Object { $_.id -eq 'role-Policy.Read.All' }).Count | Should -Be 1
            $graph.id | Should -Contain 'role-User.DeleteRestore.All'
            $rra.resourceAppId | Should -Contain 'andere-api'
            Should -Invoke Wait-AlignmentAppPermission -Times 1 -Exactly -ParameterFilter { $Permission -contains 'User.DeleteRestore.All' }
        }
    }

    It 'geeft een leesapp geen schrijfrechten, tenzij daarom gevraagd is' {
        InModuleScope AlignmentReadiness {
            $script:Granted = $script:GraphReadPermissions
            $script:TestConfig.ActionsEnabled = $false
            Update-AlignmentAppPermission -Config $script:TestConfig -Confirm:$false
            $script:Writes.Count | Should -Be 0
            $script:TestConfig.ActionsEnabled | Should -BeFalse

            Update-AlignmentAppPermission -Config $script:TestConfig -EnableActions -Confirm:$false
            @($script:Writes | Where-Object Method -EQ 'POST').Count | Should -Be 4
            $script:TestConfig.ActionsEnabled | Should -BeTrue
        }
    }

    It 'wijst Global Reader toe als die ontbreekt' {
        InModuleScope AlignmentReadiness {
            $script:ReaderRole = 'andere-rol'
            Update-AlignmentAppPermission -Config $script:TestConfig -Confirm:$false
            @($script:Writes | Where-Object { $_.Uri -like '*directory/roleAssignments' }).Body.roleDefinitionId | Should -Be $script:GlobalReaderRoleId
        }
    }

    It 'wijzigt niets zonder bevestiging en herstelt de verbinding' {
        InModuleScope AlignmentReadiness {
            $script:Session = [pscustomobject]@{ TenantId = 't1' }
            Mock Read-AlignmentConfirmation { $false }
            Update-AlignmentAppPermission -Config $script:TestConfig -Confirm:$false
            $script:Writes.Count | Should -Be 0
            Should -Invoke Save-AlignmentTenantConfig -Times 0
            Should -Invoke Wait-AlignmentAppPermission -Times 0
            Should -Invoke Connect-AlignmentTenant -Times 1 -Exactly
        }
    }

    It 'weigert een app zonder tag van deze module' {
        InModuleScope AlignmentReadiness {
            $script:Tags = @()
            { Update-AlignmentAppPermission -Config $script:TestConfig -Confirm:$false } | Should -Throw '*niet door deze module*'
            $script:Writes.Count | Should -Be 0
        }
    }

    It 'wacht niet op inloggen als het certificaat verlopen is' {
        InModuleScope AlignmentReadiness {
            $script:TestConfig.CertificateNotAfter = (Get-Date).AddHours(-1).ToString('o')
            Update-AlignmentAppPermission -Config $script:TestConfig -Confirm:$false
            Should -Invoke Wait-AlignmentAppPermission -Times 0
            Should -Invoke Write-Host -ParameterFilter { "$Object" -like '*optie 2*' }
        }
    }
}
