BeforeAll {
    $env:ALIGNMENTREADINESS_NOUPDATECHECK = '1'
    Import-Module (Join-Path $PSScriptRoot '../AlignmentReadiness/AlignmentReadiness.psd1') -Force
}

Describe 'ConvertTo-AlignmentVersion' {
    It 'leest <Value>' -ForEach @(
        @{ Value = 'v0.2.0'; Version = '0.2.0'; Pre = $null }
        @{ Value = '1.10.3'; Version = '1.10.3'; Pre = $null }
        @{ Value = 'v0.3.0-beta1'; Version = '0.3.0'; Pre = 'beta1' }
    ) {
        InModuleScope AlignmentReadiness -Parameters $_ {
            $r = ConvertTo-AlignmentVersion $Value
            $r.Version | Should -Be ([version] $Version)
            $r.PreRelease | Should -Be $Pre
        }
    }

    It 'weigert onzin' {
        InModuleScope AlignmentReadiness {
            { ConvertTo-AlignmentVersion 'latest' } | Should -Throw
        }
    }
}

Describe 'Compare-AlignmentVersion' {
    It '<A> vs <B> = <Expected>' -ForEach @(
        @{ A = '0.2.0'; B = '0.1.0'; Expected = 1 }
        @{ A = '0.1.0'; B = '0.1.0'; Expected = 0 }
        @{ A = '0.1.9'; B = '0.1.10'; Expected = -1 }
        @{ A = '0.2.0-beta1'; B = '0.2.0'; Expected = -1 }
        @{ A = 'v1.0.0'; B = '0.9.9-rc1'; Expected = 1 }
    ) {
        InModuleScope AlignmentReadiness -Parameters $_ {
            Compare-AlignmentVersion $A $B | Should -Be $Expected
        }
    }
}
