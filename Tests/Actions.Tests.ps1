BeforeAll {
    $env:ALIGNMENTREADINESS_NOUPDATECHECK = '1'
    Import-Module (Join-Path $PSScriptRoot '../AlignmentReadiness/AlignmentReadiness.psd1') -Force
}

Describe 'Remove-AlignmentDisabledCAPolicy' {
    BeforeEach {
        InModuleScope AlignmentReadiness {
            $script:TestDir = Join-Path ([IO.Path]::GetTempPath()) ("ar-act-" + [guid]::NewGuid().Guid)
            New-Item -ItemType Directory -Path $script:TestDir | Out-Null
            $script:Session = [pscustomobject]@{ TenantId = 't1'; Domain = 'contoso.nl'; Config = [pscustomobject]@{ ActionsEnabled = $true } }
            $script:Deleted = [System.Collections.Generic.List[string]]::new()

            Mock Get-AlignmentDataPath { $script:TestDir }
            Mock Write-Host { }
            Mock Invoke-AlignmentGraph {
                if ($Method -eq 'DELETE') { $script:Deleted.Add(($Uri -split '/')[-1]); return }
                if ($Uri -match '/policies/(?<id>[^/?]+)$') { return @{ id = $Matches['id']; displayName = "policy $($Matches['id'])"; state = 'disabled' } }
                @(
                    @{ id = 'p1'; displayName = 'Oud 1'; state = 'disabled' }
                    @{ id = 'p2'; displayName = 'Aan'; state = 'enabled' }
                    @{ id = 'p3'; displayName = 'Microsoft-managed: Block legacy authentication'; state = 'disabled' }
                    @{ id = 'p4'; displayName = 'Oud 2'; state = 'disabled' }
                    @{ id = 'p5'; displayName = 'Test'; state = 'enabledForReportingButNotEnforced' }
                )
            }
        }
    }
    AfterEach {
        InModuleScope AlignmentReadiness {
            Remove-Item $script:TestDir -Recurse -Force -ErrorAction SilentlyContinue
            $script:Session = $null
        }
    }

    It 'biedt alleen eigen uitgeschakelde policies aan en verwijdert alleen de gekozen, met back-up' {
        InModuleScope AlignmentReadiness {
            Mock Select-AlignmentItem { $script:Offered = $Items; @($Items | Where-Object Naam -EQ 'Oud 2') }
            Mock Read-AlignmentConfirmation { $true }

            Remove-AlignmentDisabledCAPolicy -Confirm:$false

            @($script:Offered.Naam) | Should -Be @('Oud 1', 'Oud 2')
            @($script:Deleted) | Should -Be @('p4')
            @(Get-ChildItem $script:TestDir -Recurse -Filter '*.json').Count | Should -Be 1
        }
    }

    It 'verwijdert niets zonder bevestiging' {
        InModuleScope AlignmentReadiness {
            Mock Select-AlignmentItem { $Items }
            Mock Read-AlignmentConfirmation { $false }

            Remove-AlignmentDisabledCAPolicy -Confirm:$false
            $script:Deleted.Count | Should -Be 0
        }
    }

    It 'maakt aparte back-ups voor policies met dezelfde naam' {
        InModuleScope AlignmentReadiness {
            Mock Select-AlignmentItem { $Items | ForEach-Object { $_.Naam = 'Zelfde naam'; $_ } }
            Mock Read-AlignmentConfirmation { $true }

            Remove-AlignmentDisabledCAPolicy -Confirm:$false
            $files = @(Get-ChildItem $script:TestDir -Recurse -Filter '*.json')
            @($files | ForEach-Object { (Get-Content $_.FullName -Raw | ConvertFrom-Json).id } | Sort-Object) | Should -Be @('p1', 'p4')
            $script:Deleted.Count | Should -Be 2
        }
    }

    It 'verwijdert niet als de back-up mislukt' {
        InModuleScope AlignmentReadiness {
            Mock Select-AlignmentItem { $Items }
            Mock Read-AlignmentConfirmation { $true }
            Mock Get-AlignmentBackupPath { Join-Path $script:TestDir 'bestaat-niet' }

            Remove-AlignmentDisabledCAPolicy -Confirm:$false
            $script:Deleted.Count | Should -Be 0
        }
    }

    It 'weigert als de app alleen mag lezen' {
        InModuleScope AlignmentReadiness {
            $script:Session.Config.ActionsEnabled = $false
            { Remove-AlignmentDisabledCAPolicy -Confirm:$false } | Should -Throw '*alleen lezen*'
            Should -Invoke Invoke-AlignmentGraph -Times 0
        }
    }
}

