# Uitleesfuncties achter de menuopties 10-19. Alles read-only.

function Write-AlignmentSection {
    # Kopje + tabel + telling, of een melding als er niets is.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $Title,
        [object[]] $Rows,
        [string] $Empty = 'Niets gevonden.'
    )

    Write-Host ''
    Write-Host $Title -ForegroundColor Cyan
    $list = @($Rows | Where-Object { $null -ne $_ })
    if ($list.Count -eq 0) {
        Write-Host "  $Empty" -ForegroundColor DarkGray
        return
    }
    # Format-Table laat kolommen die niet in het venster passen stilzwijgend weg.
    # Past de tabel niet, dan als lijst tonen zodat alle velden zichtbaar blijven.
    $width = Get-AlignmentConsoleWidth
    $table = ($list | Format-Table -AutoSize | Out-String -Width 4096) -split "`r?`n"
    $widest = ($table | Measure-Object -Property Length -Maximum).Maximum
    if ($widest -gt $width) {
        Write-Host "  (te breed voor dit venster, daarom als lijst)" -ForegroundColor DarkGray
        $list | Format-List | Out-Host
    }
    else {
        $list | Format-Table -AutoSize | Out-Host
    }
    Write-Host "  Totaal: $($list.Count)" -ForegroundColor DarkGray
}

function Get-AlignmentConsoleWidth {
    [CmdletBinding()]
    [OutputType([int])]
    param()

    try {
        $w = $Host.UI.RawUI.WindowSize.Width
        if ($w -gt 0) { return [int] $w }
    }
    catch {
        Write-Verbose 'Vensterbreedte onbekend.'
    }
    120
}

function Copy-AlignmentToClipboard {
    # Werkt op Windows en macOS; op Linux alleen als xclip/xsel/wl-copy aanwezig is.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $Text,
        [string] $Description = 'tekst'
    )

    try {
        Set-Clipboard -Value $Text -ErrorAction Stop
        Write-Host "Gekopieerd naar het klembord: $Description." -ForegroundColor Green
    }
    catch {
        Write-Host "Kopieren naar het klembord lukte niet ($($_.Exception.Message)). Hier is de lijst:" -ForegroundColor Yellow
        Write-Host $Text
    }
}

function Read-AlignmentNumber {
    [CmdletBinding()]
    [OutputType([int])]
    param(
        [Parameter(Mandatory)] [string] $Prompt,
        [Parameter(Mandatory)] [int] $Default
    )

    while ($true) {
        $answer = Read-Host "$Prompt [$Default]"
        if ([string]::IsNullOrWhiteSpace($answer)) { return $Default }
        $n = 0
        if ([int]::TryParse($answer.Trim(), [ref] $n) -and $n -gt 0) { return $n }
        Write-Host 'Vul een positief getal in.' -ForegroundColor Yellow
    }
}

function Format-AlignmentDate {
    [CmdletBinding()]
    [OutputType([string])]
    param([object] $Value)

    if (-not $Value) { return '' }
    ([datetime] $Value).ToLocalTime().ToString('dd-MM-yyyy HH:mm')
}

function Assert-AlignmentExchange {
    if (-not $script:Session.Config.ExchangeEnabled) {
        throw 'Exchange Online is niet actief in deze tenant (of de app heeft er geen rechten op).'
    }
    Connect-AlignmentExchange
}

# ---- 12. Conditional Access -------------------------------------------------

function ConvertTo-AlignmentCAState {
    [CmdletBinding()]
    [OutputType([string])]
    param([string] $State)

    switch ($State) {
        'enabled' { 'aan' }
        'disabled' { 'uit' }
        'enabledForReportingButNotEnforced' { 'report-only' }
        default { $State }
    }
}

function Test-AlignmentMicrosoftManagedPolicy {
    # Policies die Microsoft zelf aanmaakt en beheert; die tonen of wijzigen we niet.
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory)] [object] $Policy)

    "$($Policy.displayName)" -like 'Microsoft-managed:*'
}

function Get-AlignmentCAPolicyOverview {
    [CmdletBinding()]
    param()

    Write-Host ''
    try {
        $defaults = Invoke-AlignmentGraph -Uri '/v1.0/policies/identitySecurityDefaultsEnforcementPolicy'
        $sd = if ($defaults.isEnabled) { 'AAN (conflicteert met Conditional Access)' } else { 'uit' }
        Write-Host "Security defaults: $sd" -ForegroundColor $(if ($defaults.isEnabled) { 'Yellow' } else { 'Gray' })
    }
    catch {
        Write-Host "Security defaults niet uit te lezen: $($_.Exception.Message)" -ForegroundColor Red
    }

    $all = @(Invoke-AlignmentGraph -Uri '/v1.0/identity/conditionalAccess/policies' -All)
    $policies = @($all | Where-Object { -not (Test-AlignmentMicrosoftManagedPolicy $_) })
    $hidden = $all.Count - $policies.Count
    $rows = $policies | ForEach-Object {
        $users = $_.conditions.users
        $grant = $_.grantControls
        $sessionControls = $_.sessionControls
        $controls = @()
        if ($grant) {
            $controls += @($grant.builtInControls)
            if ($grant.authenticationStrength) { $controls += "strength: $($grant.authenticationStrength.displayName)" }
        }
        if ($sessionControls) {
            if ($sessionControls.signInFrequency -and $sessionControls.signInFrequency.isEnabled) { $controls += 'sign-in frequency' }
            if ($sessionControls.persistentBrowser -and $sessionControls.persistentBrowser.isEnabled) { $controls += 'persistent browser' }
        }
        [pscustomobject]@{
            Status     = ConvertTo-AlignmentCAState $_.state
            Naam       = $_.displayName
            Gebruikers = (@($users.includeUsers) + @($users.includeGroups) + @($users.includeRoles) | Where-Object { $_ }) -join ', '
            Uitgesloten = @(@($users.excludeUsers) + @($users.excludeGroups) + @($users.excludeRoles) | Where-Object { $_ }).Count
            Controls   = ($controls | Where-Object { $_ }) -join ', '
            Gewijzigd  = Format-AlignmentDate ($(if ($_.modifiedDateTime) { $_.modifiedDateTime } else { $_.createdDateTime }))
        }
    } | Sort-Object @{ Expression = { @('aan', 'report-only', 'uit').IndexOf($_.Status) } }, Naam

    Write-AlignmentSection -Title 'Conditional Access-policies' -Rows $rows -Empty 'Geen CA-policies.'

    if ($hidden -gt 0) {
        Write-Host "  $hidden Microsoft-managed policy/policies niet getoond." -ForegroundColor DarkGray
    }

    $off = @($rows | Where-Object Status -EQ 'uit').Count
    if ($off -gt 0) {
        Write-Host "  $off policy/policies staan uit; die kun je straks opruimen met optie 20." -ForegroundColor Yellow
    }
}

# ---- 15. Anti-spam allow lists ---------------------------------------------

