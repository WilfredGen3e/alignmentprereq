@{
    Severity     = @('Error', 'Warning')
    ExcludeRules = @(
        # Het menu is interactief en schrijft bewust naar de console.
        'PSAvoidUsingWriteHost'
    )
}
