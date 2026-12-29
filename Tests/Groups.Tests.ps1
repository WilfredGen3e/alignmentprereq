BeforeAll {
    $env:ALIGNMENTREADINESS_NOUPDATECHECK = '1'
    Import-Module (Join-Path $PSScriptRoot '../AlignmentReadiness/AlignmentReadiness.psd1') -Force
}

Describe 'Merge-AlignmentSettingValue' {
    It 'houdt alle bestaande waarden en wijzigt alleen wat gevraagd is' {
        InModuleScope AlignmentReadiness {
            $merged = @(Merge-AlignmentSettingValue -Current @(@{ name = 'AllowToAddGuests'; value = 'false' }, @{ name = 'EnableGroupCreation'; value = 'true' }) `
                    -Change @{ EnableGroupCreation = 'false'; GroupCreationAllowedGroupId = 'g1' })
            $merged.Count | Should -Be 3
            ($merged | Where-Object { $_.name -eq 'AllowToAddGuests' }).value | Should -Be 'false'
            ($merged | Where-Object { $_.name -eq 'EnableGroupCreation' }).value | Should -Be 'false'
            ($merged | Where-Object { $_.name -eq 'GroupCreationAllowedGroupId' }).value | Should -Be 'g1'
        }
    }
}

Describe 'Select-AlignmentGroupCreator' {
    It 'telt alleen geslaagde Microsoft 365-groepen die door een gebruiker zijn gemaakt' {
        InModuleScope AlignmentReadiness {
            $m365 = @(@{ groupType = 'unifiedGroups' })
            $rows = @(Select-AlignmentGroupCreator -Audit @(
                    @{ result = 'success'; activityDateTime = '2026-12-01T08:00:00Z'; initiatedBy = @{ user = @{ id = 'a' } }; targetResources = $m365 }
                    @{ result = 'success'; activityDateTime = '2026-12-02T08:00:00Z'; initiatedBy = @{ user = @{ id = 'b' } }; targetResources = $m365 }
                    @{ result = 'success'; activityDateTime = '2026-12-03T08:00:00Z'; initiatedBy = @{ user = @{ id = 'b' } }; targetResources = @(@{ modifiedProperties = @(@{ displayName = 'GroupType'; newValue = '["Unified"]' }) }) }
                    @{ result = 'failure'; activityDateTime = '2026-12-04T08:00:00Z'; initiatedBy = @{ user = @{ id = 'c' } }; targetResources = $m365 }
                    @{ result = 'success'; activityDateTime = '2026-12-04T08:00:00Z'; initiatedBy = @{ user = @{ id = 'd' } }; targetResources = @(@{ groupType = 'azureAD' }) }
                    @{ result = 'success'; activityDateTime = '2026-12-04T08:00:00Z'; initiatedBy = @{ app = @{ displayName = 'x' } }; targetResources = $m365 }))
            $rows.Id | Should -Be @('b', 'a')
            $rows[0].Aantal | Should -Be 2
        }
    }
}

Describe 'Set-AlignmentTeamsCreator' {
    BeforeEach {
        InModuleScope AlignmentReadiness {
            $script:TestDir = Join-Path ([IO.Path]::GetTempPath()) ("ar-grp-" + [guid]::NewGuid().Guid)
            New-Item -ItemType Directory -Path $script:TestDir | Out-Null
            $script:Session = [pscustomobject]@{ TenantId = 't1'; Domain = 'contoso.nl'; Config = [pscustomobject]@{ ActionsEnabled = $false } }
            $script:Calls = [System.Collections.Generic.List[object]]::new()
            $script:Setting = @{ id = 's1'; templateId = '62375ab9-6b52-47ed-826b-58e47e0e304b'; values = @(@{ name = 'AllowToAddGuests'; value = 'false' }, @{ name = 'EnableGroupCreation'; value = 'true' }) }
            $script:Group = $null
            $script:Members = @()
            $script:AddFails = $false
            $script:Answers = @{ Naam = ''; Anderen = 'jan@x.nl'; Wat = '' }

            Mock Get-AlignmentDataPath { $script:TestDir }
            Mock Write-Host { }
            Mock Start-Sleep { }
            Mock Connect-AlignmentDelegated { }
            Mock Connect-AlignmentTenant { }
            Mock Read-AlignmentConfirmation { $true }
            Mock Read-Host {
                if ($Prompt -like 'Naam*') { $script:Answers.Naam } elseif ($Prompt -like 'Anderen*') { $script:Answers.Anderen } else { $script:Answers.Wat }
            }
            Mock Invoke-AlignmentGraph {
                if ($Method -and $Method -ne 'GET') {
                    if ($script:AddFails -and $Uri -like '*members*') { throw 'mislukt' }
                    $script:Calls.Add([pscustomobject]@{ Method = $Method; Uri = $Uri; Body = $Body })
                    if ($Uri -eq '/v1.0/groups') { return @{ id = 'nieuw' } }
                    return
                }
                switch -Regex ($Uri) {
                    'groupSettingTemplates' { @{ values = @(@{ name = 'AllowToAddGuests'; defaultValue = 'true' }, @{ name = 'EnableGroupCreation'; defaultValue = 'true' }) }; break }
                    'groupSettings' { $script:Setting; break }
                    'directoryAudits' { break }
                    '/groups\?' { $script:Group; break }
                    '/members\?' { $script:Members; break }
                    '/groups/' { @{ id = 'oud'; displayName = 'Oude groep' }; break }
                    '/users/gast' { @{ id = 'gast'; displayName = 'Gast'; userPrincipalName = 'gast@x.nl'; accountEnabled = $true; userType = 'Guest' }; break }
                    '/users/' { @{ id = 'jan'; displayName = 'Jan'; userPrincipalName = 'jan@x.nl'; accountEnabled = $true; userType = 'Member' }; break }
                }
            }
        }
    }
    AfterEach {
        InModuleScope AlignmentReadiness {
            Remove-Item $script:TestDir -Recurse -Force -ErrorAction SilentlyContinue
            $script:Session = $null
        }
    }

    It 'maakt standaard sg-Teams-Creators aan, voegt leden toe en beperkt daarna pas, met behoud van andere instellingen' {
        InModuleScope AlignmentReadiness {
            Set-AlignmentTeamsCreator -Confirm:$false
            $script:Calls.Method | Should -Be @('POST', 'POST', 'PATCH')
            $script:Calls[0].Body.displayName | Should -Be 'sg-Teams-Creators'
            $script:Calls[0].Body.securityEnabled | Should -BeTrue
            $script:Calls[1].Uri | Should -Be '/v1.0/groups/nieuw/members/$ref'
            $values = @{}; $script:Calls[2].Body.values | ForEach-Object { $values[$_.name] = $_.value }
            $values['EnableGroupCreation'] | Should -Be 'false'
            $values['GroupCreationAllowedGroupId'] | Should -Be 'nieuw'
            $values['AllowToAddGuests'] | Should -Be 'false'
            @(Get-ChildItem $script:TestDir -Recurse -Filter 'groepsinstellingen.json').Count | Should -Be 1
            Should -Invoke Connect-AlignmentTenant -Times 1 -Exactly
        }
    }

    It 'gebruikt een opgegeven naam' {
        InModuleScope AlignmentReadiness {
            $script:Answers.Naam = 'Eigen naam'
            Set-AlignmentTeamsCreator -Confirm:$false
            $script:Calls[0].Body.displayName | Should -Be 'Eigen naam'
        }
    }

    It 'gebruikt een bestaande groep en maakt de instelling aan als die nog niet bestaat' {
        InModuleScope AlignmentReadiness {
            $script:Setting = $null
            $script:Group = @{ id = 'g9'; displayName = 'sg-Teams-Creators'; securityEnabled = $true; groupTypes = @() }
            $script:Members = @(@{ id = 'piet' })
            $script:Answers.Anderen = ''
            Set-AlignmentTeamsCreator -Confirm:$false
            $script:Calls.Count | Should -Be 1
            $script:Calls[0].Method | Should -Be 'POST'
            $script:Calls[0].Uri | Should -Be '/v1.0/groupSettings'
            @($script:Calls[0].Body.values).Count | Should -Be 3
        }
    }

    It 'weigert een lege groep, ook als er alleen een gast is opgegeven' {
        InModuleScope AlignmentReadiness {
            foreach ($who in '', 'gast@x.nl') {
                $script:Answers.Anderen = $who
                Set-AlignmentTeamsCreator -Confirm:$false
            }
            $script:Calls.Count | Should -Be 0
            Should -Invoke Connect-AlignmentDelegated -Times 0 -Exactly
        }
    }

    It 'beperkt niets als geen enkel lid toegevoegd kon worden, en herstelt de verbinding' {
        InModuleScope AlignmentReadiness {
            $script:AddFails = $true
            { Set-AlignmentTeamsCreator -Confirm:$false } | Should -Throw '*niet beperkt*'
            @($script:Calls | Where-Object Uri -Like '*groupSettings*').Count | Should -Be 0
            Should -Invoke Connect-AlignmentTenant -Times 1 -Exactly
        }
    }

    It 'doet niets zonder bevestiging of als de back-up mislukt' {
        InModuleScope AlignmentReadiness {
            Mock Read-AlignmentConfirmation { $false }
            Set-AlignmentTeamsCreator -Confirm:$false
            Mock Read-AlignmentConfirmation { $true }
            Mock Get-AlignmentBackupPath { Join-Path $script:TestDir 'bestaat-niet' }
            { Set-AlignmentTeamsCreator -Confirm:$false } | Should -Throw
            $script:Calls.Count | Should -Be 0
        }
    }

    It 'heft een bestaande beperking op' {
        InModuleScope AlignmentReadiness {
            $script:Setting.values = @(@{ name = 'EnableGroupCreation'; value = 'false' }, @{ name = 'GroupCreationAllowedGroupId'; value = 'oud' }, @{ name = 'AllowToAddGuests'; value = 'false' })
            $script:Answers.Wat = '2'
            Set-AlignmentTeamsCreator -Confirm:$false
            $script:Calls.Method | Should -Be @('PATCH')
            $values = @{}; $script:Calls[0].Body.values | ForEach-Object { $values[$_.name] = $_.value }
            $values['EnableGroupCreation'] | Should -Be 'true'
            $values['GroupCreationAllowedGroupId'] | Should -Be ''
            $values['AllowToAddGuests'] | Should -Be 'false'
        }
    }

    It 'weigert een distributielijst en een naam die niet uniek is' {
        InModuleScope AlignmentReadiness {
            $script:Group = @{ id = 'd'; securityEnabled = $false; groupTypes = @() }
            { Set-AlignmentTeamsCreator -Confirm:$false } | Should -Throw '*distributielijst*'
            $script:Group = @(@{ id = '1'; securityEnabled = $true }, @{ id = '2'; securityEnabled = $true })
            { Set-AlignmentTeamsCreator -Confirm:$false } | Should -Throw '*2 groepen*'
        }
    }
}