function Get-AlignmentAntiSpamAllowList {
    [CmdletBinding()]
    param()

    Assert-AlignmentExchange

    $rules = @(Get-HostedContentFilterRule -ErrorAction Stop)
    $policies = @(Get-HostedContentFilterPolicy -ErrorAction Stop)

    $rows = foreach ($p in $policies) {
        $domains = @($p.AllowedSenderDomains | ForEach-Object { "$_" })
        $senders = @($p.AllowedSenders | ForEach-Object { "$_" })
        if ($domains.Count -eq 0 -and $senders.Count -eq 0) { continue }

        $rule = $rules | Where-Object { $_.HostedContentFilterPolicy -eq $p.Name } | Select-Object -First 1
        $scope = if ($p.IsDefault) { 'iedereen (standaardpolicy)' }
        elseif ($rule) {
            $parts = @()
            if ($rule.SentTo) { $parts += "aan: $($rule.SentTo -join ', ')" }
            if ($rule.SentToMemberOf) { $parts += "groep: $($rule.SentToMemberOf -join ', ')" }
            if ($rule.RecipientDomainIs) { $parts += "domein: $($rule.RecipientDomainIs -join ', ')" }
            if ($rule.State -ne 'Enabled') { $parts += '(regel staat uit)' }
            $parts -join '; '
        }
        else { 'geen regel (niet actief)' }

        [pscustomobject]@{
            Policy               = $p.Name
            GeldtVoor            = $scope
            ToegestaneDomeinen   = $domains -join ', '
            ToegestaneAfzenders  = $senders -join ', '
        }
    }
    Write-AlignmentSection -Title 'Anti-spampolicies met toegestane domeinen of afzenders' -Rows $rows -Empty 'Geen anti-spampolicy met toegestane domeinen of afzenders.'

    $tabl = @()
    try {
        $tabl = @(Get-TenantAllowBlockListItems -ListType Sender -Allow -ErrorAction Stop | ForEach-Object {
                [pscustomobject]@{
                    Waarde      = $_.Value
                    VerlooptOp  = if ($_.ExpirationDate) { Format-AlignmentDate $_.ExpirationDate } else { 'nooit' }
                    Notitie     = $_.Notes
                    Gewijzigd   = Format-AlignmentDate $_.LastModifiedDateTime
                }
            })
    }
    catch {
        Write-Host "  Tenant Allow/Block List niet uit te lezen: $($_.Exception.Message)" -ForegroundColor DarkGray
    }
    Write-AlignmentSection -Title 'Tenant Allow/Block List: toegestane afzenders' -Rows $tabl -Empty 'Geen toegestane afzenders.'

    $bypass = @(Get-TransportRule -ErrorAction Stop | Where-Object { "$($_.SetSCL)" -eq '-1' } | ForEach-Object {
            [pscustomobject]@{
                Regel     = $_.Name
                Status    = $_.State
                Prioriteit = $_.Priority
                Voorwaarde = ($_.Description -split "`n" | Select-Object -First 3) -join ' '
            }
        })
    Write-AlignmentSection -Title 'Mailflowregels die het spamfilter overslaan (SCL -1)' -Rows $bypass -Empty 'Geen mailflowregels met SCL -1.'
}

# ---- 16. Outbound forwarding -------------------------------------------------

function Get-AlignmentOutboundForwarding {
    [CmdletBinding()]
    param()

    Assert-AlignmentExchange

    $rules = @(Get-HostedOutboundSpamFilterRule -ErrorAction Stop)
    $rows = foreach ($p in @(Get-HostedOutboundSpamFilterPolicy -ErrorAction Stop)) {
        $rule = $rules | Where-Object { $_.HostedOutboundSpamFilterPolicy -eq $p.Name } | Select-Object -First 1
        $scope = if ($p.IsDefault) { 'iedereen (standaardpolicy)' }
        elseif ($rule) {
            $parts = @()
            if ($rule.From) { $parts += "afzender: $($rule.From -join ', ')" }
            if ($rule.FromMemberOf) { $parts += "groep: $($rule.FromMemberOf -join ', ')" }
            if ($rule.SenderDomainIs) { $parts += "domein: $($rule.SenderDomainIs -join ', ')" }
            if ($rule.State -ne 'Enabled') { $parts += '(regel staat uit)' }
            $parts -join '; '
        }
        else { 'geen regel (niet actief)' }

        $mode = switch ("$($p.AutoForwardingMode)") {
            'On' { 'AAN' }
            'Off' { 'uit' }
            'Automatic' { 'automatisch (= uit)' }
            default { "$($p.AutoForwardingMode)" }
        }
        [pscustomobject]@{
            Policy        = $p.Name
            Forwarding    = $mode
            GeldtVoor     = $scope
        }
    }
    $rows = $rows | Sort-Object @{ Expression = { $_.Forwarding -ne 'AAN' } }, Policy
    Write-AlignmentSection -Title 'Outbound spampolicies: automatisch doorsturen' -Rows $rows

    $props = 'DisplayName', 'PrimarySmtpAddress', 'RecipientTypeDetails', 'ForwardingSmtpAddress', 'ForwardingAddress', 'DeliverToMailboxAndForward'
    try {
        $mailboxes = @(Get-EXOMailbox -ResultSize Unlimited -Properties $props -Filter 'ForwardingSmtpAddress -ne $null -or ForwardingAddress -ne $null' -ErrorAction Stop)
    }
    catch {
        $mailboxes = @(Get-EXOMailbox -ResultSize Unlimited -Properties $props -ErrorAction Stop |
                Where-Object { $_.ForwardingSmtpAddress -or $_.ForwardingAddress })
    }
    $accepted = @(Get-AcceptedDomain -ErrorAction Stop | ForEach-Object { "$($_.DomainName)".ToLowerInvariant() })
    $fw = $mailboxes | ForEach-Object {
        $address = "$($_.ForwardingSmtpAddress)" -replace '^smtp:', ''
        [pscustomobject]@{
            Mailbox       = $_.PrimarySmtpAddress
            Type          = $_.RecipientTypeDetails
            NaarAdres     = $address
            DomeinStatus  = Get-AlignmentDomainStatus -Address $address -AcceptedDomain $accepted
            NaarIntern    = "$($_.ForwardingAddress)"
            KopieBewaren  = if ($_.DeliverToMailboxAndForward) { 'ja' } else { 'nee' }
        }
    } | Sort-Object @{ Expression = { $_.DomeinStatus -ne 'EXTERN' } }, Mailbox
    Write-AlignmentSection -Title 'Mailboxen die doorsturen' -Rows $fw -Empty 'Geen mailboxen met doorsturen ingesteld.'
}

function Get-AlignmentDomainStatus {
    # 'EXTERN' als het domein van het adres niet als accepted domain in deze tenant staat.
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowEmptyString()] [string] $Address,
        [string[]] $AcceptedDomain = @()
    )

    if (-not $Address -or $Address -notmatch '@(?<domain>[^@\s>]+)$') { return '' }
    $domain = $Matches['domain'].ToLowerInvariant()
    if ($AcceptedDomain -contains $domain) { 'eigen domein' } else { 'EXTERN' }
}

