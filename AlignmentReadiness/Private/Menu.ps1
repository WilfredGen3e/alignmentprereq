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
        $left = [datetime] $script:Session.Config.CertificateNotAfter - (Get-Date)
        $until = ([datetime] $script:Session.Config.CertificateNotAfter).ToString('dd-MM HH:mm')
        if ($left.TotalMinutes -le 0) {
            "$($script:Session.Domain) (certificaat verlopen, kies 2)"
        }
        elseif ($left.TotalHours -lt 1) {
            "$($script:Session.Domain) (certificaat verloopt om $until, kies 2 om te verlengen)"
        }
        else {
            "$($script:Session.Domain) (verbonden, certificaat geldig tot $until)"
        }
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

function Test-AlignmentSelectAll {
    # Kiest de invoer alle items?
    [CmdletBinding()]
    [OutputType([bool])]
    param([AllowEmptyString()] [string] $Text)

    $Text.Trim() -in @('a', 'alle', 'alles', 'all', '*')
}

function ConvertFrom-AlignmentSelection {
    <#
    .SYNOPSIS
        Zet invoer als '2', '1,3 en 5', '1-3' of 'alle' (of 'a') om naar indexen (1-based). Ongeldige invoer: lege lijst.
    #>
    [CmdletBinding()]
    [OutputType([int[]])]
    param(
        [AllowEmptyString()] [string] $Text,
        [Parameter(Mandatory)] [int] $Count
    )

    $text = "$Text".Trim().ToLowerInvariant()
    if (-not $text) { return @() }
    if (Test-AlignmentSelectAll $text) { return 1..$Count }

    $result = [System.Collections.Generic.List[int]]::new()
    foreach ($part in $text -split '[,;\s]+' | Where-Object { $_ -and $_ -ne 'en' }) {
        if ($part -match '^(\d+)-(\d+)$') {
            $from = [int] $Matches[1]; $to = [int] $Matches[2]
            if ($from -gt $to) { return @() }
            $from..$to | ForEach-Object { $result.Add($_) }
        }
        elseif ($part -match '^\d+$') {
            $result.Add([int] $part)
        }
        else {
            return @()
        }
    }
    if (@($result | Where-Object { $_ -lt 1 -or $_ -gt $Count }).Count -gt 0) { return @() }
    @($result | Select-Object -Unique)
}

function Select-AlignmentItem {
    <#
    .SYNOPSIS
        Toont items genummerd en laat de gebruiker kiezen. Met -Multiple: '2,5', '1-3' of 'a' voor alles.
        Geeft de gekozen items terug, of niets bij Enter.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [object[]] $Items,
        [Parameter(Mandatory)] [string[]] $Columns,
        [string] $Title = 'Kies',
        [switch] $Multiple,
        # Geen extra vraag bij 'alles'; alleen gebruiken als de aanroeper zelf nog om bevestiging vraagt.
        [switch] $NoConfirmAll
    )

    Write-Host ''
    $i = 0
    foreach ($item in $Items) {
        $i++
        $values = foreach ($c in $Columns) { "$($item.$c)" }
        Write-Host ('  {0,3}. {1}' -f $i, ($values -join '  |  '))
    }
    Write-Host ''

    $hint = if ($Multiple) { "nummers (bijv. 1,3,5-8), a = alles, Enter = annuleren" } else { "nummer, Enter = annuleren" }
    while ($true) {
        $answer = Read-Host "$Title ($hint)"
        if ([string]::IsNullOrWhiteSpace($answer)) { return }

        $indexes = @(ConvertFrom-AlignmentSelection -Text $answer -Count $Items.Count)
        if ($indexes.Count -eq 0 -or (-not $Multiple -and $indexes.Count -gt 1)) {
            Write-Host 'Ongeldige keuze, probeer opnieuw.' -ForegroundColor Yellow
            continue
        }
        if ($Multiple -and -not $NoConfirmAll -and (Test-AlignmentSelectAll $answer) -and $Items.Count -gt 1) {
            if (-not (Read-AlignmentConfirmation -Prompt "Weet je zeker dat je alle $($Items.Count) items wilt kiezen?" -Default $false)) { continue }
        }
        return $indexes | ForEach-Object { $Items[$_ - 1] }
    }
}

function Exit-AlignmentMenu {
    # Bij afsluiten: aanbieden de app op te ruimen (standaard ja), anders alleen verbinding sluiten.
    [CmdletBinding()]
    param()

    if (-not $script:Session) { return }
    $config = $script:Session.Config
    try {
        if (Read-AlignmentConfirmation -Prompt "App voor $($config.DefaultDomain) nu verwijderen? (vraagt login als klantadmin)") {
            Remove-AlignmentApp -Config $config -Confirm:$false
        }
        else {
            Disconnect-AlignmentTenant
            Write-Host "App blijft staan; certificaat verloopt $(([datetime] $config.CertificateNotAfter).ToString('dd-MM HH:mm'))."
        }
    }
    catch {
        Write-Host "Opruimen mislukt: $($_.Exception.Message). Probeer later optie 4." -ForegroundColor Red
        Disconnect-AlignmentTenant
    }
}

function Invoke-AlignmentReload {
    <#
    .SYNOPSIS
        Staat er een nieuwere versie op schijf dan de geladen versie, dan die laden en het menu
        daarin opnieuw starten. Geeft $true terug als dat gebeurd is.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param()

    $newest = Get-Module -ListAvailable -Name AlignmentReadiness | Sort-Object Version -Descending | Select-Object -First 1
    if (-not $newest -or $newest.Version -le [version] $script:Manifest.ModuleVersion) { return $false }

    Write-Host "Versie $($newest.Version) laden (deze sessie gebruikte nog $($script:Manifest.ModuleVersion))..." -ForegroundColor Cyan
    Disconnect-AlignmentTenant -KeepSession
    $module = Import-Module $newest.Path -Force -Global -PassThru -ErrorAction Stop
    & $module { Start-AlignmentMenu -SkipUpdateCheck }
    $true
}
