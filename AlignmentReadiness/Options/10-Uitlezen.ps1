# Menuopties om data uit de tenant op te vragen (read-only).

Register-AlignmentMenuOption -Number 12 -Group Uitlezen -Label 'Conditional Access-policies (aan / uit / report-only)' -RequiresConnection -Action {
    Get-AlignmentCAPolicyOverview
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
