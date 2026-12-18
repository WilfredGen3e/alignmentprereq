function Register-AlignmentMenuOption {
    <#
    .SYNOPSIS
        Voegt een optie toe aan het menu. Wordt aangeroepen vanuit de bestanden in Options/.
    .PARAMETER Number
        Vast nummer. 1-9 toegang, 10-19 uitlezen, 20-89 acties, 90-99 module.
    .PARAMETER RequiresConnection
        Optie werkt pas als er een verbinding met een klanttenant is.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [int] $Number,
        [Parameter(Mandatory)] [ValidateSet('Toegang', 'Uitlezen', 'Acties', 'Module')] [string] $Group,
        [Parameter(Mandatory)] [string] $Label,
        [Parameter(Mandatory)] [scriptblock] $Action,
        [switch] $RequiresConnection
    )

    if ($script:MenuOptions | Where-Object Number -EQ $Number) {
        throw "Menuoptie $Number bestaat al."
    }

    $script:MenuOptions.Add([pscustomobject]@{
            Number             = $Number
            Group              = $Group
            Label              = $Label
            Action             = $Action
            RequiresConnection = [bool] $RequiresConnection
        })
}

function Get-AlignmentMenuHeader {
    [CmdletBinding()]
    [OutputType([string])]
    param()

    $tenant = if ($script:Session -and $script:Session.TenantId) {
        "$($script:Session.TenantId) (verbonden)"
    }
    else {
        'niet verbonden'
    }
    "AlignmentReadiness $(Get-AlignmentInstalledVersion) - $tenant"
}

function Show-AlignmentMenu {
    [CmdletBinding()]
    param()

    $connected = [bool] ($script:Session -and $script:Session.TenantId)

    Write-Host ''
    Write-Host (Get-AlignmentMenuHeader) -ForegroundColor Cyan
    foreach ($group in 'Toegang', 'Uitlezen', 'Acties', 'Module') {
        $options = @($script:MenuOptions | Where-Object Group -EQ $group | Sort-Object Number)
        if ($options.Count -eq 0) { continue }

        Write-Host ''
        Write-Host " $group"
        foreach ($option in $options) {
            $line = '  {0,3}. {1}' -f $option.Number, $option.Label
            if ($option.RequiresConnection -and -not $connected) {
                Write-Host "$line (eerst verbinden)" -ForegroundColor DarkGray
            }
            else {
                Write-Host $line
            }
        }
    }
    Write-Host ''
    Write-Host '    0. Afsluiten'
    Write-Host ''
}

function Invoke-AlignmentMenuOption {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [pscustomobject] $Option
    )

    if ($Option.RequiresConnection -and -not ($script:Session -and $script:Session.TenantId)) {
        Write-Host 'Deze optie werkt pas na verbinden met een tenant (optie 1).' -ForegroundColor Yellow
        return
    }

    try {
        $output = & $Option.Action
        if ($null -ne $output) {
            $output | Format-Table -AutoSize | Out-Host
        }
    }
    catch {
        Write-Host "Fout bij optie $($Option.Number): $($_.Exception.Message)" -ForegroundColor Red
    }
}

function Read-AlignmentConfirmation {
    <#
    .SYNOPSIS
        Ja/nee-vraag. Enter kiest de standaardwaarde.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)] [string] $Prompt,
        [bool] $Default = $true
    )

    $suffix = if ($Default) { '[J/n]' } else { '[j/N]' }
    $answer = Read-Host "$Prompt $suffix"
    if ([string]::IsNullOrWhiteSpace($answer)) { return $Default }
    $answer.Trim().ToLowerInvariant() -in @('j', 'ja', 'y', 'yes')
}
