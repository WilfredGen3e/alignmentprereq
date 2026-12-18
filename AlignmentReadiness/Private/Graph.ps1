function Invoke-AlignmentGraph {
    <#
    .SYNOPSIS
        Graph-aanroep met retry op 429/503/504 en automatisch volgen van @odata.nextLink.
    .PARAMETER Uri
        Relatief ('/v1.0/organization') of absoluut.
    .PARAMETER All
        Volg nextLink en geef alle items uit 'value' terug.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $Uri,
        [ValidateSet('GET', 'POST', 'PATCH', 'DELETE', 'PUT')] [string] $Method = 'GET',
        [object] $Body,
        [switch] $All,
        [hashtable] $Headers = @{},
        [int] $MaxRetry = 5
    )

    if ($Uri -notmatch '^https://') { $Uri = 'https://graph.microsoft.com' + $Uri }

    $next = $Uri
    $refreshed = $false
    do {
        $attempt = 0
        while ($true) {
            $attempt++
            try {
                $request = @{ Uri = $next; Method = $Method; Headers = $Headers; ErrorAction = 'Stop' }
                if ($PSBoundParameters.ContainsKey('Body')) {
                    $request.Body = if ($Body -is [string]) { $Body } else { $Body | ConvertTo-Json -Depth 20 -Compress }
                    $request.ContentType = 'application/json'
                }
                $response = Invoke-MgGraphRequest @request
                break
            }
            catch {
                $status = Get-AlignmentHttpStatus $_
                if ($status -in 429, 503, 504 -and $attempt -lt $MaxRetry) {
                    $wait = [math]::Min(60, [math]::Pow(2, $attempt))
                    Write-Verbose "Graph $status, opnieuw over $wait s ($attempt/$MaxRetry)"
                    Start-Sleep -Seconds $wait
                    continue
                }
                # 403 als app: mogelijk een token van voor de laatste rechtenwijziging. Een keer vernieuwen.
                if ($status -eq 403 -and -not $refreshed -and $script:Session -and (Test-AlignmentAppOnlyContext)) {
                    $refreshed = $true
                    Write-Verbose 'Graph 403: nieuw token ophalen en opnieuw proberen.'
                    Connect-AlignmentTenant -TenantId $script:Session.TenantId -Quiet
                    continue
                }
                # Duidelijke melding met de reden van Graph en welke aanvraag het was.
                $detail = Get-AlignmentGraphErrorDetail $_
                $path = ([uri] $next).AbsolutePath
                $exception = [System.Exception]::new("Graph $Method $path gaf $status. $detail".Trim(), $_.Exception)
                $record = [System.Management.Automation.ErrorRecord]::new($exception, 'AlignmentGraphError', 'NotSpecified', $next)
                $PSCmdlet.ThrowTerminatingError($record)
            }
        }

        if (-not $All) { return $response }

        if ($response -and $response.ContainsKey('value')) {
            foreach ($item in $response['value']) { $item }
        }
        $next = if ($response -and $response.ContainsKey('@odata.nextLink')) { $response['@odata.nextLink'] } else { $null }
    } while ($next)
}

function Test-AlignmentAppOnlyContext {
    [CmdletBinding()]
    [OutputType([bool])]
    param()

    $ctx = Get-MgContext -ErrorAction SilentlyContinue
    [bool] ($ctx -and "$($ctx.AuthType)" -eq 'AppOnly')
}

function Get-AlignmentGraphErrorDetail {
    # Leest de foutcode en -tekst uit het antwoord van Graph, als die er is.
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)] [System.Management.Automation.ErrorRecord] $ErrorRecord)

    $raw = if ($ErrorRecord.ErrorDetails -and $ErrorRecord.ErrorDetails.Message) { $ErrorRecord.ErrorDetails.Message } else { '' }
    if (-not $raw) { return '' }
    try {
        $json = $raw | ConvertFrom-Json -ErrorAction Stop
        if ($json.error) { return "$($json.error.code): $($json.error.message)" }
    }
    catch {
        Write-Verbose 'Foutdetail is geen JSON.'
    }
    $raw
}

function Get-AlignmentHttpStatus {
    # Haalt de HTTP-statuscode uit een fout van Invoke-MgGraphRequest, of 0.
    [CmdletBinding()]
    [OutputType([int])]
    param([Parameter(Mandatory)] [System.Management.Automation.ErrorRecord] $ErrorRecord)

    $ex = $ErrorRecord.Exception
    foreach ($candidate in @($ex, $ex.InnerException)) {
        if ($null -eq $candidate) { continue }
        $prop = $candidate.PSObject.Properties['Response']
        if ($prop -and $prop.Value -and $prop.Value.PSObject.Properties['StatusCode']) {
            return [int] $prop.Value.StatusCode
        }
    }
    if ($ex.Message -match '\b(4\d\d|5\d\d)\b') { return [int] $Matches[1] }
    0
}

function Connect-AlignmentDelegated {
    <#
    .SYNOPSIS
        Interactieve login als klantadmin, alleen voor aanmaken, vernieuwen of verwijderen van de app.
    #>
    [CmdletBinding()]
    param(
        [string] $TenantId,
        [Parameter(Mandatory)] [string[]] $Scopes,
        # Waarvoor deze aanmelding nodig is; wordt getoond zodat duidelijk is welke stap om een login vraagt.
        [Parameter(Mandatory)] [string] $Reason
    )

    Import-Module Microsoft.Graph.Authentication -ErrorAction Stop
    Disconnect-MgGraph -ErrorAction SilentlyContinue | Out-Null

    # Aanmelden via de browser in plaats van de Windows-aanmeldmanager (WAM):
    # een consistente, enkele login op elk platform.
    $option = Get-Command Set-MgGraphOption -ErrorAction SilentlyContinue
    if ($option -and $option.Parameters.ContainsKey('DisableLoginByWAM')) {
        Set-MgGraphOption -DisableLoginByWAM $true
    }

    Write-Host ''
    Write-Host "Aanmelden als klantadmin voor: $Reason" -ForegroundColor Cyan
    Write-Host 'Gebruik een Global Administrator, of Application Administrator + Privileged Role Administrator. Er opent een browser.' -ForegroundColor Cyan
    $connect = @{ Scopes = $Scopes; NoWelcome = $true; ContextScope = 'Process'; ErrorAction = 'Stop' }
    if ($TenantId) { $connect.TenantId = $TenantId }
    Connect-MgGraph @connect | Out-Null

    $ctx = Get-MgContext
    Write-Host "Aangemeld als $($ctx.Account) in tenant $($ctx.TenantId)."
    $ctx
}
