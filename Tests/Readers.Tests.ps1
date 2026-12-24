BeforeAll {
    $env:ALIGNMENTREADINESS_NOUPDATECHECK = '1'
    Import-Module (Join-Path $PSScriptRoot '../AlignmentReadiness/AlignmentReadiness.psd1') -Force
}

Describe 'ConvertTo-AlignmentCAState' {
    It '<In> wordt <Out>' -ForEach @(
        @{ In = 'enabled'; Out = 'aan' }
        @{ In = 'disabled'; Out = 'uit' }
        @{ In = 'enabledForReportingButNotEnforced'; Out = 'report-only' }
    ) {
        InModuleScope AlignmentReadiness -Parameters $_ { ConvertTo-AlignmentCAState $In | Should -Be $Out }
    }
}

Describe 'Test-AlignmentMicrosoftManagedPolicy' {
    It '<Name> = <Expected>' -ForEach @(
        @{ Name = 'Microsoft-managed: Multifactor authentication for admins accessing Microsoft Admin Portals'; Expected = $true }
        @{ Name = 'CA001 - Require MFA for admins'; Expected = $false }
    ) {
        InModuleScope AlignmentReadiness -Parameters $_ {
            Test-AlignmentMicrosoftManagedPolicy @{ displayName = $Name } | Should -Be $Expected
        }
    }
}

Describe 'Get-AlignmentDomainStatus' {
    It '<Address> = <Expected>' -ForEach @(
        @{ Address = 'jan@contoso.nl'; Expected = 'eigen domein' }
        @{ Address = 'jan@CONTOSO.NL'; Expected = 'eigen domein' }
        @{ Address = 'jan@gmail.com'; Expected = 'EXTERN' }
        @{ Address = ''; Expected = '' }
    ) {
        InModuleScope AlignmentReadiness -Parameters $_ {
            Get-AlignmentDomainStatus -Address $Address -AcceptedDomain @('contoso.nl', 'contoso.onmicrosoft.com') | Should -Be $Expected
        }
    }
}

Describe 'Select-AlignmentSharedMailboxFinding' {
    BeforeAll {
        $script:Now = [datetime] '2026-12-18T12:00:00'
        $script:Mailboxes = @(
            [pscustomobject]@{ DisplayName = 'Info'; ExternalDirectoryObjectId = 'u-nooit'; RecipientTypeDetails = 'SharedMailbox' }
            [pscustomobject]@{ DisplayName = 'Sales'; ExternalDirectoryObjectId = 'u-recent' }
            [pscustomobject]@{ DisplayName = 'Oud'; ExternalDirectoryObjectId = 'u-oud' }
            [pscustomobject]@{ DisplayName = 'Uit'; ExternalDirectoryObjectId = 'u-uit' }
            [pscustomobject]@{ DisplayName = 'Alleen niet-interactief recent'; ExternalDirectoryObjectId = 'u-ni' }
        )
        $script:Users = @{
            'u-nooit'  = @{ userPrincipalName = 'info@x.nl'; accountEnabled = $true; assignedLicenses = @(); signInActivity = @{} }
            'u-recent' = @{ userPrincipalName = 'sales@x.nl'; accountEnabled = $true; assignedLicenses = @(); signInActivity = @{ lastSignInDateTime = '2026-12-10T08:00:00Z' } }
            'u-oud'    = @{ userPrincipalName = 'oud@x.nl'; accountEnabled = $true; assignedLicenses = @(@{ skuId = 'a' }); signInActivity = @{ lastSignInDateTime = '2026-09-01T08:00:00Z' } }
            'u-uit'    = @{ userPrincipalName = 'uit@x.nl'; accountEnabled = $false; assignedLicenses = @(); signInActivity = @{} }
            'u-ni'     = @{ userPrincipalName = 'ni@x.nl'; accountEnabled = $true; assignedLicenses = @(); signInActivity = @{ lastSignInDateTime = '2026-01-01T08:00:00Z'; lastNonInteractiveSignInDateTime = '2026-12-17T08:00:00Z' } }
        }
    }

    It 'toont alleen accounts die aan staan en niet recent of nooit zijn aangemeld' {
        InModuleScope AlignmentReadiness -Parameters @{ M = $script:Mailboxes; U = $script:Users; N = $script:Now } {
            $rows = @(Select-AlignmentSharedMailboxFinding -Mailbox $M -UserById $U -Days 30 -SignInKnown -Now $N)
            $rows.Naam | Should -Be @('Info', 'Oud')
            ($rows | Where-Object Naam -EQ 'Info').LaatsteInteractief | Should -Be 'nooit'
            ($rows | Where-Object Naam -EQ 'Info').MailboxType | Should -Be 'SharedMailbox'
            ($rows | Where-Object Naam -EQ 'Oud').Licentie | Should -Be 'ja'
        }
    }

    It 'toont zonder aanmeldgegevens alle accounts die aan staan' {
        InModuleScope AlignmentReadiness -Parameters @{ M = $script:Mailboxes; U = $script:Users; N = $script:Now } {
            $rows = @(Select-AlignmentSharedMailboxFinding -Mailbox $M -UserById $U -Days 30 -Now $N)
            $rows.Count | Should -Be 4
            $rows[0].LaatsteInteractief | Should -Be 'onbekend'
        }
    }
}

