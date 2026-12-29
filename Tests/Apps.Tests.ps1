BeforeAll {
    $env:ALIGNMENTREADINESS_NOUPDATECHECK = '1'
    Import-Module (Join-Path $PSScriptRoot '../AlignmentReadiness/AlignmentReadiness.psd1') -Force
}

Describe 'Select-AlignmentAppGrant' {
    It 'vindt applicatierechten, delegated rechten en Entra-rollen, en negeert de rest' {
        InModuleScope AlignmentReadiness {
            $grants = @(Select-AlignmentAppGrant -GraphSpId 'graph' -AppRoleName @{ 'r1' = 'RoleManagement.ReadWrite.Directory'; 'r2' = 'User.Read.All' } `
                    -AppRoleAssignment @(
                        @{ principalId = 'a'; appRoleId = 'r1' }
                        @{ principalId = 'a'; appRoleId = 'r2' }
                        @{ principalId = 'a'; appRoleId = 'onbekend' }) `
                    -DelegatedGrant @(
                        @{ clientId = 'b'; resourceId = 'graph'; consentType = 'Principal'; scope = ' User.Read Group.ReadWrite.All' }
                        @{ clientId = 'b'; resourceId = 'graph'; consentType = 'Principal'; scope = 'Group.ReadWrite.All' }
                        @{ clientId = 'c'; resourceId = 'graph'; consentType = 'AllPrincipals'; scope = 'Directory.ReadWrite.All' }
                        @{ clientId = 'd'; resourceId = 'andere-api'; consentType = 'AllPrincipals'; scope = 'Directory.ReadWrite.All' }) `
                    -RoleAssignment @(
                        @{ principalId = 'e'; roleDefinitionId = '62e90394-69f5-4237-9190-012177145e10'; directoryScopeId = '/' }
                        @{ principalId = 'f'; roleDefinitionId = '9b895d92-2cd3-44c7-9d02-a6ac2d5ea5c3'; directoryScopeId = '/app-1' }))

            $grants.SpId | Should -Be @('a', 'b', 'c', 'e')
            $grants[0].Path | Should -Be 'direct'
            $grants[1].Kind | Should -Be 'delegated, 2 gebruiker(s)'
            $grants[1].Path | Should -Be 'indirect'
            $grants[2].Kind | Should -Be 'delegated, alle gebruikers'
            $grants[3].Name | Should -Be 'Global Administrator'
        }
    }

    It 'geeft niets terug zonder invoer' {
        InModuleScope AlignmentReadiness { @(Select-AlignmentAppGrant).Count | Should -Be 0 }
    }
}

Describe 'Select-AlignmentPrivilegedApp' {
    BeforeAll {
        InModuleScope AlignmentReadiness {
            $script:TestApps = @{
                Grant    = @(
                    [pscustomobject]@{ SpId = 'a'; Name = 'Group.ReadWrite.All'; Kind = 'applicatie'; Path = 'indirect' }
                    [pscustomobject]@{ SpId = 'b'; Name = 'Group.ReadWrite.All'; Kind = 'applicatie'; Path = 'indirect' }
                    [pscustomobject]@{ SpId = 'b'; Name = 'RoleManagement.ReadWrite.Directory'; Kind = 'applicatie'; Path = 'direct' }
                    [pscustomobject]@{ SpId = 'm'; Name = 'User.DeleteRestore.All'; Kind = 'applicatie'; Path = 'direct' }
                    [pscustomobject]@{ SpId = 'gebruiker'; Name = 'Global Administrator'; Kind = 'Entra-rol'; Path = 'direct' })
                SpById   = @{
                    'a' = @{ id = 'a'; appId = 'app-a'; displayName = 'A extern'; appOwnerOrganizationId = 'elders'; accountEnabled = $true }
                    'b' = @{ id = 'b'; appId = 'app-b'; displayName = 'B eigen'; appOwnerOrganizationId = 'tenant'; accountEnabled = $true }
                    'm' = @{ id = 'm'; appId = 'app-m'; displayName = 'Module'; appOwnerOrganizationId = 'tenant'; accountEnabled = $true }
                }
                DetailById = @{
                    'a' = @{ Owners = @(); SecretCount = $null; CertificateCount = $null }
                    'b' = @{ Owners = @([pscustomobject]@{ Name = 'jan@x.nl'; IsAdmin = $false }); SecretCount = 1; CertificateCount = 0 }
                    'm' = @{ Owners = @(); SecretCount = 0; CertificateCount = 1 }
                }
                TenantId = 'tenant'
                OwnAppId = 'app-m'
                Now      = [datetime] '2026-12-29'
            }
        }
    }

    It 'maakt een regel per app, direct eerst, met advies' {
        InModuleScope AlignmentReadiness {
            $activity = @{
                'app-a' = @{ applicationAuthenticationClientSignInActivity = @{ lastSignInDateTime = '2026-12-20T08:00:00Z' } }
                'app-b' = @{
                    delegatedClientSignInActivity = @{ lastSignInDateTime = '2026-06-01T08:00:00Z' }
                    # Gebruik als API (resource) telt niet als gebruik door de app zelf.
                    lastSignInActivity            = @{ lastSignInDateTime = '2026-12-28T08:00:00Z' }
                }
            }
            $a = $script:TestApps
            $rows = @(Select-AlignmentPrivilegedApp @a -ActivityByAppId $activity)
            $rows.App | Should -Be @('B eigen', 'Module', 'A extern')
            $rows.Soort | Should -Be @('eigen', 'deze module', 'extern')
            $rows[0].Pad | Should -Be 'direct'
            $rows[0].Advies | Should -Match 'mogelijk ongebruikt'
            $rows[0].Advies | Should -Match 'owner zonder adminrol vervangen'
            $rows[0].Advies | Should -Match 'secret vervangen'
            $rows[1].Advies | Should -Match 'optie 4'
            $rows[2].Advies | Should -Be 'nagaan of deze rechten nodig zijn'
            $rows[2].Owners | Should -Be 'geen'
            $rows[2].Secrets | Should -Be '-'
        }
    }

    It 'noemt een app niet ongebruikt als het rapport ontbreekt' {
        InModuleScope AlignmentReadiness {
            $a = $script:TestApps
            $rows = @(Select-AlignmentPrivilegedApp @a -ActivityByAppId $null)
            $rows[0].LaatsteAlsApp | Should -Be 'onbekend'
            $rows.Advies -join ' ' | Should -Not -Match 'ongebruikt'
        }
    }
}

Describe 'Get-AlignmentPrivilegedApp' {
    It 'werkt van begin tot eind en doet alleen GET-aanroepen' {
        InModuleScope AlignmentReadiness {
            $script:Session = [pscustomobject]@{ TenantId = 'tenant'; Config = [pscustomobject]@{ AppId = 'app-m' } }
            $script:Shown = $null
            Mock Write-Host { }
            Mock Write-AlignmentSection { $script:Shown = $Rows }
            Mock Read-AlignmentConfirmation { $false }
            Mock Invoke-AlignmentGraph {
                switch -Regex ($Uri) {
                    "servicePrincipals\(appId=" { @{ id = 'graph'; appRoles = @(@{ id = 'r1'; value = 'Application.ReadWrite.All' }) }; break }
                    'appRoleAssignedTo' { @{ principalId = 'b'; appRoleId = 'r1' }; break }
                    'roleManagement/directory/roleAssignments' { @{ principalId = 'u2'; roleDefinitionId = '62e90394-69f5-4237-9190-012177145e10'; directoryScopeId = '/' }; break }
                    'transitiveMemberOf' { @{ id = 'groep-x' }; break }
                    'servicePrincipals/b\?' { @{ id = 'b'; passwordCredentials = @(@{ endDateTime = '2099-01-01T00:00:00Z' }); keyCredentials = @() }; break }
                    'servicePrincipals/b/owners' { @{ id = 'u1'; userPrincipalName = 'jan@x.nl' }; break }
                    'applications/obj/owners' { @{ id = 'u1'; userPrincipalName = 'jan@x.nl' }; @{ id = 'u2'; userPrincipalName = 'piet@x.nl' }; break }
                    'applications\(appId=' { @{ id = 'obj'; passwordCredentials = @(@{ endDateTime = '2099-01-01T00:00:00Z' }, @{ endDateTime = '2020-01-01T00:00:00Z' }); keyCredentials = @() }; break }
                    'servicePrincipals\?' { @{ id = 'b'; appId = 'app-b'; displayName = 'B'; appOwnerOrganizationId = 'tenant'; accountEnabled = $true }; break }
                    'servicePrincipalSignInActivities' { throw '403' }
                }
            }
            try { Get-AlignmentPrivilegedApp } finally { $script:Session = $null }
            @($script:Shown).Count | Should -Be 1
            $script:Shown[0].Owners | Should -Be 'jan@x.nl (geen adminrol), piet@x.nl'
            $script:Shown[0].CredentialsOpSP | Should -Be 1
            $script:Shown[0].Advies | Should -Match 'credentials op de service principal'
            $script:Shown[0].Secrets | Should -Be 1
            $script:Shown[0].LaatsteAlsApp | Should -Be 'onbekend'
            Should -Invoke Invoke-AlignmentGraph -Times 0 -Exactly -ParameterFilter { $Method -and $Method -ne 'GET' }
        }
    }
}

Describe 'Owners en adminrollen' {
    It 'geeft geen owner-advies als alle owners een adminrol hebben, en meldt onbekend apart' {
        InModuleScope AlignmentReadiness {
            $grant = [pscustomobject]@{ SpId = 'a'; Name = 'Group.ReadWrite.All'; Kind = 'applicatie'; Path = 'indirect' }
            $sp = @{ 'a' = @{ id = 'a'; appId = 'app-a'; displayName = 'A' } }
            foreach ($case in @(
                    @{ IsAdmin = $true; Owners = 'x'; Pattern = '^nagaan of deze rechten nodig zijn$' }
                    @{ IsAdmin = $null; Owners = 'x (adminrol onbekend)'; Pattern = 'nagaan of de owners' }
                    @{ IsAdmin = $false; Owners = 'x (geen adminrol)'; Pattern = 'owner zonder adminrol' })) {
                $detail = @{ 'a' = @{ Owners = @([pscustomobject]@{ Name = 'x'; IsAdmin = $case.IsAdmin }) } }
                $row = Select-AlignmentPrivilegedApp -Grant $grant -SpById $sp -DetailById $detail -ActivityByAppId $null
                $row.Owners | Should -Be $case.Owners
                $row.Advies | Should -Match $case.Pattern
            }
        }
    }

    It 'telt alleen rollen op de hele tenant, inclusief eligible' {
        InModuleScope AlignmentReadiness {
            $ga = '62e90394-69f5-4237-9190-012177145e10'
            Mock Invoke-AlignmentGraph { @{ principalId = 'pim'; roleDefinitionId = '62e90394-69f5-4237-9190-012177145e10'; directoryScopeId = '/' } }
            $ids = Get-AlignmentAppAdminId -RoleAssignment @(
                @{ principalId = 'ga'; roleDefinitionId = $ga; directoryScopeId = '/' }
                @{ principalId = 'au'; roleDefinitionId = $ga; directoryScopeId = '/administrativeUnits/1' }
                @{ principalId = 'lezer'; roleDefinitionId = 'andere-rol'; directoryScopeId = '/' })
            @($ids.Keys | Sort-Object) | Should -Be @('ga', 'pim')

            Mock Invoke-AlignmentGraph { throw '403' }
            (Get-AlignmentAppAdminId).Count | Should -Be 0
        }
    }

    It 'herkent een rol via een groep en gokt niet bij een fout' {
        InModuleScope AlignmentReadiness {
            Mock Invoke-AlignmentGraph { @{ id = 'g1' } }
            Test-AlignmentAppOwnerAdmin -Owner @{ id = 'u' } -AdminId @{ 'g1' = $true } | Should -BeTrue
            Test-AlignmentAppOwnerAdmin -Owner @{ id = 'u' } -AdminId @{ 'g2' = $true } | Should -BeFalse
            Test-AlignmentAppOwnerAdmin -Owner @{ id = 's'; '@odata.type' = '#microsoft.graph.servicePrincipal' } | Should -BeFalse
            Should -Invoke Invoke-AlignmentGraph -Times 1 -Exactly -ParameterFilter { $Uri -like '/v1.0/servicePrincipals/s/*' }
            Mock Invoke-AlignmentGraph { throw '403' }
            Test-AlignmentAppOwnerAdmin -Owner @{ id = 'u' } | Should -BeNullOrEmpty
        }
    }
}

Describe 'Get-AlignmentSpCredentialCount' {
    It 'telt alleen geldige credentials en slaat managed identities en SAML-apps over' {
        InModuleScope AlignmentReadiness {
            Mock Invoke-AlignmentGraph { @{ id = 's'; passwordCredentials = @(@{ endDateTime = '2099-01-01T00:00:00Z' }, @{ endDateTime = '2020-01-01T00:00:00Z' }); keyCredentials = @(@{ endDateTime = '2099-01-01T00:00:00Z' }) } }
            Get-AlignmentSpCredentialCount -ServicePrincipal @{ id = 's' } | Should -Be 2
            Get-AlignmentSpCredentialCount -ServicePrincipal @{ id = 's'; servicePrincipalType = 'ManagedIdentity' } | Should -BeNullOrEmpty
            Get-AlignmentSpCredentialCount -ServicePrincipal @{ id = 's'; preferredSingleSignOnMode = 'saml' } | Should -BeNullOrEmpty
            Mock Invoke-AlignmentGraph { throw '403' }
            Get-AlignmentSpCredentialCount -ServicePrincipal @{ id = 's' } | Should -BeNullOrEmpty
        }
    }
}

Describe 'Advies zonder geldige credentials' {
    It 'geldt alleen voor apps zonder delegated rechten' {
        InModuleScope AlignmentReadiness {
            $sp = @{ 'a' = @{ id = 'a'; appId = 'app-a'; displayName = 'A' }; 'b' = @{ id = 'b'; appId = 'app-b'; displayName = 'B' } }
            $none = @{ Owners = @(); SecretCount = 0; CertificateCount = 0; NoCredential = $true }
            $rows = @(Select-AlignmentPrivilegedApp -SpById $sp -DetailById @{ 'a' = $none; 'b' = $none } -ActivityByAppId $null -Grant @(
                    [pscustomobject]@{ SpId = 'a'; Name = 'Group.ReadWrite.All'; Kind = 'applicatie'; Path = 'indirect' }
                    [pscustomobject]@{ SpId = 'b'; Name = 'Group.ReadWrite.All'; Kind = 'delegated, alle gebruikers'; Path = 'indirect' }))
            $rows[0].Advies | Should -Match 'geen geldige credentials'
            $rows[1].Advies | Should -Not -Match 'geen geldige credentials'
        }
    }

    It 'telt federated credentials en credentials op de service principal mee, en is voorzichtig bij fouten' {
        InModuleScope AlignmentReadiness {
            Mock Invoke-AlignmentGraph { if ($Uri -match 'servicePrincipals') { @{ id = 's'; passwordCredentials = @(); keyCredentials = @() } } }
            Test-AlignmentAppWithoutCredential -ApplicationId 'o' -ServicePrincipalId 's' | Should -BeTrue
            Mock Invoke-AlignmentGraph { if ($Uri -match 'federated') { @{ id = 'f' } } else { @{ id = 's' } } }
            Test-AlignmentAppWithoutCredential -ApplicationId 'o' -ServicePrincipalId 's' | Should -BeFalse
            Mock Invoke-AlignmentGraph { if ($Uri -match 'servicePrincipals') { @{ id = 's'; passwordCredentials = @(@{ endDateTime = '2099-01-01T00:00:00Z' }) } } }
            Test-AlignmentAppWithoutCredential -ApplicationId 'o' -ServicePrincipalId 's' | Should -BeFalse
            Mock Invoke-AlignmentGraph { throw '403' }
            Test-AlignmentAppWithoutCredential -ApplicationId 'o' -ServicePrincipalId 's' | Should -BeFalse
        }
    }
}

Describe 'Get-AlignmentSecretRestriction' {
    It 'leest <Naam>' -ForEach @(
        @{ Naam = 'policy uit'; Aan = $false; State = 'enabled'; Datum = $null; Enabled = $false; Jaar = $null }
        @{ Naam = 'restrictie uit'; Aan = $true; State = 'disabled'; Datum = $null; Enabled = $false; Jaar = $null }
        @{ Naam = 'aan voor alle apps'; Aan = $true; State = 'enabled'; Datum = '0001-01-01T00:00:00Z'; Enabled = $true; Jaar = $null }
        @{ Naam = 'aan vanaf een datum'; Aan = $true; State = 'enabled'; Datum = '2026-12-29T00:00:00Z'; Enabled = $true; Jaar = 2026 }
    ) {
        InModuleScope AlignmentReadiness -Parameters @{ C = $_ } {
            $policy = @{ isEnabled = $C.Aan; applicationRestrictions = @{ passwordCredentials = @(@{ restrictionType = 'passwordAddition'; state = $C.State; restrictForAppsCreatedAfterDateTime = $C.Datum }) } }
            $r = Get-AlignmentSecretRestriction -Policy $policy -Scope applicationRestrictions
            $r.Enabled | Should -Be $C.Enabled
            $year = if ($r.After) { $r.After.Year }
            $year | Should -Be $C.Jaar
        }
    }

    It 'is uit als er geen restricties zijn' {
        InModuleScope AlignmentReadiness {
            (Get-AlignmentSecretRestriction -Policy @{ isEnabled = $true } -Scope servicePrincipalRestrictions).Enabled | Should -BeFalse
        }
    }
}

Describe 'Select-AlignmentAppSecret' {
    It 'toont alleen geldige client secrets, met de laatste verloopdatum en wat de policy betekent' {
        InModuleScope AlignmentReadiness {
            $items = @(
                @{ appId = 'a'; displayName = 'A'; createdDateTime = '2025-01-01T00:00:00Z'; passwordCredentials = @(@{ endDateTime = '2027-02-01T12:00:00Z' }, @{ endDateTime = '2027-01-10T12:00:00Z' }, @{ endDateTime = '2020-01-01T00:00:00Z' }) }
                @{ appId = 'b'; displayName = 'B'; createdDateTime = '2026-12-20T00:00:00Z'; passwordCredentials = @(@{ endDateTime = '2027-02-01T12:00:00Z' }); keyCredentials = @(@{ endDateTime = '2028-01-01T00:00:00Z' }) }
                @{ appId = 'c'; displayName = 'Verlopen'; passwordCredentials = @(@{ endDateTime = '2020-01-01T00:00:00Z' }) }
                @{ appId = 'd'; displayName = 'Saml'; preferredSingleSignOnMode = 'saml'; passwordCredentials = @(@{ endDateTime = '2028-01-01T00:00:00Z' }) }
                @{ appId = 'e'; displayName = 'Geen'; passwordCredentials = @() })
            $use = @{ lastSignInDateTime = '2026-12-28T08:00:00Z' }
            $activity = @{ 'a' = @{ applicationAuthenticationClientSignInActivity = $use }; 'b' = @{ applicationAuthenticationClientSignInActivity = $use } }
            $r = [pscustomobject]@{ Enabled = $true; After = [datetime] '2026-12-01' }
            $rows = @(Select-AlignmentAppSecret -Item $items -Location 'app-registratie' -Restriction $r -ActivityByAppId $activity -Now ([datetime] '2026-12-29'))
            $rows.App | Should -Be @('A', 'B')
            $rows[0].Secrets | Should -Be 2
            $rows[0].EersteVerloopt | Should -Be '10-01-2027'
            $rows[0].LaatsteVerloopt | Should -Be '01-02-2027'
            $rows.NieuwSecretMag | Should -Be @('ja', 'NEE')
            $rows[0].Advies | Should -Match 'overzetten op certificaat'
            $rows[1].Advies | Should -Match 'nog nodig'

            $rows = @(Select-AlignmentAppSecret -Item $items[0] -Location 'x' -Restriction $r -ActivityByAppId @{} -Now ([datetime] '2026-12-29'))
            $rows[0].Advies | Should -Match 'mogelijk ongebruikt'
        }
    }
}

Describe 'Get-AlignmentAppSecretOverview' {
    It 'werkt van begin tot eind en doet alleen GET-aanroepen' {
        InModuleScope AlignmentReadiness {
            $script:Shown = $null
            Mock Write-Host { }
            Mock Write-AlignmentSection { $script:Shown = $Rows }
            Mock Read-AlignmentConfirmation { $false }
            Mock Invoke-AlignmentGraph {
                switch -Regex ($Uri) {
                    'defaultAppManagementPolicy' { @{ isEnabled = $false } }
                    '/applications\?' { @{ appId = 'a'; displayName = 'A'; passwordCredentials = @(@{ endDateTime = '2099-06-01T00:00:00Z' }) } }
                    '/servicePrincipals\?' { @{ appId = 'b'; displayName = 'B'; passwordCredentials = @(@{ endDateTime = '2098-06-01T00:00:00Z' }) } }
                    'SignInActivities' { throw '403' }
                }
            }
            Get-AlignmentAppSecretOverview
            $script:Shown.App | Should -Be @('B', 'A')
            $script:Shown.Plek | Should -Be @('service principal', 'app-registratie')
            $script:Shown.LaatsteGebruik | Should -Be @('onbekend', 'onbekend')
            Should -Invoke Invoke-AlignmentGraph -Times 0 -Exactly -ParameterFilter { $Method -and $Method -ne 'GET' }
        }
    }
}

Describe 'Opties 34 en 36' {
    It 'optie <_> bestaat en vraagt een verbinding' -ForEach @(34, 36) {
        InModuleScope AlignmentReadiness -Parameters @{ N = $_ } {
            ($script:MenuOptions | Where-Object Number -EQ $N).RequiresConnection | Should -BeTrue
        }
    }
}
