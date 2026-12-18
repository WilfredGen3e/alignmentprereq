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
                throw
            }
        }

        if (-not $All) { return $response }

        if ($response -and $response.ContainsKey('value')) {
            foreach ($item in $response['value']) { $item }
        }
        $next = if ($response -and $response.ContainsKey('@odata.nextLink')) { $response['@odata.nextLink'] } else { $null }
    } while ($next)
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
        [Parameter(Mandatory)] [string[]] $Scopes
    )

    Import-Module Microsoft.Graph.Authentication -ErrorAction Stop
    Disconnect-MgGraph -ErrorAction SilentlyContinue | Out-Null

    Write-Host 'Meld je aan met een admin-account van de klant (Global Administrator, of Application Administrator + Privileged Role Administrator).' -ForegroundColor Cyan
    $connect = @{ Scopes = $Scopes; NoWelcome = $true; ContextScope = 'Process'; ErrorAction = 'Stop' }
    if ($TenantId) { $connect.TenantId = $TenantId }
    Connect-MgGraph @connect | Out-Null

    $ctx = Get-MgContext
    Write-Host "Aangemeld als $($ctx.Account) in tenant $($ctx.TenantId)."
    $ctx
}
