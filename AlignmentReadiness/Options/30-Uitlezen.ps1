# Menuopties 30-49: meer uitleesopties (10-19 zijn vol). Read-only.

Register-AlignmentMenuOption -Number 30 -Group Uitlezen -Label 'Licenties: Entra ID P1/P2, Defender, Intune, Exchange' -RequiresConnection -Action {
    Get-AlignmentLicenseOverview
}

Register-AlignmentMenuOption -Number 31 -Group Uitlezen -Label 'Break-glass accounts: aanwezig en overal uitgesloten?' -RequiresConnection -Action {
    Get-AlignmentBreakGlass
}

Register-AlignmentMenuOption -Number 32 -Group Uitlezen -Label 'Gebruikers zonder MFA-registratie' -RequiresConnection -Action {
    Get-AlignmentUserWithoutMfa
}
