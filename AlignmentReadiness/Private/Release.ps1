function Get-AlignmentRelease {
    <#
    .SYNOPSIS
        Haalt release-informatie op uit de GitHub-repository.
    .PARAMETER Version
        Specifieke versie (met of zonder 'v'). Zonder deze parameter: de nieuwste release.
    .PARAMETER Prerelease
        Neem prereleases mee bij het bepalen van de nieuwste release.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [string] $Version,
        [switch] $Prerelease,
        [int] $TimeoutSec = 15
    )

    $api = "https://api.github.com/repos/$script:Repository"
    $request = @{
        Headers         = @{ 'User-Agent' = 'AlignmentReadiness'; 'Accept' = 'application/vnd.github+json' }
        TimeoutSec      = $TimeoutSec
        ErrorAction     = 'Stop'
    }

    if ($Version) {
        $tag = 'v' + (ConvertTo-AlignmentVersion $Version).Text
        $release = Invoke-RestMethod -Uri "$api/releases/tags/$tag" @request
    }
    elseif ($Prerelease) {
        $release = Invoke-RestMethod -Uri "$api/releases?per_page=20" @request |
            Where-Object { -not $_.draft } |
            Sort-Object { (ConvertTo-AlignmentVersion $_.tag_name).Version }, { -not $_.prerelease } -Descending |
            Select-Object -First 1
    }
    else {
        $release = Invoke-RestMethod -Uri "$api/releases/latest" @request
    }

    if (-not $release) { throw "Geen release gevonden in $script:Repository." }

    $parsed = ConvertTo-AlignmentVersion $release.tag_name
    $zipName = "AlignmentReadiness-$($parsed.Text).zip"
    $asset = @($release.assets) | Where-Object { $_.name -eq $zipName } | Select-Object -First 1

    [pscustomobject]@{
        Tag        = $release.tag_name
        Version    = $parsed.Text
        Prerelease = [bool] $release.prerelease
        ZipName    = $zipName
        ZipUrl     = if ($asset) { $asset.browser_download_url } else { $null }
        Published  = $release.published_at
        Url        = $release.html_url
    }
}

function Get-AlignmentDataPath {
    <#
    .SYNOPSIS
        Map voor lokale config en cache (geen secrets).
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()

    $base = if ($IsWindows) {
        $env:LOCALAPPDATA
    }
    elseif ($env:XDG_CONFIG_HOME) {
        $env:XDG_CONFIG_HOME
    }
    else {
        Join-Path $HOME '.config'
    }

    $path = Join-Path $base 'alignmentreadiness'
    if (-not (Test-Path $path)) {
        New-Item -ItemType Directory -Path $path -Force | Out-Null
    }
    $path
}

function Test-AlignmentUpdateAvailable {
    <#
    .SYNOPSIS
        Geeft de nieuwere versie terug als die er is, anders niets.
        Controleert online maximaal een keer per 24 uur; het resultaat wordt gecachet.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [switch] $Force
    )

    $cacheFile = Join-Path (Get-AlignmentDataPath) 'updatecheck.json'
    $latest = $null

    if (-not $Force -and (Test-Path $cacheFile)) {
        try {
            $cache = Get-Content $cacheFile -Raw | ConvertFrom-Json
            if (([datetime]::UtcNow - [datetime] $cache.CheckedUtc).TotalHours -lt 24) {
                $latest = $cache.Latest
            }
        }
        catch {
            Write-Verbose "Cache onleesbaar, opnieuw controleren."
        }
    }

    if (-not $latest) {
        $latest = (Get-AlignmentRelease -TimeoutSec 3).Version
        @{ CheckedUtc = [datetime]::UtcNow.ToString('o'); Latest = $latest } |
            ConvertTo-Json | Set-Content -Path $cacheFile -Encoding utf8
    }

    if ((Compare-AlignmentVersion $latest (Get-AlignmentInstalledVersion)) -gt 0) { $latest }
}
