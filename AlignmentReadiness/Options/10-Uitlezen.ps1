# Menuopties om data uit de tenant op te vragen (read-only).

Register-AlignmentMenuOption -Number 10 -Group Uitlezen -Label 'MFA: registratiecampagne (status en wie is uitgesloten)' -RequiresConnection -Action {
    Get-AlignmentRegistrationCampaign
}

Register-AlignmentMenuOption -Number 11 -Group Uitlezen -Label 'Anti-phishing: uitgesloten domeinen/afzenders en afwijkende policies' -RequiresConnection -Action {
    Get-AlignmentAntiPhishOverview
}

Register-AlignmentMenuOption -Number 12 -Group Uitlezen -Label 'Conditional Access-policies (aan / uit / report-only)' -RequiresConnection -Action {
    Get-AlignmentCAPolicyOverview
}

Register-AlignmentMenuOption -Number 13 -Group Uitlezen -Label 'MFA: wie gebruikt voice call/SMS, kan het veilig uit?' -RequiresConnection -Action {
    Get-AlignmentVoiceCallUsage
}

Register-AlignmentMenuOption -Number 14 -Group Uitlezen -Label 'Admins met een licentie' -RequiresConnection -Action {
    Get-AlignmentLicensedAdmin
}

Register-AlignmentMenuOption -Number 15 -Group Uitlezen -Label 'Anti-spam: toegestane domeinen en adressen' -RequiresConnection -Action {
    Get-AlignmentAntiSpamAllowList
}

Register-AlignmentMenuOption -Number 16 -Group Uitlezen -Label 'Outbound spam: automatisch doorsturen' -RequiresConnection -Action {
    Get-AlignmentOutboundForwarding
}

Register-AlignmentMenuOption -Number 17 -Group Uitlezen -Label 'Shared mailboxen: account aan en niet/lang niet aangemeld' -RequiresConnection -Action {
    $days = Read-AlignmentNumber -Prompt 'Niet aangemeld in de laatste hoeveel dagen?' -Default 30
    Get-AlignmentSharedMailboxSignIn -Days $days
}

Register-AlignmentMenuOption -Number 18 -Group Uitlezen -Label 'Legacy authenticatie: gebruik (sign-in logs) en SMTP AUTH' -RequiresConnection -Action {
    $days = Read-AlignmentNumber -Prompt 'Hoeveel dagen terugkijken (max. 30)?' -Default 30
    Get-AlignmentLegacyAuthUsage -Days ([math]::Min($days, 30))
}

Register-AlignmentMenuOption -Number 19 -Group Uitlezen -Label 'Gastaccounts: lang niet of nooit aangemeld' -RequiresConnection -Action {
    $days = Read-AlignmentNumber -Prompt 'Niet aangemeld in de laatste hoeveel dagen?' -Default 90
    Get-AlignmentInactiveGuest -Days $days
}
