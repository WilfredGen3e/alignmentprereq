BeforeAll {
    $env:ALIGNMENTREADINESS_NOUPDATECHECK = '1'
    Import-Module (Join-Path $PSScriptRoot '../AlignmentReadiness/AlignmentReadiness.psd1') -Force
}

Describe 'Update-AlignmentReadiness' {
    It 'doet niets als de geinstalleerde versie de nieuwste is' {
        InModuleScope AlignmentReadiness {
            Mock Get-AlignmentRelease { [pscustomobject]@{ Tag = 'v0.1.0'; Version = '0.1.0'; ZipName = 'x.zip'; ZipUrl = 'https://example.invalid/x.zip' } }
            Mock Get-AlignmentInstalledVersion { '0.1.0' }
            Mock Invoke-WebRequest { throw 'mag niet downloaden' }

            { Update-AlignmentReadiness } | Should -Not -Throw
            Should -Invoke Invoke-WebRequest -Times 0
        }
    }

    It 'meldt een release zonder pakket' {
        InModuleScope AlignmentReadiness {
            Mock Get-AlignmentRelease { [pscustomobject]@{ Tag = 'v9.0.0'; Version = '9.0.0'; ZipName = 'x.zip'; ZipUrl = $null } }
            Mock Get-AlignmentInstalledVersion { '0.1.0' }

            { Update-AlignmentReadiness } | Should -Throw '*geen pakket*'
        }
    }
}

Describe 'Test-AlignmentUpdateAvailable' {
    BeforeEach {
        $script:TestData = Join-Path ([IO.Path]::GetTempPath()) ("ar-test-" + [guid]::NewGuid().Guid)
        New-Item -ItemType Directory -Path $script:TestData | Out-Null
    }
    AfterEach {
        Remove-Item $script:TestData -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'gebruikt de cache binnen een uur en gaat niet online' {
        InModuleScope AlignmentReadiness -Parameters @{ Dir = $script:TestData } {
            Mock Get-AlignmentDataPath { $Dir }
            Mock Get-AlignmentInstalledVersion { '0.1.0' }
            Mock Get-AlignmentRelease { throw 'mag niet online' }
            @{ CheckedUtc = [datetime]::UtcNow.ToString('o'); Latest = '0.2.0' } | ConvertTo-Json | Set-Content (Join-Path $Dir 'updatecheck.json')

            Test-AlignmentUpdateAvailable | Should -Be '0.2.0'
            Should -Invoke Get-AlignmentRelease -Times 0
        }
    }

    It 'controleert online als de cache verlopen is' {
        InModuleScope AlignmentReadiness -Parameters @{ Dir = $script:TestData } {
            Mock Get-AlignmentDataPath { $Dir }
            Mock Get-AlignmentInstalledVersion { '0.2.0' }
            Mock Get-AlignmentRelease { [pscustomobject]@{ Version = '0.2.0' } }
            @{ CheckedUtc = [datetime]::UtcNow.AddHours(-2).ToString('o'); Latest = '0.1.0' } | ConvertTo-Json | Set-Content (Join-Path $Dir 'updatecheck.json')

            Test-AlignmentUpdateAvailable | Should -BeNullOrEmpty
            Should -Invoke Get-AlignmentRelease -Times 1
        }
    }
}

Describe 'Vereisten' {
    It 'meldt ontbrekende modules' {
        InModuleScope AlignmentReadiness {
            Mock Get-Module { } -ParameterFilter { $ListAvailable }
            $status = Get-AlignmentPrerequisiteStatus
            ($status | Where-Object Name -EQ 'ExchangeOnlineManagement').Ok | Should -BeFalse
            ($status | Where-Object Name -EQ 'PowerShell').Ok | Should -BeTrue
        }
    }
}
