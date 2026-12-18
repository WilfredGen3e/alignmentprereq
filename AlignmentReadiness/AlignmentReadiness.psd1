@{
    RootModule           = 'AlignmentReadiness.psm1'
    ModuleVersion        = '0.3.2'
    GUID                 = 'a23df200-9f38-49b9-bfb9-30394020b361'
    Author               = 'Stefan Siemerink'
    Description          = 'Pre-alignment checks en gerichte opschoonacties voor Microsoft 365-tenants, via een interactief menu in PowerShell.'
    PowerShellVersion    = '7.4'
    CompatiblePSEditions = @('Core')

    # Afhankelijkheden worden door install.sh / Update-AlignmentReadiness geinstalleerd
    # en pas geladen wanneer een functie ze nodig heeft.
    RequiredModules      = @()

    # Bewust minimaal: alles loopt via het menu.
    FunctionsToExport    = @(
        'Start-AlignmentMenu'
        'Update-AlignmentReadiness'
    )
    CmdletsToExport      = @()
    VariablesToExport    = @()
    AliasesToExport      = @('alignment')

    PrivateData          = @{
        PSData = @{
            Tags         = @('Microsoft365', 'EntraID', 'ConditionalAccess', 'ExchangeOnline', 'Inforcer')
            ProjectUri   = 'https://github.com/WilfredGen3e/alignmentprereq'
            LicenseUri   = ''
        }

        AlignmentReadiness = @{
            Repository          = 'WilfredGen3e/alignmentprereq'
            DependentModules    = @(
                @{ Name = 'Microsoft.Graph.Authentication'; MinimumVersion = '2.25.0' }
                @{ Name = 'ExchangeOnlineManagement'; MinimumVersion = '3.7.0' }
            )
        }
    }
}