Describe 'Group-AlignmentLegacySignIn' {
    It 'groepeert per account, protocol en type' {
        InModuleScope AlignmentReadiness {
            $s = @(
                @{ userPrincipalName = 'scan@x.nl'; clientAppUsed = 'Authenticated SMTP'; eventType = 'niet-interactief'; createdDateTime = '2026-12-01T10:00:00Z'; ipAddress = '1.1.1.1'; appDisplayName = 'x' }
                @{ userPrincipalName = 'scan@x.nl'; clientAppUsed = 'Authenticated SMTP'; eventType = 'niet-interactief'; createdDateTime = '2026-12-02T10:00:00Z'; ipAddress = '1.1.1.2'; appDisplayName = 'x' }
                @{ userPrincipalName = 'scan@x.nl'; clientAppUsed = 'Authenticated SMTP'; eventType = 'interactief'; createdDateTime = '2026-12-03T10:00:00Z'; ipAddress = '1.1.1.3'; appDisplayName = 'x' }
                @{ userPrincipalName = 'a@x.nl'; clientAppUsed = 'IMAP4'; eventType = 'interactief'; createdDateTime = '2026-12-04T10:00:00Z'; ipAddress = '2.2.2.2'; appDisplayName = 'y' }
            )
            $rows = @(Group-AlignmentLegacySignIn -SignIn $s)
            $rows.Count | Should -Be 3
            $ni = $rows | Where-Object { $_.Account -eq 'scan@x.nl' -and $_.Type -eq 'niet-interactief' }
            $ni.Aantal | Should -Be 2
            $ni.LaatsteIP | Should -Be '1.1.1.2'
            $rows[0].Account | Should -Be 'a@x.nl'
        }
    }

    It 'geeft niets bij geen aanmeldingen' {
        InModuleScope AlignmentReadiness {
            @(Group-AlignmentLegacySignIn -SignIn @()).Count | Should -Be 0
        }
    }
}

