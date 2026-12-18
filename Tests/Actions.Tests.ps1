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

    It 'weigert als de app alleen mag lezen' {
        InModuleScope AlignmentReadiness {
            $script:Session.Config.ActionsEnabled = $false
            { Remove-AlignmentDisabledCAPolicy -Confirm:$false } | Should -Throw '*alleen lezen*'
            Should -Invoke Invoke-AlignmentGraph -Times 0
        }
    }
}
