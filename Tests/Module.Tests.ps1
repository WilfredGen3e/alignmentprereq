BeforeDiscovery {
    $manifest = Import-PowerShellDataFile (Join-Path $PSScriptRoot '../AlignmentReadiness/AlignmentReadiness.psd1')
    $script:PublicFunctions = @($manifest.FunctionsToExport | ForEach-Object { @{ Name = $_ } })
}

BeforeAll {
    $env:ALIGNMENTREADINESS_NOUPDATECHECK = '1'
    $script:ModulePath = Join-Path $PSScriptRoot '../AlignmentReadiness'
    $script:ManifestPath = Join-Path $script:ModulePath 'AlignmentReadiness.psd1'
    Import-Module $script:ManifestPath -Force
}

AfterAll {
    Remove-Module AlignmentReadiness -ErrorAction SilentlyContinue
}

Describe 'Manifest' {
    It 'is geldig' {
        { Test-ModuleManifest -Path $script:ManifestPath -ErrorAction Stop } | Should -Not -Throw
    }

    It 'exporteert precies de functies in Public/' {
        $public = Get-ChildItem (Join-Path $script:ModulePath 'Public') -Filter '*.ps1' | ForEach-Object BaseName | Sort-Object
        $manifest = Import-PowerShellDataFile $script:ManifestPath
        @($manifest.FunctionsToExport | Sort-Object) | Should -Be @($public)
    }

    It 'exporteert het alias alignment' {
        (Get-Command alignment).ResolvedCommand.Name | Should -Be 'Start-AlignmentMenu'
    }

    It 'bevat geen tenant- of klantnamen van de beheerder' {
        $text = Get-ChildItem $script:ModulePath -Recurse -File | Get-Content -Raw
        $text | Should -Not -Match 'connectworks'
    }
}

Describe 'Publieke functies' {
    It '<Name> heeft help met een synopsis' -ForEach $script:PublicFunctions {
        (Get-Help $Name).Synopsis | Should -Not -BeNullOrEmpty
        (Get-Help $Name).Synopsis | Should -Not -Match "^\s*$Name"
    }
}

Describe 'Menu' {
    It 'heeft unieke optienummers' {
        InModuleScope AlignmentReadiness {
            $numbers = $script:MenuOptions.Number
            @($numbers | Select-Object -Unique).Count | Should -Be @($numbers).Count
        }
    }

    It 'weigert een dubbel optienummer' {
        InModuleScope AlignmentReadiness {
            { Register-AlignmentMenuOption -Number 90 -Group Module -Label 'dubbel' -Action { } } | Should -Throw '*bestaat al*'
        }
    }

    It 'bevat de module-opties' {
        InModuleScope AlignmentReadiness {
            $script:MenuOptions.Number | Should -Contain 90
            $script:MenuOptions.Number | Should -Contain 91
        }
    }
}
