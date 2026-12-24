# Menuopties voor toegang tot een klanttenant.

Register-AlignmentMenuOption -Number 1 -Group Toegang -Label 'App-registratie aanmaken (eenmalig aanmelden als klantadmin)' -Action {
    $tenant = Read-Host 'Tenant (domein of tenant-ID; Enter = kiezen bij het aanmelden)'
    $actions = Read-AlignmentConfirmation -Prompt 'Ook acties toestaan (CA-policies verwijderen, accounts uitschakelen of verwijderen; opties 20-22)?' -Default $false
    $params = @{ EnableActions = $actions }
    if ($tenant) { $params.TenantId = $tenant.Trim() }
    New-AlignmentApp @params
}

Register-AlignmentMenuOption -Number 2 -Group Toegang -Label 'Certificaat verlengen (nog 24 uur)' -Action {
    $config = Resolve-AlignmentTargetConfig
    if ($config) { Update-AlignmentAppCertificate -Config $config }
}

Register-AlignmentMenuOption -Number 3 -Group Toegang -Label 'Status app en verbinding' -Action {
    Get-AlignmentAppStatus
}

Register-AlignmentMenuOption -Number 4 -Group Toegang -Label 'App-registratie verwijderen (aanmelden als klantadmin)' -Action {
    $config = Resolve-AlignmentTargetConfig
    if (-not $config) { return }
    if (Read-AlignmentConfirmation -Prompt "App voor $($config.DefaultDomain) verwijderen uit de tenant en van deze computer?") {
        Remove-AlignmentApp -Config $config -Confirm:$false
    }
}

Register-AlignmentMenuOption -Number 5 -Group Toegang -Label 'Verbinden met een opgeslagen tenant' -Action {
    $configs = @(Get-AlignmentTenantConfig | Where-Object CertificateValid)
    if ($configs.Count -eq 0) {
        Write-Host 'Geen opgeslagen tenant met een geldig certificaat. Maak een app aan (1) of verleng het certificaat (2).' -ForegroundColor Yellow
        return
    }
    $config = Select-AlignmentItem -Items $configs -Title 'Kies een tenant' -Columns DefaultDomain, AppId, CertificateNotAfter
    if ($config) { Connect-AlignmentTenant -TenantId $config.TenantId }
}

Register-AlignmentMenuOption -Number 6 -Group Toegang -Label 'Rechten van bestaande app bijwerken (aanmelden als klantadmin)' -Action {
    $config = Resolve-AlignmentTargetConfig
    if (-not $config) { return }
    $actions = $config.ActionsEnabled -or
        (Read-AlignmentConfirmation -Prompt 'Ook acties toestaan (CA-policies verwijderen, accounts uitschakelen of verwijderen; opties 20-22)?' -Default $false)
    Update-AlignmentAppPermission -Config $config -EnableActions:$actions -Confirm:$false
}
