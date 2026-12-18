function Get-AlignmentTenantConfigPath {
    [CmdletBinding()]
    [OutputType([string])]
    param([string] $TenantId)

    $dir = Join-Path (Get-AlignmentDataPath) 'tenants'
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    if ($TenantId) { Join-Path $dir "$TenantId.json" } else { $dir }
}

function Get-AlignmentTenantConfig {
    <#
    .SYNOPSIS
        Opgeslagen app-gegevens per tenant (geen secrets: alleen ID's en certificaat-thumbprint).
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([string] $TenantId)

    $files = if ($TenantId) {
        $file = Get-AlignmentTenantConfigPath -TenantId $TenantId
        if (Test-Path $file) { Get-Item $file }
    }
    else {
        Get-ChildItem (Get-AlignmentTenantConfigPath) -Filter '*.json' -File
    }

    foreach ($file in @($files)) {
        $config = Get-Content $file.FullName -Raw | ConvertFrom-Json
        $config | Add-Member -NotePropertyName CertificateValid -NotePropertyValue ([datetime] $config.CertificateNotAfter -gt (Get-Date)) -Force
        $config
    }
}

function Save-AlignmentTenantConfig {
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)] [pscustomobject] $Config)

    $file = Get-AlignmentTenantConfigPath -TenantId $Config.TenantId
    if ($PSCmdlet.ShouldProcess($file, 'Opslaan')) {
        $Config | Select-Object * -ExcludeProperty CertificateValid | ConvertTo-Json -Depth 5 | Set-Content -Path $file -Encoding utf8
    }
}

function Remove-AlignmentTenantConfig {
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)] [string] $TenantId)

    $file = Get-AlignmentTenantConfigPath -TenantId $TenantId
    if ((Test-Path $file) -and $PSCmdlet.ShouldProcess($file, 'Verwijderen')) {
        Remove-Item $file -Force
    }
}
