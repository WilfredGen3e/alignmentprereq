# Menuopties die iets wijzigen in de tenant. Altijd met selectie, bevestiging en back-up.

Register-AlignmentMenuOption -Number 20 -Group Acties -Label 'Uitgeschakelde CA-policies verwijderen (zelf kiezen, met back-up)' -RequiresConnection -Action {
    Remove-AlignmentDisabledCAPolicy
}

Register-AlignmentMenuOption -Number 21 -Group Acties -Label 'Shared mailboxen: accounts uitschakelen waarop nooit is aangemeld (kiezen of alles)' -RequiresConnection -Action {
    Disable-AlignmentUnusedSharedMailbox
}

Register-AlignmentMenuOption -Number 22 -Group Acties -Label 'Gastaccounts opruimen: nooit of lang niet gebruikt (kiezen of alles)' -RequiresConnection -Action {
    Remove-AlignmentStaleGuest
}

# 23, 24 en 25 zijn gereserveerd voor de app-acties (zie docs/PRD.md).
Register-AlignmentMenuOption -Number 26 -Group Acties -Label 'Teams aanmaken beperken tot een groep (standaard sg-Teams-Creators)' -RequiresConnection -Action {
    Set-AlignmentTeamsCreator
}