# ---- 17. Shared mailboxen ----------------------------------------------------

function Get-AlignmentSharedMailboxData {
    # Shared mailboxen met hun Entra-accounts. SignInKnown is $false als de tenant geen aanmeldgegevens geeft.
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param()

    $shared = @(Get-EXOMailbox -RecipientTypeDetails SharedMailbox -ResultSize Unlimited -Properties ExternalDirectoryObjectId, RecipientTypeDetails -ErrorAction Stop)
    $byId = @{}
    $signInKnown = $true
    if ($shared.Count -gt 0) {
        $select = 'id,displayName,userPrincipalName,accountEnabled,assignedLicenses,createdDateTime,onPremisesSyncEnabled'
        try {
            $users = @(Invoke-AlignmentGraph -Uri "/v1.0/users?`$select=$select,signInActivity&`$top=999" -All)
        }
        catch {
            $signInKnown = $false
            $users = @(Invoke-AlignmentGraph -Uri "/v1.0/users?`$select=$select&`$top=999" -All)
        }
        foreach ($u in $users) { $byId[[string] $u.id] = $u }
    }
    [pscustomobject]@{ Mailbox = $shared; UserById = $byId; SignInKnown = $signInKnown }
}

function Get-AlignmentSharedMailboxSignIn {
    <#
    .SYNOPSIS
        Shared mailboxen waarvan het account aan staat en die de laatste N dagen niet (of nooit) zijn aangemeld.
    #>
    [CmdletBinding()]
    param([int] $Days = 30)

    Assert-AlignmentExchange

    $data = Get-AlignmentSharedMailboxData
    $shared = $data.Mailbox
    if ($shared.Count -eq 0) {
        Write-Host 'Geen shared mailboxen in deze tenant.'
        return
    }
    $signInKnown = $data.SignInKnown
    if (-not $signInKnown) {
        Write-Host 'Aanmeldgegevens niet beschikbaar (vereist Entra ID P1); alleen accountstatus wordt getoond.' -ForegroundColor Yellow
    }

    $rows = Select-AlignmentSharedMailboxFinding -Mailbox $shared -UserById $data.UserById -Days $Days -SignInKnown:$signInKnown
    $title = if ($signInKnown) { "Shared mailboxen met account aan, laatste $Days dagen niet of nooit aangemeld" } else { 'Shared mailboxen met account aan' }
    $rows = @($rows)
    Write-AlignmentSection -Title $title -Rows $rows -Empty 'Geen shared mailboxen die hieraan voldoen.'
    Write-Host "  Gecontroleerd: $($shared.Count) shared mailbox(en)." -ForegroundColor DarkGray

    if ($rows.Count -gt 0 -and (Read-AlignmentConfirmation -Prompt 'Lijst met namen naar het klembord kopieren (voor een mail aan de klant)?')) {
        Copy-AlignmentToClipboard -Text (($rows | ForEach-Object Naam | Sort-Object) -join [Environment]::NewLine) -Description "$($rows.Count) namen"
    }
}

function Select-AlignmentSharedMailboxFinding {
    # Losse functie zodat de selectie zonder tenant te testen is.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [object[]] $Mailbox,
        [Parameter(Mandatory)] [hashtable] $UserById,
        [int] $Days = 30,
        [switch] $SignInKnown,
        [datetime] $Now = (Get-Date)
    )

    $cutoff = $Now.AddDays(-$Days)
    foreach ($mb in $Mailbox) {
        $user = $UserById[[string] $mb.ExternalDirectoryObjectId]
        if (-not $user -or -not $user.accountEnabled) { continue }

        $interactive = $null; $nonInteractive = $null
        if ($SignInKnown -and $user.signInActivity) {
            $interactive = $user.signInActivity.lastSignInDateTime
            $nonInteractive = $user.signInActivity.lastNonInteractiveSignInDateTime
        }
        $last = @($interactive, $nonInteractive | Where-Object { $_ } | ForEach-Object { [datetime] $_ }) |
            Sort-Object -Descending | Select-Object -First 1

        if ($SignInKnown -and $last -and $last -ge $cutoff) { continue }

        [pscustomobject]@{
            Naam                   = $mb.DisplayName
            UPN                    = $user.userPrincipalName
            MailboxType            = "$($mb.RecipientTypeDetails)"
            LaatsteInteractief     = if ($interactive) { Format-AlignmentDate $interactive } elseif ($SignInKnown) { 'nooit' } else { 'onbekend' }
            LaatsteNietInteractief = if ($nonInteractive) { Format-AlignmentDate $nonInteractive } elseif ($SignInKnown) { 'nooit' } else { 'onbekend' }
            Licentie               = if (@($user.assignedLicenses).Count -gt 0) { 'ja' } else { 'nee' }
        }
    }
}

function Select-AlignmentUnusedSharedMailbox {
    # Shared mailboxen waarvan het account aan staat en waarop nooit is aangemeld (ook geen mislukte poging).
    [CmdletBinding()]
    param(
        [object[]] $Mailbox = @(),
        [hashtable] $UserById = @{}
    )

    foreach ($mb in $Mailbox) {
        $user = $UserById[[string] $mb.ExternalDirectoryObjectId]
        if (-not $user -or -not $user.accountEnabled) { continue }
        $a = $user.signInActivity
        if ($a -and ($a.lastSignInDateTime -or $a.lastNonInteractiveSignInDateTime -or $a.lastSuccessfulSignInDateTime)) { continue }

        [pscustomobject]@{
            Naam       = $mb.DisplayName
            UPN        = $user.userPrincipalName
            Licentie   = if (@($user.assignedLicenses).Count -gt 0) { 'licentie' } else { 'geen licentie' }
            Aangemaakt = Format-AlignmentDate $user.createdDateTime
            LokaleAD   = [bool] $user.onPremisesSyncEnabled
            Id         = [string] $user.id
        }
    }
}

# ---- 18. Legacy authenticatie ------------------------------------------------

# Waarden van clientAppUsed in de sign-in logs die legacy (basic) authenticatie zijn.
$script:LegacyClientApps = @(
    'Authenticated SMTP'
    'Autodiscover'
    'Exchange ActiveSync'
    'Exchange Online PowerShell'
    'Exchange Web Services'
    'IMAP4'
    'MAPI Over HTTP'
    'Offline Address Book'
    'Other clients'
    'Outlook Anywhere (RPC over HTTP)'
    'Outlook Service'
    'POP3'
    'Reporting Web Services'
    'Universal Outlook'
)

