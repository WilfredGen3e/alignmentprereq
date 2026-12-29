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

Register-AlignmentMenuOption -Number 33 -Group Uitlezen -Label 'MFA: wie heeft zich lang niet interactief met MFA aangemeld?' -RequiresConnection -Action {
    $days = Read-AlignmentNumber -Prompt 'Hoeveel dagen terugkijken (max. 30)?' -Default 30
    Get-AlignmentUserWithoutRecentMfa -Days ([math]::Min($days, 30))
}

Register-AlignmentMenuOption -Number 34 -Group Uitlezen -Label 'Apps met hoge rechten: owners, credentials en laatste gebruik' -RequiresConnection -Action {
    $days = Read-AlignmentNumber -Prompt 'Na hoeveel dagen zonder aanmelding is een app mogelijk ongebruikt?' -Default 90
    Get-AlignmentPrivilegedApp -Days $days
}

# 35 is gereserveerd voor de IP-analyse van apps (zie docs/PRD.md, APP-002).
Register-AlignmentMenuOption -Number 36 -Group Uitlezen -Label 'Apps met client secrets: kun je nieuwe secrets blokkeren?' -RequiresConnection -Action {
    $days = Read-AlignmentNumber -Prompt 'Na hoeveel dagen zonder aanmelding is een app mogelijk ongebruikt?' -Default 90
    Get-AlignmentAppSecretOverview -Days $days
}
