# Menuopties die iets wijzigen in de tenant. Altijd met selectie, bevestiging en back-up.

Register-AlignmentMenuOption -Number 20 -Group Acties -Label 'Uitgeschakelde CA-policies verwijderen (zelf kiezen, met back-up)' -RequiresConnection -Action {
    Remove-AlignmentDisabledCAPolicy
}