function Get-AlignmentLegacySignIn {
    <#
    .SYNOPSIS
        Geslaagde legacy aanmeldingen, interactief en niet-interactief.
        Niet-interactieve aanmeldingen staan alleen in de beta-API van Graph.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [int] $Days)

    $since = [datetime]::UtcNow.AddDays(-$Days).ToString('yyyy-MM-ddTHH:mm:ssZ')
    $select = 'createdDateTime,userPrincipalName,clientAppUsed,ipAddress,status,appDisplayName'
    $apps = ($script:LegacyClientApps | ForEach-Object { "clientAppUsed eq '$_'" }) -join ' or '

    foreach ($type in @(
            @{ Event = 'interactiveUser'; Label = 'interactief'; Phrase = 'interactieve aanmeldingen' }
            @{ Event = 'nonInteractiveUser'; Label = 'niet-interactief'; Phrase = 'niet-interactieve aanmeldingen' })) {

        Write-Host "Ophalen: $($type.Phrase)..." -ForegroundColor DarkGray
        $base = "/beta/auditLogs/signIns?`$filter=createdDateTime ge $since and status/errorCode eq 0 and signInEventTypes/any(t: t eq '$($type.Event)')"
        try {
            $items = @(Invoke-AlignmentGraph -Uri "$base and ($apps)&`$select=$select&`$top=999" -All)
        }
        catch {
            $status = Get-AlignmentHttpStatus $_
            if ($status -eq 403) { throw 'Geen toegang tot de sign-in logs. Dit vereist Entra ID P1 in de tenant.' }
            if ($status -ne 400) { throw }
            Write-Host '  Serverfilter op protocol niet geaccepteerd; alle geslaagde aanmeldingen ophalen en lokaal filteren (kan even duren)...' -ForegroundColor DarkGray
            $items = @(Invoke-AlignmentGraph -Uri "$base&`$select=$select&`$top=999" -All |
                    Where-Object { $script:LegacyClientApps -contains $_.clientAppUsed })
        }

        foreach ($item in $items) {
            $item['eventType'] = $type.Label
            $item
        }
    }
}

function Group-AlignmentLegacySignIn {
    # Een regel per account + protocol + type (interactief / niet-interactief), meeste aanmeldingen eerst.
    [CmdletBinding()]
    param([object[]] $SignIn = @())

    $SignIn | Group-Object { "$($_.userPrincipalName)|$($_.clientAppUsed)|$($_.eventType)" } | ForEach-Object {
        $items = @($_.Group)
        $last = $items | Sort-Object { [datetime] $_.createdDateTime } -Descending | Select-Object -First 1
        [pscustomobject]@{
            Account   = $items[0].userPrincipalName
            Protocol  = $items[0].clientAppUsed
            Type      = $items[0].eventType
            Aantal    = $items.Count
            Laatste   = Format-AlignmentDate $last.createdDateTime
            LaatsteIP = $last.ipAddress
            App       = $last.appDisplayName
        }
    } | Sort-Object Account, Type, @{ Expression = 'Aantal'; Descending = $true }
}

function Get-AlignmentLegacyAuthUsage {
    [CmdletBinding()]
    param([int] $Days = 30)

    $signIns = @(Get-AlignmentLegacySignIn -Days $Days)
    $rows = @(Group-AlignmentLegacySignIn -SignIn $signIns)

    Write-AlignmentSection -Title "Geslaagde legacy aanmeldingen, laatste $Days dagen" -Rows $rows -Empty 'Geen geslaagde legacy aanmeldingen gevonden.'
    if ($rows.Count -gt 0) {
        $accounts = @($rows.Account | Select-Object -Unique).Count
        $nonInteractive = @($rows | Where-Object Type -EQ 'niet-interactief' | ForEach-Object Account | Select-Object -Unique).Count
        Write-Host "  $accounts account(s) met geslaagde legacy aanmeldingen ($nonInteractive met niet-interactieve). Blokkeren breekt deze." -ForegroundColor Yellow
    }
    else {
        Write-Host '  Legacy authenticatie blokkeren raakt op basis van de logs niemand.' -ForegroundColor Green
    }

    if (-not $script:Session.Config.ExchangeEnabled) { return }
    Connect-AlignmentExchange

    $org = Get-TransportConfig -ErrorAction Stop
    Write-Host ''
    Write-Host 'SMTP AUTH (Exchange)' -ForegroundColor Cyan
    $orgState = if ($org.SmtpClientAuthenticationDisabled) { 'uit' } else { 'AAN' }
    Write-Host "  Organisatie: $orgState"

    $enabled = @(Get-EXOCASMailbox -ResultSize Unlimited -Properties SmtpClientAuthenticationDisabled -ErrorAction Stop |
            Where-Object { $_.SmtpClientAuthenticationDisabled -eq $false } |
            ForEach-Object { [pscustomobject]@{ Mailbox = $_.PrimarySmtpAddress; SmtpAuth = 'aan (expliciet per mailbox)' } })
    Write-AlignmentSection -Title 'Mailboxen met SMTP AUTH expliciet aan' -Rows $enabled -Empty 'Geen mailboxen met SMTP AUTH expliciet aan.'
}

# ---- 13. MFA: voice call -----------------------------------------------------

$script:PhoneMethods = @('mobilePhone', 'alternateMobilePhone', 'officePhone')
# Methoden die als alternatief voor voice/SMS tellen: de Authenticator-app, OTP of een sleutel.
# Windows Hello en Platform SSO tellen niet: die zijn aan een apparaat gebonden.
$script:StrongMethods = @(
    'microsoftAuthenticatorPush', 'microsoftAuthenticatorPasswordless', 'softwareOneTimePasscode',
    'hardwareOneTimePasscode', 'fido2', 'passKeyDeviceBound', 'passKeyDeviceBoundAuthenticator'
)

function Select-AlignmentVoiceFinding {
    <#
    .SYNOPSIS
        Gebruikers met voice/SMS en geen Authenticator-app, OTP of sleutel.
        Die verliezen hun MFA als voice call en SMS uit gaan. Windows Hello telt niet als alternatief.
    #>
    [CmdletBinding()]
    param(
        [object[]] $Registration = @(),
        # Optioneel: signInActivity per gebruikers-ID voor de kolommen met laatste aanmelding.
        [hashtable] $SignInById
    )

    foreach ($r in $Registration) {
        $methods = @($r.methodsRegistered | ForEach-Object { "$_" })
        $phone = @($methods | Where-Object { $script:PhoneMethods -contains $_ })
        $strong = @($methods | Where-Object { $script:StrongMethods -contains $_ })
        if ($phone.Count -eq 0 -or $strong.Count -gt 0) { continue }

        $row = [ordered]@{
            Gebruiker = $r.userPrincipalName
            Methoden  = $methods -join ', '
            Admin     = if ($r.isAdmin) { 'ja' } else { 'nee' }
        }
        if ($SignInById) {
            $activity = $SignInById[[string] $r.id]
            $row.LaatsteInteractief = if ($activity -and $activity.lastSignInDateTime) { Format-AlignmentDate $activity.lastSignInDateTime } else { 'nooit' }
            $row.LaatsteNietInteractief = if ($activity -and $activity.lastNonInteractiveSignInDateTime) { Format-AlignmentDate $activity.lastNonInteractiveSignInDateTime } else { 'nooit' }
        }
        [pscustomobject] $row
    }
}