Describe 'Disable-AlignmentUnusedSharedMailbox' {
    BeforeEach {
        InModuleScope AlignmentReadiness {
            $script:TestDir = Join-Path ([IO.Path]::GetTempPath()) ("ar-smb-" + [guid]::NewGuid().Guid)
            New-Item -ItemType Directory -Path $script:TestDir | Out-Null
            $script:Session = [pscustomobject]@{ TenantId = 't1'; Domain = 'contoso.nl'; Config = [pscustomobject]@{ ActionsEnabled = $true; ExchangeEnabled = $true } }
            $script:Patched = [System.Collections.Generic.List[string]]::new()
            $script:Scopes = @('User.EnableDisableAccount.All')
            $script:Data = [pscustomobject]@{
                SignInKnown = $true
                Mailbox     = @(foreach ($n in 'a', 'b', 'c', 'd', 'e', 'f') { [pscustomobject]@{ DisplayName = "Box $n"; ExternalDirectoryObjectId = $n } })
                UserById    = @{
                    'a' = @{ id = 'a'; userPrincipalName = 'a@x.nl'; accountEnabled = $true }
                    'b' = @{ id = 'b'; userPrincipalName = 'b@x.nl'; accountEnabled = $true; signInActivity = @{ lastSignInDateTime = '2021-01-01T08:00:00Z' } }
                    'c' = @{ id = 'c'; userPrincipalName = 'c@x.nl'; accountEnabled = $true; signInActivity = @{ lastNonInteractiveSignInDateTime = '2021-01-01T08:00:00Z' } }
                    'd' = @{ id = 'd'; userPrincipalName = 'd@x.nl'; accountEnabled = $false }
                    'e' = @{ id = 'e'; userPrincipalName = 'e@x.nl'; accountEnabled = $true; onPremisesSyncEnabled = $true }
                    'f' = @{ id = 'f'; userPrincipalName = 'f@x.nl'; accountEnabled = $true; signInActivity = @{} }
                }
            }
            if (-not (Get-Command Get-MgContext -ErrorAction SilentlyContinue)) { function global:Get-MgContext { } }
            Mock Get-MgContext { [pscustomobject]@{ Scopes = $script:Scopes } }
            Mock Get-AlignmentDataPath { $script:TestDir }
            Mock Assert-AlignmentExchange { }
            Mock Get-AlignmentSharedMailboxData { $script:Data }
            Mock Write-Host { }
            Mock Invoke-AlignmentGraph {
                if ($Method -ne 'PATCH' -or $Body.accountEnabled -ne $false) { throw 'onverwachte aanroep' }
                $script:Patched.Add(($Uri -split '/')[-1])
            }
        }
    }
    AfterEach {
        InModuleScope AlignmentReadiness {
            Remove-Item $script:TestDir -Recurse -Force -ErrorAction SilentlyContinue
            $script:Session = $null
        }
    }

    It 'schakelt met a alles uit waarop nooit is aangemeld, met een bevestiging en een lijst op schijf' {
        InModuleScope AlignmentReadiness {
            Mock Read-Host { 'a' }
            Mock Read-AlignmentConfirmation { $true }

            Disable-AlignmentUnusedSharedMailbox -Confirm:$false
            @($script:Patched) | Should -Be @('a', 'f')
            Should -Invoke Read-AlignmentConfirmation -Times 1 -Exactly
            $file = Get-ChildItem $script:TestDir -Recurse -Filter 'uit-te-schakelen-accounts.json'
            @(Get-Content $file.FullName -Raw | ConvertFrom-Json).UPN | Should -Be @('a@x.nl', 'f@x.nl')
        }
    }

    It 'schakelt niets uit als de lijst niet op te slaan is' {
        InModuleScope AlignmentReadiness {
            Mock Read-Host { 'a' }
            Mock Read-AlignmentConfirmation { $true }
            Mock Get-AlignmentBackupPath { Join-Path $script:TestDir 'bestaat-niet' }
            { Disable-AlignmentUnusedSharedMailbox -Confirm:$false } | Should -Throw
            $script:Patched.Count | Should -Be 0
        }
    }

    It 'schakelt alleen de gekozen nummers uit' {
        InModuleScope AlignmentReadiness {
            Mock Read-Host { '2' }
            Mock Read-AlignmentConfirmation { $true }
            Disable-AlignmentUnusedSharedMailbox -Confirm:$false
            @($script:Patched) | Should -Be @('f')
        }
    }

    It 'doet niets zonder bevestiging' {
        InModuleScope AlignmentReadiness {
            Mock Read-Host { 'a' }
            Mock Read-AlignmentConfirmation { $false }
            Disable-AlignmentUnusedSharedMailbox -Confirm:$false
            $script:Patched.Count | Should -Be 0
        }
    }

    It 'weigert zonder betrouwbare aanmeldgegevens' {
        InModuleScope AlignmentReadiness {
            $script:Data.SignInKnown = $false
            { Disable-AlignmentUnusedSharedMailbox -Confirm:$false } | Should -Throw '*niet vast te stellen*'

            $script:Data.SignInKnown = $true
            $script:Data.UserById['b'].Remove('signInActivity')
            { Disable-AlignmentUnusedSharedMailbox -Confirm:$false } | Should -Throw '*niet vast te stellen*'
            $script:Patched.Count | Should -Be 0
        }
    }

    It 'legt uit dat een oudere app het recht mist' {
        InModuleScope AlignmentReadiness {
            $script:Scopes = @('Policy.ReadWrite.ConditionalAccess')
            { Disable-AlignmentUnusedSharedMailbox -Confirm:$false } | Should -Throw '*mist het recht User.EnableDisableAccount.All*'
        }
    }
}

