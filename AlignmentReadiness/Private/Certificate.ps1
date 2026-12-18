function New-AlignmentCertificate {
    <#
    .SYNOPSIS
        Maakt een self-signed certificaat in de certificaatstore van de gebruiker.
        Windows: niet-exporteerbare sleutel. macOS: Keychain. Linux: .NET-store van de gebruiker.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([System.Security.Cryptography.X509Certificates.X509Certificate2])]
    param(
        [Parameter(Mandatory)] [string] $Name,
        [int] $ValidityHours = 24
    )

    if (-not $PSCmdlet.ShouldProcess($Name, 'Certificaat aanmaken')) { return }

    $notAfter = (Get-Date).AddHours($ValidityHours)

    if ($IsWindows) {
        return New-SelfSignedCertificate -Subject "CN=$Name" -CertStoreLocation 'Cert:\CurrentUser\My' `
            -KeyExportPolicy NonExportable -KeySpec Signature -KeyAlgorithm RSA -KeyLength 2048 `
            -HashAlgorithm SHA256 -NotBefore (Get-Date).AddMinutes(-5) -NotAfter $notAfter
    }

    $rsa = [System.Security.Cryptography.RSA]::Create(2048)
    try {
        $request = [System.Security.Cryptography.X509Certificates.CertificateRequest]::new(
            "CN=$Name", $rsa,
            [System.Security.Cryptography.HashAlgorithmName]::SHA256,
            [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
        $temp = $request.CreateSelfSigned([datetimeoffset]::Now.AddMinutes(-5), [datetimeoffset] $notAfter)

        # Via PFX opnieuw laden zodat de sleutel persistent in de store komt.
        $password = [guid]::NewGuid().Guid
        $flags = [System.Security.Cryptography.X509Certificates.X509KeyStorageFlags]::PersistKeySet -bor
                 [System.Security.Cryptography.X509Certificates.X509KeyStorageFlags]::UserKeySet
        $cert = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($temp.Export('Pfx', $password), $password, $flags)
        $temp.Dispose()
    }
    finally {
        $rsa.Dispose()
    }

    $store = [System.Security.Cryptography.X509Certificates.X509Store]::new('My', 'CurrentUser')
    $store.Open('ReadWrite')
    try { $store.Add($cert) } finally { $store.Close() }
    $cert
}

function Get-AlignmentCertificate {
    [CmdletBinding()]
    [OutputType([System.Security.Cryptography.X509Certificates.X509Certificate2])]
    param([Parameter(Mandatory)] [string] $Thumbprint)

    $store = [System.Security.Cryptography.X509Certificates.X509Store]::new('My', 'CurrentUser')
    $store.Open('ReadOnly')
    try {
        $found = $store.Certificates.Find('FindByThumbprint', $Thumbprint, $false)
        if ($found.Count -gt 0) { $found[0] }
    }
    finally {
        $store.Close()
    }
}

function Remove-AlignmentCertificate {
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)] [string] $Thumbprint)

    $store = [System.Security.Cryptography.X509Certificates.X509Store]::new('My', 'CurrentUser')
    $store.Open('ReadWrite')
    try {
        foreach ($cert in $store.Certificates.Find('FindByThumbprint', $Thumbprint, $false)) {
            if ($PSCmdlet.ShouldProcess($cert.Subject, 'Certificaat verwijderen')) {
                $store.Remove($cert)
            }
        }
    }
    finally {
        $store.Close()
    }
}

function ConvertTo-AlignmentKeyCredential {
    # Publieke sleutel in het formaat dat Graph verwacht.
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([Parameter(Mandatory)] [System.Security.Cryptography.X509Certificates.X509Certificate2] $Certificate)

    # Begin- en einddatum leest Graph zelf uit het certificaat.
    @{
        type        = 'AsymmetricX509Cert'
        usage       = 'Verify'
        key         = [Convert]::ToBase64String($Certificate.GetRawCertData())
        displayName = $Certificate.Subject
    }
}

function New-AlignmentKeyProof {
    <#
    .SYNOPSIS
        Proof-of-possession-token voor addKey/removeKey, ondertekend met het huidige certificaat.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Maakt alleen een token in het geheugen.')]
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)] [System.Security.Cryptography.X509Certificates.X509Certificate2] $Certificate,
        [Parameter(Mandatory)] [string] $ApplicationObjectId
    )

    $b64url = { param([byte[]] $bytes) [Convert]::ToBase64String($bytes).TrimEnd('=').Replace('+', '-').Replace('/', '_') }
    $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()

    $header = @{ alg = 'RS256'; typ = 'JWT'; x5t = (& $b64url $Certificate.GetCertHash()) } | ConvertTo-Json -Compress
    $payload = @{ aud = '00000002-0000-0000-c000-000000000000'; iss = $ApplicationObjectId; nbf = $now; exp = $now + 600 } | ConvertTo-Json -Compress

    $unsigned = (& $b64url ([Text.Encoding]::UTF8.GetBytes($header))) + '.' + (& $b64url ([Text.Encoding]::UTF8.GetBytes($payload)))
    $signature = [System.Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPrivateKey($Certificate).SignData(
        [Text.Encoding]::UTF8.GetBytes($unsigned),
        [System.Security.Cryptography.HashAlgorithmName]::SHA256,
        [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)

    $unsigned + '.' + (& $b64url $signature)
}