function Get-AlignmentVoiceCallUsage {
    [CmdletBinding()]
    param()

    $configs = @{}
    foreach ($id in 'Voice', 'Sms') {
        try {
            $configs[$id] = Invoke-AlignmentGraph -Uri "/v1.0/policies/authenticationMethodsPolicy/authenticationMethodConfigurations/$id"
        }
        catch {
            $configs[$id] = $null
        }
    }
    Write-Host ''
    Write-Host 'Methodenbeleid' -ForegroundColor Cyan
    foreach ($method in @(@{ Id = 'Voice'; Label = 'Voice call: ' }, @{ Id = 'Sms'; Label = 'SMS:        ' })) {
        $state = if ($configs[$method.Id]) { "$($configs[$method.Id].state)" } else { 'onbekend' }
        Write-Host "  $($method.Label)" -NoNewline
        $color = if ($state -eq 'enabled') { 'Red' } elseif ($state -eq 'disabled') { 'Green' } else { 'Gray' }
        Write-Host $state -ForegroundColor $color
    }

    try {
        $registrations = @(Invoke-AlignmentGraph -Uri '/v1.0/reports/authenticationMethods/userRegistrationDetails?$top=999' -All)
    }
    catch {
        if ((Get-AlignmentHttpStatus $_) -eq 403) { throw 'Registratiegegevens niet beschikbaar. Dit vereist Entra ID P1 in de tenant.' }
        throw
    }

    $signIn = @{}
    try {
        foreach ($u in Invoke-AlignmentGraph -Uri '/v1.0/users?$select=id,signInActivity&$top=999' -All) {
            $signIn[[string] $u.id] = $u.signInActivity
        }
    }
    catch {
        Write-Host 'Laatste aanmeldingen niet beschikbaar; kolommen blijven leeg.' -ForegroundColor DarkGray
        $signIn = $null
    }

    $rows = @(Select-AlignmentVoiceFinding -Registration $registrations -SignInById $signIn | Sort-Object Gebruiker)
    Write-AlignmentSection -Title 'Gebruikers met alleen voice/SMS (geen Authenticator-app, OTP of sleutel)' -Rows $rows -Empty 'Niemand: voice call en SMS kunnen veilig uit.'
    if ($rows.Count -gt 0) {
        Write-Host "  Deze $($rows.Count) gebruiker(s) verliezen hun MFA als voice en SMS uit gaan: eerst Authenticator laten registreren." -ForegroundColor Yellow
        Write-Host '  Windows Hello telt niet als alternatief.' -ForegroundColor DarkGray
    }
    Write-Host "  Gecontroleerd: $($registrations.Count) gebruiker(s)." -ForegroundColor DarkGray
}

# ---- 19. Inactieve gastaccounts ----------------------------------------------

function Select-AlignmentInactiveGuest {
    # Gasten zonder aanmelding (interactief of niet-interactief) in de laatste N dagen, of nooit.
    [CmdletBinding()]
    param(
        [object[]] $Guest = @(),
        [int] $Days = 90,
        [datetime] $Now = (Get-Date)
    )

    $cutoff = $Now.AddDays(-$Days)
    foreach ($g in $Guest) {
        $a = $g.signInActivity
        $interactive = if ($a) { $a.lastSignInDateTime }
        $nonInteractive = if ($a) { $a.lastNonInteractiveSignInDateTime }
        $last = @($interactive, $nonInteractive | Where-Object { $_ } | ForEach-Object { [datetime] $_ }) |
            Sort-Object -Descending | Select-Object -First 1
        if ($last -and $last -ge $cutoff) { continue }

        [pscustomobject]@{
            Naam                   = $g.displayName
            Mail                   = $g.mail
            Uitnodiging            = switch ("$($g.externalUserState)") { 'Accepted' { 'geaccepteerd' } 'PendingAcceptance' { 'niet geaccepteerd' } default { "$($g.externalUserState)" } }
            AccountAan             = if ($g.accountEnabled) { 'ja' } else { 'nee' }
            Aangemaakt             = Format-AlignmentDate $g.createdDateTime
            LaatsteInteractief     = if ($interactive) { Format-AlignmentDate $interactive } else { 'nooit' }
            LaatsteNietInteractief = if ($nonInteractive) { Format-AlignmentDate $nonInteractive } else { 'nooit' }
            SortKey                = if ($last) { $last } else { [datetime]::MinValue }
        }
    }
}

function Get-AlignmentInactiveGuest {
    [CmdletBinding()]
    param([int] $Days = 90)

    $select = 'id,displayName,mail,userPrincipalName,accountEnabled,createdDateTime,externalUserState,signInActivity'
    try {
        $guests = @(Invoke-AlignmentGraph -Uri "/v1.0/users?`$filter=userType eq 'Guest'&`$select=$select&`$top=999" -All)
    }
    catch {
        if ((Get-AlignmentHttpStatus $_) -eq 403) { throw 'Aanmeldgegevens niet beschikbaar. Dit vereist Entra ID P1 in de tenant.' }
        throw
    }

    $rows = @(Select-AlignmentInactiveGuest -Guest $guests -Days $Days |
            Sort-Object SortKey, Naam | Select-Object * -ExcludeProperty SortKey)
    Write-AlignmentSection -Title "Gastaccounts zonder aanmelding in de laatste $Days dagen (of nooit)" -Rows $rows -Empty 'Geen inactieve gastaccounts.'
    Write-Host "  Gecontroleerd: $($guests.Count) gastaccount(s)." -ForegroundColor DarkGray

    if ($rows.Count -gt 0 -and (Read-AlignmentConfirmation -Prompt 'Lijst (naam en mailadres) naar het klembord kopieren?')) {
        $text = ($rows | ForEach-Object { if ($_.Mail) { "$($_.Naam) <$($_.Mail)>" } else { $_.Naam } }) -join [Environment]::NewLine
        Copy-AlignmentToClipboard -Text $text -Description "$($rows.Count) gastaccounts"
    }
}