Describe 'Select-AlignmentVoiceFinding' {
    It 'toont alleen gebruikers met voice/SMS en geen app, OTP of sleutel' {
        InModuleScope AlignmentReadiness {
            $reg = @(
                @{ userPrincipalName = 'app@x.nl'; methodsRegistered = @('microsoftAuthenticatorPush', 'mobilePhone'); isAdmin = $false }
                @{ userPrincipalName = 'whfb@x.nl'; methodsRegistered = @('windowsHelloForBusiness', 'mobilePhone'); isAdmin = $true }
                @{ userPrincipalName = 'alleenmobiel@x.nl'; methodsRegistered = @('mobilePhone'); isAdmin = $false }
                @{ userPrincipalName = 'kantoor@x.nl'; methodsRegistered = @('officePhone'); isAdmin = $false }
                @{ userPrincipalName = 'fido@x.nl'; methodsRegistered = @('fido2', 'mobilePhone'); isAdmin = $false }
                @{ userPrincipalName = 'geenmfa@x.nl'; methodsRegistered = @(); isAdmin = $false }
            )
            $rows = @(Select-AlignmentVoiceFinding -Registration $reg)
            $rows.Gebruiker | Should -Be @('whfb@x.nl', 'alleenmobiel@x.nl', 'kantoor@x.nl')
            ($rows | Where-Object Gebruiker -EQ 'whfb@x.nl').Admin | Should -Be 'ja'
        }
    }

    It 'voegt laatste aanmeldingen toe als die er zijn' {
        InModuleScope AlignmentReadiness {
            $reg = @(@{ id = 'u1'; userPrincipalName = 'kantoor@x.nl'; methodsRegistered = @('officePhone') })
            $si = @{ 'u1' = @{ lastSignInDateTime = '2026-12-01T10:00:00Z'; lastNonInteractiveSignInDateTime = $null } }
            $row = Select-AlignmentVoiceFinding -Registration $reg -SignInById $si
            $row.LaatsteInteractief | Should -Match '^01-12-2026'
            $row.LaatsteNietInteractief | Should -Be 'nooit'
        }
    }
}

Describe 'Select-AlignmentInactiveGuest' {
    It 'toont gasten die lang niet of nooit zijn aangemeld' {
        InModuleScope AlignmentReadiness {
            $now = [datetime] '2026-12-18T12:00:00'
            $g = @(
                @{ displayName = 'Nooit'; mail = 'n@ext.nl'; accountEnabled = $true; externalUserState = 'PendingAcceptance'; createdDateTime = '2026-01-01T00:00:00Z'; signInActivity = $null }
                @{ displayName = 'Actief'; mail = 'a@ext.nl'; accountEnabled = $true; externalUserState = 'Accepted'; createdDateTime = '2025-01-01T00:00:00Z'; signInActivity = @{ lastSignInDateTime = '2026-12-01T00:00:00Z' } }
                @{ displayName = 'NietInteractiefActief'; mail = 'b@ext.nl'; accountEnabled = $true; externalUserState = 'Accepted'; createdDateTime = '2025-01-01T00:00:00Z'; signInActivity = @{ lastSignInDateTime = '2025-01-01T00:00:00Z'; lastNonInteractiveSignInDateTime = '2026-12-10T00:00:00Z' } }
                @{ displayName = 'Oud'; mail = 'o@ext.nl'; accountEnabled = $false; externalUserState = 'Accepted'; createdDateTime = '2024-01-01T00:00:00Z'; signInActivity = @{ lastSignInDateTime = '2026-06-01T00:00:00Z' } }
            )
            $rows = @(Select-AlignmentInactiveGuest -Guest $g -Days 90 -Now $now)
            @($rows.Naam | Sort-Object) | Should -Be @('Nooit', 'Oud')
            ($rows | Where-Object Naam -EQ 'Nooit').Uitnodiging | Should -Be 'niet geaccepteerd'
            ($rows | Where-Object Naam -EQ 'Oud').AccountAan | Should -Be 'nee'
        }
    }
}

