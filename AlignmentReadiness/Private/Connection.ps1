function Connect-AlignmentTenant {
    <#
    .SYNOPSIS
        App-only verbinding met Graph via de opgeslagen app en het lokale certificaat.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $TenantId,
        [switch] $Quiet
    )

    $config = Get-AlignmentTenantConfig -TenantId $TenantId
    if (-not $config) { throw "Geen app bekend voor tenant $TenantId op deze computer. Maak er een aan met optie 1." }
    if (-not $config.CertificateValid) { throw "Het certificaat voor $($config.DefaultDomain) is verlopen. Verleng het met optie 2." }

    $cert = Get-AlignmentCertificate -Thumbprint $config.CertificateThumbprint
    if (-not $cert) { throw "Certificaat $($config.CertificateThumbprint) staat niet op deze computer. Maak de app opnieuw aan met optie 1." }

    Import-Module Microsoft.Graph.Authentication -ErrorAction Stop
    Disconnect-AlignmentTenant -KeepSession
    Connect-MgGraph -TenantId $config.TenantId -ClientId $config.AppId -Certificate $cert -NoWelcome -ContextScope Process -ErrorAction Stop | Out-Null

    $script:Session = [pscustomobject]@{
        TenantId          = $config.TenantId
        Domain            = $config.DefaultDomain
        Config            = $config
        Certificate       = $cert
        ExchangeConnected = $false
    }

    if (-not $Quiet) {
        Write-Host "Verbonden met $($config.DefaultDomain) via app $($config.AppId)." -ForegroundColor Green
    }
}

function Connect-AlignmentExchange {
    <#
    .SYNOPSIS
        App-only verbinding met Exchange Online, pas opgebouwd als een optie die nodig heeft.
    #>
    [CmdletBinding()]
    param()

    if (-not $script:Session) { throw 'Niet verbonden met een tenant.' }
    if ($script:Session.ExchangeConnected) { return }

    Import-Module ExchangeOnlineManagement -ErrorAction Stop
    Write-Host 'Verbinden met Exchange Online...'
    Connect-ExchangeOnline -AppId $script:Session.Config.AppId -Certificate $script:Session.Certificate `
        -Organization $script:Session.Config.InitialDomain -ShowBanner:$false -ErrorAction Stop
    $script:Session.ExchangeConnected = $true
}

function Disconnect-AlignmentTenant {
    [CmdletBinding()]
    param(
        # Alleen verbindingen sluiten, sessie-object laten staan (bij opnieuw verbinden).
        [switch] $KeepSession
    )

    if ($script:Session -and $script:Session.ExchangeConnected) {
        Disconnect-ExchangeOnline -Confirm:$false -ErrorAction SilentlyContinue
    }
    if (Get-Command Disconnect-MgGraph -ErrorAction SilentlyContinue) {
        Disconnect-MgGraph -ErrorAction SilentlyContinue | Out-Null
    }
    if (-not $KeepSession) { $script:Session = $null }
}

function Resolve-AlignmentTargetConfig {
    <#
    .SYNOPSIS
        De tenant waar een optie op werkt: de huidige verbinding, anders een keuze uit de opgeslagen tenants.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param()

    if ($script:Session) { return Get-AlignmentTenantConfig -TenantId $script:Session.TenantId }

    $configs = @(Get-AlignmentTenantConfig)
    if ($configs.Count -eq 0) {
        Write-Host 'Er zijn geen apps opgeslagen op deze computer. Maak er een aan met optie 1.' -ForegroundColor Yellow
        return
    }
    Select-AlignmentItem -Items $configs -Title 'Kies een tenant' -Columns DefaultDomain, AppId, CertificateNotAfter
}