function Select-AlignmentGuestCleanup {
    <#
    .SYNOPSIS
        Gasten die interessant zijn om op te ruimen, met de reden. Mislukte aanmeldpogingen tellen als gebruik.
    #>
    [CmdletBinding()]
    param(
        [object[]] $Guest = @(),
        [datetime] $Now = (Get-Date)
    )

    foreach ($g in $Guest) {
        # Gesynchroniseerde accounts zijn alleen in de lokale AD te beheren; zonder aanmaakdatum is niets te beoordelen.
        if (-not $g.createdDateTime -or $g.onPremisesSyncEnabled) { continue }
        $a = $g.signInActivity
        $last = @(if ($a) { $a.lastSignInDateTime; $a.lastNonInteractiveSignInDateTime; $a.lastSuccessfulSignInDateTime }) |
            Where-Object { $_ } | ForEach-Object { [datetime] $_ } | Sort-Object -Descending | Select-Object -First 1
        $age = ($Now - [datetime] $g.createdDateTime).TotalDays
        $idle = if ($last) { ($Now - $last).TotalDays } else { $age }

        $order, $reason = if (-not $last -and "$($g.externalUserState)" -eq 'PendingAcceptance' -and $age -gt 90) { 1, 'uitnodiging > 90 dagen niet geaccepteerd' }
        elseif (-not $last -and $age -gt 365) { 2, 'nooit aangemeld, > 1 jaar oud' }
        elseif (-not $g.accountEnabled -and $idle -gt 180) { 3, 'al uitgeschakeld, > 180 dagen niet gebruikt' }
        elseif ($last -and $idle -gt 365) { 4, 'laatst aangemeld > 1 jaar geleden' }
        else { continue }

        [pscustomobject]@{
            Volgorde   = $order
            Reden      = $reason
            Naam       = $g.displayName
            Mail       = if ($g.mail) { $g.mail } else { $g.userPrincipalName }
            Aangemaakt = ([datetime] $g.createdDateTime).ToLocalTime().ToString('dd-MM-yyyy')
            Laatste    = if ($last) { $last.ToLocalTime().ToString('dd-MM-yyyy') } else { 'nooit' }
            Groepen    = ''
            AccountAan = [bool] $g.accountEnabled
            Lidmaatschappen = @()
            Id         = [string] $g.id
        }
    }
}

# ---- 14. Admins met licenties -------------------------------------------------

function Select-AlignmentAdmin {
    # Een regel per gebruiker met een adminrol: rollen, licenties en bron (cloud of lokale AD).
    [CmdletBinding()]
    param(
        [object[]] $Assignment = @(),      # @{ principalId; roleDefinitionId; kind = 'actief'|'eligible' }
        [hashtable] $RoleName = @{},       # roleDefinitionId -> naam
        [hashtable] $UserById = @{},       # principalId -> user (alleen gebruikers)
        [hashtable] $SkuName = @{}         # skuId -> skuPartNumber
    )

    $Assignment | Where-Object { $UserById.ContainsKey([string] $_.principalId) } |
        Group-Object { [string] $_.principalId } | ForEach-Object {
            $user = $UserById[$_.Name]
            $licenses = @($user.assignedLicenses | ForEach-Object {
                    $id = [string] $_.skuId
                    if ($SkuName.ContainsKey($id)) { $SkuName[$id] } else { $id }
                })
            $roles = @($_.Group | ForEach-Object {
                    $name = $RoleName[[string] $_.roleDefinitionId]
                    if (-not $name) { $name = $_.roleDefinitionId }
                    if ($_.kind -eq 'eligible') { "$name (eligible)" } else { $name }
                } | Sort-Object -Unique)
            $activity = $user.signInActivity

            [pscustomobject]@{
                Gebruiker          = $user.userPrincipalName
                Naam               = $user.displayName
                Rollen             = $roles -join ', '
                Licenties          = ($licenses | Sort-Object -Unique) -join ', '
                Bron               = if ($user.onPremisesSyncEnabled) { 'lokale AD' } else { 'cloud' }
                AccountAan             = if ($user.accountEnabled) { 'ja' } else { 'nee' }
                LaatsteInteractief     = if ($activity -and $activity.lastSignInDateTime) { Format-AlignmentDate $activity.lastSignInDateTime } else { 'nooit' }
                LaatsteNietInteractief = if ($activity -and $activity.lastNonInteractiveSignInDateTime) { Format-AlignmentDate $activity.lastNonInteractiveSignInDateTime } else { 'nooit' }
            }
        } | Sort-Object Gebruiker
}

function Select-AlignmentAdminAssignment {
    # Roltoewijzingen zonder rollen met LAPS in de naam: die maken iemand niet tot beheerder voor dit overzicht.
    [CmdletBinding()]
    param(
        [object[]] $Assignment = @(),
        [hashtable] $RoleName = @{}
    )

    $Assignment | Where-Object { $RoleName[[string] $_.roleDefinitionId] -notlike '*LAPS*' }
}

function Get-AlignmentLicensedAdmin {
    [CmdletBinding()]
    param()

    $roleName = @{}
    foreach ($r in Invoke-AlignmentGraph -Uri '/v1.0/roleManagement/directory/roleDefinitions?$select=id,displayName' -All) {
        $roleName[[string] $r.id] = $r.displayName
    }

    $assignments = [System.Collections.Generic.List[object]]::new()
    foreach ($a in Invoke-AlignmentGraph -Uri '/v1.0/roleManagement/directory/roleAssignments?$select=principalId,roleDefinitionId' -All) {
        $assignments.Add(@{ principalId = $a.principalId; roleDefinitionId = $a.roleDefinitionId; kind = 'actief' })
    }
    $eligibleKnown = $true
    try {
        foreach ($a in Invoke-AlignmentGraph -Uri '/v1.0/roleManagement/directory/roleEligibilitySchedules?$select=principalId,roleDefinitionId' -All) {
            $assignments.Add(@{ principalId = $a.principalId; roleDefinitionId = $a.roleDefinitionId; kind = 'eligible' })
        }
    }
    catch {
        $eligibleKnown = $false
    }

    $all = $assignments
    $assignments = @(Select-AlignmentAdminAssignment -Assignment $all -RoleName $roleName)
    $principals = @($assignments | ForEach-Object { [string] $_.principalId })
    $lapsOnly = @($all | ForEach-Object { [string] $_.principalId } | Sort-Object -Unique | Where-Object { $principals -notcontains $_ }).Count

    $skuName = @{}
    foreach ($s in Invoke-AlignmentGraph -Uri '/v1.0/subscribedSkus?$select=skuId,skuPartNumber' -All) {
        $skuName[[string] $s.skuId] = $s.skuPartNumber
    }

    # Alleen gebruikers ophalen; groepen en service principals geven 404 en vallen af.
    $userById = @{}
    $groups = 0
    $select = 'id,displayName,userPrincipalName,accountEnabled,assignedLicenses,signInActivity,onPremisesSyncEnabled'
    foreach ($id in @($assignments | ForEach-Object { [string] $_.principalId } | Sort-Object -Unique)) {
        try {
            $userById[$id] = Invoke-AlignmentGraph -Uri "/v1.0/users/$id`?`$select=$select"
        }
        catch {
            if ((Get-AlignmentHttpStatus $_) -ne 404) { throw }
            $groups++
        }
    }

    $admins = @(Select-AlignmentAdmin -Assignment $assignments -RoleName $roleName -UserById $userById -SkuName $skuName)
    $rows = @($admins | Where-Object Licenties)
    $synced = @($admins | Where-Object Bron -EQ 'lokale AD')

    Write-AlignmentSection -Title 'Gebruikers met een adminrol en een licentie' -Rows ($rows | Select-Object * -ExcludeProperty Rollen) -Empty 'Geen admins met een licentie.'
    Write-AlignmentSection -Title 'Admins gesynchroniseerd vanuit de lokale Active Directory' -Rows ($synced | Select-Object Gebruiker, Naam, AccountAan, LaatsteInteractief, LaatsteNietInteractief) -Empty 'Geen gesynchroniseerde admins: alle admins zijn cloud-accounts.'
    if ($synced.Count -gt 0) {
        Write-Host '  Een gesynchroniseerd admin-account is via de lokale AD over te nemen; gebruik bij voorkeur cloud-only admins.' -ForegroundColor Yellow
    }
    Write-Host "  Admins in totaal: $($admins.Count)." -ForegroundColor DarkGray
    if ($lapsOnly -gt 0) {
        Write-Host "  $lapsOnly account(s) of groep(en) met alleen een LAPS-rol niet meegenomen." -ForegroundColor DarkGray
    }
    if (-not $eligibleKnown) {
        Write-Host '  Eligible (PIM) toewijzingen niet uit te lezen; alleen actieve rollen getoond.' -ForegroundColor DarkGray
    }
    if ($groups -gt 0) {
        Write-Host "  $groups roltoewijzing(en) aan groepen of apps niet meegenomen." -ForegroundColor DarkGray
    }
    if ($rows.Count -gt 0) {
        Write-Host '  Deze accounts gebruiken een adminrol op hun dagelijkse account; periodieke herauthenticatie voor admins raakt ze direct.' -ForegroundColor Yellow
        if (Read-AlignmentConfirmation -Prompt 'Lijst (naam en account) naar het klembord kopieren?') {
            $text = ($rows | ForEach-Object { "$($_.Naam) <$($_.Gebruiker)> - $($_.Rollen)" }) -join [Environment]::NewLine
            Copy-AlignmentToClipboard -Text $text -Description "$($rows.Count) admins"
        }
    }
}