Describe 'Remove-AlignmentStaleGuest' {
    BeforeEach {
        InModuleScope AlignmentReadiness {
            $script:TestDir = Join-Path ([IO.Path]::GetTempPath()) ("ar-gst-" + [guid]::NewGuid().Guid)
            New-Item -ItemType Directory -Path $script:TestDir | Out-Null
            $script:Session = [pscustomobject]@{ TenantId = 't1'; Domain = 'contoso.nl'; Config = [pscustomobject]@{ ActionsEnabled = $true } }
            $script:Changes = [System.Collections.Generic.List[string]]::new()
            $script:Activity = @{ lastSignInDateTime = '2020-05-01T08:00:00Z' }
            $script:Answers = [System.Collections.Generic.Queue[string]]::new()
            if (-not (Get-Command Get-MgContext -ErrorAction SilentlyContinue)) { function global:Get-MgContext { } }
            Mock Get-MgContext { [pscustomobject]@{ Scopes = @('User.EnableDisableAccount.All', 'User.DeleteRestore.All') } }
            Mock Get-AlignmentDataPath { $script:TestDir }
            Mock Write-Host { }
            Mock Read-Host { $script:Answers.Dequeue() }
            Mock Read-AlignmentConfirmation { $true }
            Mock Invoke-AlignmentGraph {
                if ($Method -ne 'GET' -and $Method) { $script:Changes.Add("$Method $(($Uri -split '/')[-1])"); return }
                switch -Regex ($Uri) {
                    "userType eq 'Guest'" {
                        @{ id = 'g1'; displayName = 'A'; mail = 'a@ext.nl'; accountEnabled = $true; createdDateTime = '2020-01-01T08:00:00Z' }
                        @{ id = 'g2'; displayName = 'B'; mail = 'b@ext.nl'; accountEnabled = $true; createdDateTime = '2020-01-01T08:00:00Z' }
                        @{ id = 'g3'; displayName = 'C'; mail = 'c@ext.nl'; accountEnabled = $true; createdDateTime = '2020-01-01T08:00:00Z'; signInActivity = $script:Activity }
                        @{ id = 'g4'; displayName = 'D'; mail = 'd@ext.nl'; accountEnabled = $false; createdDateTime = '2020-01-01T08:00:00Z' }
                    }
                    'signInActivity/last' { @{ value = @() } }
                    'g1/memberOf' { @{ '@odata.type' = '#microsoft.graph.group'; id = 'x'; displayName = 'Team X'; mailEnabled = $true } }
                    'g2/memberOf' { @{ '@odata.type' = '#microsoft.graph.directoryRole'; id = 'r' } }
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

    It 'verwijdert alles behalve gasten met een adminrol, en bewaart de groepen' {
        InModuleScope AlignmentReadiness {
            'a', '1' | ForEach-Object { $script:Answers.Enqueue($_) }
            Remove-AlignmentStaleGuest -Confirm:$false
            @($script:Changes) | Should -Be @('DELETE g1', 'DELETE g4', 'DELETE g3')
            $json = Get-Content (Get-ChildItem $script:TestDir -Recurse -Filter 'gasten-verwijderen.json').FullName -Raw | ConvertFrom-Json
            $json[0].Lidmaatschappen[0].Naam | Should -Be 'Team X'
        }
    }

    It 'schakelt alleen gekozen, actieve gasten uit' {
        InModuleScope AlignmentReadiness {
            '1,2', '2' | ForEach-Object { $script:Answers.Enqueue($_) }
            Remove-AlignmentStaleGuest -Confirm:$false
            @($script:Changes) | Should -Be @('PATCH g1')
        }
    }

    It 'doet niets zonder keuze, zonder bevestiging of als de lijst niet te bewaren is' {
        InModuleScope AlignmentReadiness {
            'a', '' | ForEach-Object { $script:Answers.Enqueue($_) }
            Remove-AlignmentStaleGuest -Confirm:$false

            Mock Read-AlignmentConfirmation { $false }
            'a', '1' | ForEach-Object { $script:Answers.Enqueue($_) }
            Remove-AlignmentStaleGuest -Confirm:$false

            Mock Read-AlignmentConfirmation { $true }
            Mock Get-AlignmentBackupPath { Join-Path $script:TestDir 'bestaat-niet' }
            'a', '1' | ForEach-Object { $script:Answers.Enqueue($_) }
            { Remove-AlignmentStaleGuest -Confirm:$false } | Should -Throw
            $script:Changes.Count | Should -Be 0
        }
    }

    It 'weigert als de tenant geen aanmeldgegevens geeft' {
        InModuleScope AlignmentReadiness {
            $script:Activity = $null
            { Remove-AlignmentStaleGuest -Confirm:$false } | Should -Throw '*geen aanmeldgegevens*'
            $script:Changes.Count | Should -Be 0
        }
    }
}
