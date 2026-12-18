# StrictMode 1: niet-gedeclareerde variabelen zijn een fout; ontbrekende velden in API-objecten (Graph, Exchange) geven $null.
Set-StrictMode -Version 1

$script:ModuleRoot  = $PSScriptRoot
$script:Manifest    = Import-PowerShellDataFile -Path (Join-Path $PSScriptRoot 'AlignmentReadiness.psd1')
$script:Repository  = $script:Manifest.PrivateData.AlignmentReadiness.Repository
$script:MenuOptions = [System.Collections.Generic.List[object]]::new()
$script:Session     = $null

# Private: interne functies. Public: wat de gebruiker aanroept (bewust weinig).
# Options: elk bestand registreert een of meer menuopties.
foreach ($folder in 'Private', 'Public', 'Options') {
    $path = Join-Path $PSScriptRoot $folder
    if (-not (Test-Path $path)) { continue }
    foreach ($file in Get-ChildItem -Path $path -Filter '*.ps1' -File | Sort-Object Name) {
        . $file.FullName
    }
}

# Kort commando om het menu te starten.
Set-Alias -Name alignment -Value Start-AlignmentMenu