# ---- 11. Anti-phishing -------------------------------------------------------

# Instellingen die per anti-phishingpolicy vergeleken worden met de standaardpolicy.
$script:AntiPhishSettings = @(
    'Enabled', 'PhishThresholdLevel', 'EnableSpoofIntelligence', 'AuthenticationFailAction', 'HonorDmarcPolicy',
    'EnableUnauthenticatedSender', 'EnableViaTag', 'EnableFirstContactSafetyTips',
    'EnableMailboxIntelligence', 'EnableMailboxIntelligenceProtection', 'MailboxIntelligenceProtectionAction',
    'EnableTargetedUserProtection', 'TargetedUserProtectionAction', 'TargetedUsersToProtect',
    'EnableOrganizationDomainsProtection', 'EnableTargetedDomainsProtection', 'TargetedDomainProtectionAction', 'TargetedDomainsToProtect',
    'EnableSimilarUsersSafetyTips', 'EnableSimilarDomainsSafetyTips', 'EnableUnusualCharactersSafetyTips',
    'ExcludedDomains', 'ExcludedSenders'
)

function ConvertTo-AlignmentSettingText {
    [CmdletBinding()]
    [OutputType([string])]
    param([object] $Value)

    if ($null -eq $Value) { return '' }
    if ($Value -is [bool]) { if ($Value) { return 'aan' } else { return 'uit' } }
    if ($Value -is [System.Collections.IEnumerable] -and $Value -isnot [string]) {
        return (@($Value | ForEach-Object { "$_" }) -join ', ')
    }
    "$Value"
}

function Get-AlignmentPolicyScope {
    # Op wie een Defender/EOP-policy van toepassing is, op basis van de bijbehorende regel.
    [CmdletBinding()]
    [OutputType([string])]
    param([object] $Policy, [object] $Rule)

    if ($Policy.IsDefault) { return 'iedereen (standaardpolicy)' }
    if (-not $Rule) { return 'geen regel (niet actief)' }
    $parts = @()
    if ($Rule.SentTo) { $parts += "aan: $($Rule.SentTo -join ', ')" }
    if ($Rule.SentToMemberOf) { $parts += "groep: $($Rule.SentToMemberOf -join ', ')" }
    if ($Rule.RecipientDomainIs) { $parts += "domein: $($Rule.RecipientDomainIs -join ', ')" }
    if ($Rule.ExceptIfSentTo -or $Rule.ExceptIfSentToMemberOf -or $Rule.ExceptIfRecipientDomainIs) { $parts += 'met uitzonderingen' }
    if ("$($Rule.State)" -ne 'Enabled') { $parts += '(regel staat uit)' }
    if ($parts.Count -eq 0) { 'regel zonder ontvangers' } else { $parts -join '; ' }
}

function Compare-AlignmentPolicySetting {
    # Instellingen waarin een policy afwijkt van de referentie (standaardpolicy).
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [object] $Reference,
        [Parameter(Mandatory)] [object] $Policy,
        [Parameter(Mandatory)] [string[]] $Setting
    )

    foreach ($name in $Setting) {
        $a = ConvertTo-AlignmentSettingText $Reference.$name
        $b = ConvertTo-AlignmentSettingText $Policy.$name
        if ($a -ne $b) {
            [pscustomobject]@{
                Policy     = $Policy.Name
                Instelling = $name
                Standaard  = if ($a) { $a } else { '-' }
                DezePolicy = if ($b) { $b } else { '-' }
            }
        }
    }
}

function Get-AlignmentAntiPhishOverview {
    [CmdletBinding()]
    param()

    Assert-AlignmentExchange

    $policies = @(Get-AntiPhishPolicy -ErrorAction Stop)
    $rules = @(Get-AntiPhishRule -ErrorAction SilentlyContinue)
    $default = $policies | Where-Object IsDefault | Select-Object -First 1

    $overview = foreach ($p in $policies | Sort-Object { -not $_.IsDefault }, Name) {
        $rule = $rules | Where-Object { $_.AntiPhishPolicy -eq $p.Name } | Select-Object -First 1
        [pscustomobject]@{
            Policy            = $p.Name
            GeldtVoor         = Get-AlignmentPolicyScope -Policy $p -Rule $rule
            Drempel           = $p.PhishThresholdLevel
            Spoof             = ConvertTo-AlignmentSettingText $p.EnableSpoofIntelligence
            ImpersonatieUsers = if ($p.EnableTargetedUserProtection) { "aan ($(@($p.TargetedUsersToProtect).Count))" } else { 'uit' }
            ImpersonatieDomein = if ($p.EnableOrganizationDomainsProtection -or $p.EnableTargetedDomainsProtection) { 'aan' } else { 'uit' }
            MailboxIntel      = ConvertTo-AlignmentSettingText $p.EnableMailboxIntelligenceProtection
        }
    }
    Write-AlignmentSection -Title 'Anti-phishingpolicies' -Rows $overview

    $excludes = foreach ($p in $policies) {
        $domains = ConvertTo-AlignmentSettingText $p.ExcludedDomains
        $senders = ConvertTo-AlignmentSettingText $p.ExcludedSenders
        if (-not $domains -and -not $senders) { continue }
        [pscustomobject]@{
            Policy                 = $p.Name
            UitgeslotenDomeinen    = $domains
            UitgeslotenAfzenders   = $senders
        }
    }
    Write-AlignmentSection -Title 'Uitgesloten (vertrouwde) domeinen en afzenders voor impersonatie' -Rows $excludes -Empty 'Geen uitgesloten domeinen of afzenders.'

    if ($default) {
        $diff = foreach ($p in $policies | Where-Object { -not $_.IsDefault }) {
            Compare-AlignmentPolicySetting -Reference $default -Policy $p -Setting $script:AntiPhishSettings
        }
        Write-AlignmentSection -Title 'Afwijkingen van de standaardpolicy' -Rows $diff -Empty 'Geen andere policies, of geen afwijkingen.'
    }

    $spoof = @()
    try {
        $spoof = @(Get-TenantAllowBlockListSpoofItems -Action Allow -ErrorAction Stop | ForEach-Object {
                [pscustomobject]@{
                    GespoofdeAfzender = $_.SpoofedUser
                    Infrastructuur    = $_.SendingInfrastructure
                    Type              = $_.SpoofType
                }
            })
    }
    catch {
        Write-Host "  Toegestane spoofing niet uit te lezen: $($_.Exception.Message)" -ForegroundColor DarkGray
    }
    Write-AlignmentSection -Title 'Tenant Allow/Block List: toegestane spoofing' -Rows $spoof -Empty 'Geen toegestane spoofing.'
}

