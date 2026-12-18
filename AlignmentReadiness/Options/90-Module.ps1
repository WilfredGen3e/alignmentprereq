# Menuopties voor de module zelf.

Register-AlignmentMenuOption -Number 90 -Group Module -Label 'Module bijwerken' -Action {
    Update-AlignmentReadiness
}

Register-AlignmentMenuOption -Number 91 -Group Module -Label 'Vereisten controleren (PowerShell-modules)' -Action {
    [void] (Invoke-AlignmentPrerequisiteCheck)
}

Register-AlignmentMenuOption -Number 92 -Group Module -Label 'Versie-informatie' -Action {
    Get-AlignmentReadinessVersion -Online
}
