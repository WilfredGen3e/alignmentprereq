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

Describe 'Uitleesopties' {
    It 'optie <_> vraagt een verbinding' -ForEach @(12, 15, 16, 17) {
        InModuleScope AlignmentReadiness -Parameters @{ N = $_ } {
            ($script:MenuOptions | Where-Object Number -EQ $N).RequiresConnection | Should -BeTrue
        }
    }
}