# ---- 10. Registratiecampagne (Authenticator) -----------------------------------

function ConvertTo-AlignmentCampaignState {
    [CmdletBinding()]
    [OutputType([string])]
    param([string] $State)

    switch ($State) {
        'enabled' { 'aan' }
        'disabled' { 'UIT' }
        'default' { 'Microsoft-managed (standaard)' }
        default { $State }
    }
}

function Resolve-AlignmentTarget {
    <#
    .SYNOPSIS
        Zet een include/exclude-target (gebruiker of groep) om naar gebruikersregels.
        Groepen worden uitgevouwen naar hun (geneste) leden.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [object] $Target)

    $id = [string] $Target.id
    if ($id -eq 'all_users') {
        [pscustomobject]@{ Via = 'alle gebruikers'; Id = $null; Gebruiker = '(alle gebruikers)'; Naam = ''; AccountAan = '' }
        return
    }

    if ("$($Target.targetType)" -eq 'group') {
        $group = try { Invoke-AlignmentGraph -Uri "/v1.0/groups/$id`?`$select=id,displayName" } catch { $null }
        $via = if ($group) { "groep: $($group.displayName)" } else { "groep: $id (niet gevonden)" }
        if (-not $group) { return [pscustomobject]@{ Via = $via; Id = $null; Gebruiker = ''; Naam = ''; AccountAan = '' } }
        $members = @(Invoke-AlignmentGraph -Uri "/v1.0/groups/$id/transitiveMembers/microsoft.graph.user?`$select=id,displayName,userPrincipalName,accountEnabled&`$top=999" -All)
        if ($members.Count -eq 0) {
            return [pscustomobject]@{ Via = $via; Id = $null; Gebruiker = '(groep is leeg)'; Naam = ''; AccountAan = '' }
        }
        foreach ($m in $members) {
            [pscustomobject]@{ Via = $via; Id = $m.id; Gebruiker = $m.userPrincipalName; Naam = $m.displayName; AccountAan = if ($m.accountEnabled) { 'ja' } else { 'nee' } }
        }
        return
    }

    $user = try { Invoke-AlignmentGraph -Uri "/v1.0/users/$id`?`$select=id,displayName,userPrincipalName,accountEnabled" } catch { $null }
    if ($user) {
        [pscustomobject]@{ Via = 'direct'; Id = $user.id; Gebruiker = $user.userPrincipalName; Naam = $user.displayName; AccountAan = if ($user.accountEnabled) { 'ja' } else { 'nee' } }
    }
    else {
        [pscustomobject]@{ Via = 'direct'; Id = $null; Gebruiker = "$id (niet gevonden)"; Naam = ''; AccountAan = '' }
    }
}

function Get-AlignmentRegistrationCampaign {
    [CmdletBinding()]
    param()

    $policy = Invoke-AlignmentGraph -Uri '/v1.0/policies/authenticationMethodsPolicy'
    $campaign = $policy.registrationEnforcement.authenticationMethodsRegistrationCampaign
    if (-not $campaign) { throw 'Registratiecampagne niet gevonden in het methodenbeleid.' }

    $state = ConvertTo-AlignmentCampaignState $campaign.state
    Write-Host ''
    Write-Host 'Registratiecampagne (Microsoft Authenticator)' -ForegroundColor Cyan
    Write-Host '  Status:            ' -NoNewline
    Write-Host $state -ForegroundColor $(if ($campaign.state -eq 'disabled') { 'Red' } elseif ($campaign.state -eq 'enabled') { 'Green' } else { 'Yellow' })
    Write-Host "  Uitstellen mag:    $($campaign.snoozeDurationInDays) dag(en)"
    $limited = if ($campaign.enforceRegistrationAfterAllowedSnoozes) { 'ja (na 3 keer uitstellen verplicht)' } else { 'nee (onbeperkt uitstellen)' }
    Write-Host "  Beperkt uitstellen: $limited"

    $include = @($campaign.includeTargets | ForEach-Object { Resolve-AlignmentTarget -Target $_ } | Select-Object -ExpandProperty Via -Unique)
    Write-Host "  Geldt voor:        $(if ($include) { $include -join '; ' } else { '-' })"

    $excluded = @($campaign.excludeTargets | ForEach-Object { Resolve-AlignmentTarget -Target $_ })
    $rows = foreach ($e in $excluded) {
        $methods = ''
        if ($e.Id) {
            try {
                $reg = Invoke-AlignmentGraph -Uri "/v1.0/reports/authenticationMethods/userRegistrationDetails/$($e.Id)"
                $methods = @($reg.methodsRegistered) -join ', '
                if (-not $methods) { $methods = 'geen' }
            }
            catch {
                $methods = 'onbekend'
            }
        }
        [pscustomobject]@{
            Gebruiker  = $e.Gebruiker
            Naam       = $e.Naam
            Via        = $e.Via
            AccountAan = $e.AccountAan
            Methoden   = $methods
        }
    }
    Write-AlignmentSection -Title 'Uitgesloten van de registratiecampagne' -Rows ($rows | Sort-Object Via, Gebruiker) -Empty 'Niemand uitgesloten.'

    $noAuth = @($rows | Where-Object { $_.Methoden -and $_.Methoden -notmatch 'microsoftAuthenticator' -and $_.Methoden -ne 'onbekend' })
    if ($noAuth.Count -gt 0) {
        Write-Host "  $($noAuth.Count) uitgesloten gebruiker(s) hebben geen Authenticator geregistreerd." -ForegroundColor Yellow
    }
}
