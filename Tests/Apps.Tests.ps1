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
                    'b' = @{ Owners = @('jan@x.nl'); SecretCount = 1; CertificateCount = 0 }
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
            $rows[0].Advies | Should -Match 'owners verwijderen'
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
                    'servicePrincipals/b/owners' { @{ id = 'u1'; userPrincipalName = 'jan@x.nl' }; break }
                    'applications/obj/owners' { @{ id = 'u1'; userPrincipalName = 'jan@x.nl' }; @{ id = 'u2'; userPrincipalName = 'piet@x.nl' }; break }
                    'applications\(appId=' { @{ id = 'obj'; passwordCredentials = @(@{ endDateTime = '2099-01-01T00:00:00Z' }, @{ endDateTime = '2020-01-01T00:00:00Z' }); keyCredentials = @() }; break }
                    'servicePrincipals\?' { @{ id = 'b'; appId = 'app-b'; displayName = 'B'; appOwnerOrganizationId = 'tenant'; accountEnabled = $true }; break }
                    'servicePrincipalSignInActivities' { throw '403' }
                }
            }
            try { Get-AlignmentPrivilegedApp } finally { $script:Session = $null }
            @($script:Shown).Count | Should -Be 1
            $script:Shown[0].Owners | Should -Be 'jan@x.nl, piet@x.nl'
            $script:Shown[0].Secrets | Should -Be 1
            $script:Shown[0].LaatsteAlsApp | Should -Be 'onbekend'
            Should -Invoke Invoke-AlignmentGraph -Times 0 -Exactly -ParameterFilter { $Method -and $Method -ne 'GET' }
        }
    }
}

Describe 'Optie 34' {
    It 'bestaat en vraagt een verbinding' {
        InModuleScope AlignmentReadiness {
            ($script:MenuOptions | Where-Object Number -EQ 34).RequiresConnection | Should -BeTrue
        }
    }
}
