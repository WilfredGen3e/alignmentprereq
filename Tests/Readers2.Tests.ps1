BeforeAll {
    $env:ALIGNMENTREADINESS_NOUPDATECHECK = '1'
    Import-Module (Join-Path $PSScriptRoot '../AlignmentReadiness/AlignmentReadiness.psd1') -Force
}

Describe 'Select-AlignmentLicenseFeature' {
    It 'herkent P1 via een bundel en meldt ontbrekende functies' {
        InModuleScope AlignmentReadiness {
            $skus = @(
                @{ skuPartNumber = 'SPB'; capabilityStatus = 'Enabled'; prepaidUnits = @{ enabled = 25 }; servicePlans = @(
                        @{ servicePlanName = 'AAD_PREMIUM'; provisioningStatus = 'Success' }
                        @{ servicePlanName = 'ATP_ENTERPRISE'; provisioningStatus = 'Success' }
                        @{ servicePlanName = 'INTUNE_A'; provisioningStatus = 'Success' }
                        @{ servicePlanName = 'EXCHANGE_S_STANDARD'; provisioningStatus = 'Success' }) }
                @{ skuPartNumber = 'OUD'; capabilityStatus = 'Suspended'; prepaidUnits = @{ enabled = 5 }; servicePlans = @(
                        @{ servicePlanName = 'AAD_PREMIUM_P2'; provisioningStatus = 'Success' }) }
            )
            $rows = @(Select-AlignmentLicenseFeature -Sku $skus)
            ($rows | Where-Object Functie -EQ 'Entra ID P1').Aanwezig | Should -Be 'ja'
            ($rows | Where-Object Functie -EQ 'Entra ID P1').Via | Should -Be 'SPB'
            ($rows | Where-Object Functie -EQ 'Entra ID P1').Licenties | Should -Be 25
            ($rows | Where-Object Functie -EQ 'Entra ID P2').Aanwezig | Should -Be 'NEE'
            ($rows | Where-Object Functie -EQ 'Exchange Online').Aanwezig | Should -Be 'ja'
        }
    }
}

Describe 'Get-AlignmentCAExclusionMap en Select-AlignmentBreakGlassCandidate' {
    It 'vindt break-glass via naam en via brede uitsluiting, en meldt waar hij ontbreekt' {
        InModuleScope AlignmentReadiness {
            Mock Invoke-AlignmentGraph { @(@{ id = 'bg2' }) } -ParameterFilter { $Uri -match 'transitiveMembers' }
            $policies = @(
                @{ displayName = 'MFA alle gebruikers'; conditions = @{ users = @{ excludeUsers = @('bg1'); excludeGroups = @('grp') } } }
                @{ displayName = 'Block legacy'; conditions = @{ users = @{ excludeUsers = @('bg1'); excludeGroups = @() } } }
                @{ displayName = 'Admins MFA'; conditions = @{ users = @{ excludeUsers = @('x1'); excludeGroups = @() } } }
            )
            $map = Get-AlignmentCAExclusionMap -Policy $policies
            @($map['bg1']).Count | Should -Be 2
            @($map['bg2']) | Should -Be @('MFA alle gebruikers')

            $users = @{
                'bg1' = @{ userPrincipalName = 'bg1@x.onmicrosoft.com'; displayName = 'Admin 1'; accountEnabled = $true }
                'bg2' = @{ userPrincipalName = 'breakglass2@x.onmicrosoft.com'; displayName = 'Break glass 2'; accountEnabled = $true; onPremisesSyncEnabled = $true }
                'x1'  = @{ userPrincipalName = 'jan@x.nl'; displayName = 'Jan'; accountEnabled = $true }
            }
            $rows = @(Select-AlignmentBreakGlassCandidate -Policy $policies -ExclusionMap $map -UserById $users -GlobalAdminId @('bg1') | Sort-Object Account)
            $rows.Account | Should -Be @('bg1@x.onmicrosoft.com', 'breakglass2@x.onmicrosoft.com')
            ($rows | Where-Object Account -Like 'bg1*').Uitgesloten | Should -Be '2 van 3'
            ($rows | Where-Object Account -Like 'bg1*').NietUitgeslotenIn | Should -Be 'Admins MFA'
            ($rows | Where-Object Account -Like 'breakglass2*').GlobalAdmin | Should -Be 'NEE'
            ($rows | Where-Object Account -Like 'breakglass2*').Bron | Should -Be 'lokale AD'
        }
    }
}