Describe 'Select-AlignmentAdmin' {
    It 'geeft per admin rollen, licenties en bron' {
        InModuleScope AlignmentReadiness {
            $assign = @(
                @{ principalId = 'u1'; roleDefinitionId = 'ga'; kind = 'actief' }
                @{ principalId = 'u1'; roleDefinitionId = 'ea'; kind = 'eligible' }
                @{ principalId = 'u2'; roleDefinitionId = 'ga'; kind = 'actief' }
                @{ principalId = 'g1'; roleDefinitionId = 'ga'; kind = 'actief' }
            )
            $roles = @{ 'ga' = 'Global Administrator'; 'ea' = 'Exchange Administrator' }
            $users = @{
                'u1' = @{ userPrincipalName = 'jan@x.nl'; displayName = 'Jan'; accountEnabled = $true; assignedLicenses = @(@{ skuId = 's1' }); onPremisesSyncEnabled = $true; signInActivity = @{ lastSignInDateTime = '2026-12-01T10:00:00Z' } }
                'u2' = @{ userPrincipalName = 'admin@x.nl'; displayName = 'Admin'; accountEnabled = $true; assignedLicenses = @(); onPremisesSyncEnabled = $null }
            }
            $rows = @(Select-AlignmentAdmin -Assignment $assign -RoleName $roles -UserById $users -SkuName @{ 's1' = 'SPE_E3' })
            $rows.Count | Should -Be 2
            $jan = $rows | Where-Object Gebruiker -EQ 'jan@x.nl'
            $jan.Rollen | Should -Be 'Exchange Administrator (eligible), Global Administrator'
            $jan.Licenties | Should -Be 'SPE_E3'
            $jan.Bron | Should -Be 'lokale AD'
            $jan.LaatsteInteractief | Should -Match '^01-12-2026'
            $jan.LaatsteNietInteractief | Should -Be 'nooit'
            ($rows | Where-Object Gebruiker -EQ 'admin@x.nl').Bron | Should -Be 'cloud'
            ($rows | Where-Object Gebruiker -EQ 'admin@x.nl').Licenties | Should -BeNullOrEmpty
        }
    }
}

Describe 'Compare-AlignmentPolicySetting' {
    It 'geeft alleen afwijkende instellingen' {
        InModuleScope AlignmentReadiness {
            $default = [pscustomobject]@{ Name = 'Office365 AntiPhish Default'; PhishThresholdLevel = 1; EnableSpoofIntelligence = $true; ExcludedDomains = @() }
            $custom = [pscustomobject]@{ Name = 'Directie'; PhishThresholdLevel = 3; EnableSpoofIntelligence = $true; ExcludedDomains = @('partner.nl') }
            $diff = @(Compare-AlignmentPolicySetting -Reference $default -Policy $custom -Setting 'PhishThresholdLevel', 'EnableSpoofIntelligence', 'ExcludedDomains')
            $diff.Instelling | Should -Be @('PhishThresholdLevel', 'ExcludedDomains')
            ($diff | Where-Object Instelling -EQ 'ExcludedDomains').DezePolicy | Should -Be 'partner.nl'
            ($diff | Where-Object Instelling -EQ 'ExcludedDomains').Standaard | Should -Be '-'
        }
    }
}

Describe 'Get-AlignmentPolicyScope' {
    It 'beschrijft standaard, regel en uitgeschakelde regel' {
        InModuleScope AlignmentReadiness {
            Get-AlignmentPolicyScope -Policy @{ IsDefault = $true } -Rule $null | Should -BeLike 'iedereen*'
            Get-AlignmentPolicyScope -Policy @{ IsDefault = $false } -Rule $null | Should -BeLike 'geen regel*'
            Get-AlignmentPolicyScope -Policy @{ IsDefault = $false } -Rule @{ SentToMemberOf = @('Directie'); State = 'Disabled' } | Should -Be 'groep: Directie; (regel staat uit)'
        }
    }
}

Describe 'Resolve-AlignmentTarget' {
    It 'vouwt een groep uit naar leden en herkent gebruikers en alle gebruikers' {
        InModuleScope AlignmentReadiness {
            Mock Invoke-AlignmentGraph {
                switch -Regex ($Uri) {
                    'transitiveMembers' { @(@{ id = 'u2'; displayName = 'Piet'; userPrincipalName = 'piet@x.nl'; accountEnabled = $true }); break }
                    '/groups/g1' { @{ id = 'g1'; displayName = 'MFA uitzondering' }; break }
                    '/users/u1' { @{ id = 'u1'; displayName = 'Jan'; userPrincipalName = 'jan@x.nl'; accountEnabled = $false }; break }
                    default { throw '404' }
                }
            }
            $g = @(Resolve-AlignmentTarget -Target @{ id = 'g1'; targetType = 'group' })
            $g.Count | Should -Be 1
            $g[0].Via | Should -Be 'groep: MFA uitzondering'
            $g[0].Gebruiker | Should -Be 'piet@x.nl'

            $u = Resolve-AlignmentTarget -Target @{ id = 'u1'; targetType = 'user' }
            $u.Via | Should -Be 'direct'
            $u.AccountAan | Should -Be 'nee'

            (Resolve-AlignmentTarget -Target @{ id = 'all_users'; targetType = 'group' }).Via | Should -Be 'alle gebruikers'
            (Resolve-AlignmentTarget -Target @{ id = 'weg'; targetType = 'user' }).Gebruiker | Should -BeLike '*niet gevonden*'
        }
    }
}