Describe 'Select-AlignmentUserWithoutMfa' {
    It 'toont alleen actieve, gelicentieerde leden zonder MFA' {
        InModuleScope AlignmentReadiness {
            $reg = @(
                @{ id = 'a'; userPrincipalName = 'a@x.nl'; isMfaRegistered = $false; userType = 'member'; methodsRegistered = @() }
                @{ id = 'b'; userPrincipalName = 'b@x.nl'; isMfaRegistered = $true; userType = 'member' }
                @{ id = 'c'; userPrincipalName = 'c@x.nl'; isMfaRegistered = $false; userType = 'member' }
                @{ id = 'd'; userPrincipalName = 'd@x.nl'; isMfaRegistered = $false; userType = 'member' }
                @{ id = 'e'; userPrincipalName = 'e@ext.nl'; isMfaRegistered = $false; userType = 'guest' }
            )
            $users = @{
                'a' = @{ displayName = 'A'; accountEnabled = $true; assignedLicenses = @(@{ skuId = 's' }) }
                'b' = @{ displayName = 'B'; accountEnabled = $true; assignedLicenses = @(@{ skuId = 's' }) }
                'c' = @{ displayName = 'C'; accountEnabled = $true; assignedLicenses = @() }
                'd' = @{ displayName = 'D'; accountEnabled = $false; assignedLicenses = @(@{ skuId = 's' }) }
                'e' = @{ displayName = 'E'; accountEnabled = $true; assignedLicenses = @(@{ skuId = 's' }) }
            }
            $rows = @(Select-AlignmentUserWithoutMfa -Registration $reg -UserById $users)
            $rows.Gebruiker | Should -Be @('a@x.nl')
            $rows[0].Methoden | Should -Be 'geen'
        }
    }
}

Describe 'Select-AlignmentUserWithoutRecentMfa' {
    It 'toont actieve, gelicentieerde leden zonder MFA-aanmelding' {
        InModuleScope AlignmentReadiness {
            $mfa = [System.Collections.Generic.HashSet[string]]::new()
            [void] $mfa.Add('a')
            $users = @(
                @{ id = 'a'; userPrincipalName = 'a@x.nl'; displayName = 'A'; accountEnabled = $true; assignedLicenses = @(@{ skuId = 's' }) }
                @{ id = 'b'; userPrincipalName = 'b@x.nl'; displayName = 'B'; accountEnabled = $true; assignedLicenses = @(@{ skuId = 's' }); signInActivity = @{ lastSignInDateTime = '2026-12-10T08:00:00Z' } }
                @{ id = 'c'; userPrincipalName = 'c@x.nl'; displayName = 'C'; accountEnabled = $true; assignedLicenses = @() }
                @{ id = 'd'; userPrincipalName = 'd@x.nl'; displayName = 'D'; accountEnabled = $false; assignedLicenses = @(@{ skuId = 's' }) }
                @{ id = 'e'; userPrincipalName = 'e@ext.nl'; displayName = 'E'; userType = 'Guest'; accountEnabled = $true; assignedLicenses = @(@{ skuId = 's' }) }
            )
            $rows = @(Select-AlignmentUserWithoutRecentMfa -User $users -MfaUserId $mfa -RegistrationById @{ 'b' = @{ isMfaRegistered = $true } })
            $rows.Gebruiker | Should -Be @('b@x.nl')
            $rows[0].MfaGeregistreerd | Should -Be 'ja'
            $rows[0].LaatsteInteractief | Should -Match '^10-12-2026'
        }
    }
}

Describe 'Opties 30-33' {
    It 'optie <_> bestaat en vraagt een verbinding' -ForEach @(30, 31, 32, 33) {
        InModuleScope AlignmentReadiness -Parameters @{ N = $_ } {
            ($script:MenuOptions | Where-Object Number -EQ $N).RequiresConnection | Should -BeTrue
        }
    }
}

Describe 'Get-AlignmentGlobalAdminId' {
    It 'vouwt groepen uit en onderscheidt actief en eligible' {
        InModuleScope AlignmentReadiness {
            Mock Invoke-AlignmentGraph {
                switch -Regex ($Uri) {
                    'roleAssignments' {
                        @{ principalId = 'u1'; principal = @{ '@odata.type' = '#microsoft.graph.user' } }
                        @{ principalId = 'g1'; principal = @{ '@odata.type' = '#microsoft.graph.group' } }
                    }
                    'roleEligibilitySchedules' { @{ principalId = 'u3'; principal = @{ '@odata.type' = '#microsoft.graph.user' } } }
                    'groups/g1/transitiveMembers' { @{ id = 'u2' }; @{ id = 'u1' } }
                }
            }
            Get-AlignmentGlobalAdminId | Should -Be @('u1', 'u2')
            Get-AlignmentGlobalAdminId -Eligible | Should -Be @('u3')

            $row = Select-AlignmentBreakGlassCandidate -UserById @{ 'u3' = @{ userPrincipalName = 'breakglass@x.nl' } } -EligibleGlobalAdminId 'u3'
            $row.GlobalAdmin | Should -Be 'eligible (PIM)'
        }
    }
}

Describe 'Get-AlignmentMfaSignInUserId' {
    It 'gebruikt de beta-API, want authenticationRequirement bestaat niet in v1.0' {
        InModuleScope AlignmentReadiness {
            Mock Invoke-AlignmentGraph { @{ userId = 'a' } }
            (Get-AlignmentMfaSignInUserId -Days 30).Contains('a') | Should -BeTrue
            Should -Invoke Invoke-AlignmentGraph -Times 1 -Exactly -ParameterFilter { $Uri -like '/beta/auditLogs/signIns*' }
        }
    }
}