Describe 'Uitleesopties' {
    It 'optie <_> vraagt een verbinding' -ForEach @(10, 11, 12, 13, 14, 15, 16, 17, 18, 19) {
        InModuleScope AlignmentReadiness -Parameters @{ N = $_ } {
            ($script:MenuOptions | Where-Object Number -EQ $N).RequiresConnection | Should -BeTrue
        }
    }
}

Describe 'Select-AlignmentAdminAssignment' {
    It 'laat LAPS-rollen weg, maar houdt andere rollen van dezelfde persoon' {
        InModuleScope AlignmentReadiness {
            $assign = @(
                @{ principalId = 'u1'; roleDefinitionId = 'laps' }
                @{ principalId = 'u2'; roleDefinitionId = 'laps' }
                @{ principalId = 'u2'; roleDefinitionId = 'ga' }
                @{ principalId = 'u3'; roleDefinitionId = 'onbekend' }
            )
            $rows = @(Select-AlignmentAdminAssignment -Assignment $assign -RoleName @{ 'laps' = 'Helpdesk Laps lezen'; 'ga' = 'Global Administrator' })
            @($rows | ForEach-Object { "$($_.principalId)-$($_.roleDefinitionId)" }) | Should -Be @('u2-ga', 'u3-onbekend')
        }
    }
}

Describe 'Select-AlignmentGuestCleanup' {
    It 'geeft de juiste reden en slaat recente gasten over' {
        InModuleScope AlignmentReadiness {
            $g = @(
                @{ id = 'open'; accountEnabled = $true; externalUserState = 'PendingAcceptance'; createdDateTime = '2026-08-01T08:00:00Z' }
                @{ id = 'open-nieuw'; accountEnabled = $true; externalUserState = 'PendingAcceptance'; createdDateTime = '2026-12-01T08:00:00Z' }
                @{ id = 'nooit'; accountEnabled = $true; externalUserState = 'Accepted'; createdDateTime = '2025-06-01T08:00:00Z' }
                @{ id = 'nooit-jong'; accountEnabled = $true; externalUserState = 'Accepted'; createdDateTime = '2026-06-01T08:00:00Z' }
                @{ id = 'oud'; accountEnabled = $true; createdDateTime = '2022-01-01T08:00:00Z'; signInActivity = @{ lastSignInDateTime = '2024-01-01T08:00:00Z' } }
                @{ id = 'stil-actief'; accountEnabled = $true; createdDateTime = '2022-01-01T08:00:00Z'; signInActivity = @{ lastSignInDateTime = '2024-01-01T08:00:00Z'; lastNonInteractiveSignInDateTime = '2026-12-01T08:00:00Z' } }
                @{ id = 'uit'; accountEnabled = $false; createdDateTime = '2022-01-01T08:00:00Z'; signInActivity = @{ lastSignInDateTime = '2026-04-01T08:00:00Z' } }
                @{ id = 'sync'; accountEnabled = $true; createdDateTime = '2022-01-01T08:00:00Z'; onPremisesSyncEnabled = $true }
                @{ id = 'geen-datum'; accountEnabled = $true }
            )
            $rows = @(Select-AlignmentGuestCleanup -Guest $g -Now ([datetime] '2026-12-24T12:00:00'))
            @($rows | ForEach-Object { "$($_.Id):$($_.Volgorde)" }) | Should -Be @('open:1', 'nooit:2', 'oud:4', 'uit:3')
        }
    }
}
