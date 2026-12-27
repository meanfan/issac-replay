# Requires PowerShell 7 on Windows. Run tools/build.py first.
# Only a public key and a detached signature leave the Windows key store.
[CmdletBinding()]
param([switch]$Initialize)
$ErrorActionPreference = 'Stop'
if (-not $IsWindows) { throw 'Windows and PowerShell 7 are required.' }
$root = Split-Path -Parent $PSScriptRoot
$version = ([xml](Get-Content -LiteralPath (Join-Path $root 'replay_studio/metadata.xml') -Raw)).metadata.version
if ($version -notmatch '^[0-9]+\.[0-9]+\.[0-9]+$') { throw 'Invalid release version.' }
$zip = Join-Path $root "dist/ReplayStudio-v$version.zip"
$artifact = [IO.File]::ReadAllBytes($zip)
$pub = Join-Path $root '.github/release-public.pem'
$sig = Join-Path $root ".github/releases/v$version.sig"
$name = 'meanfan-issac-replay-release-v1'
$provider = [Security.Cryptography.CngProvider]::MicrosoftSoftwareKeyStorageProvider
if ([Security.Cryptography.CngKey]::Exists($name, $provider)) {
    $key = [Security.Cryptography.CngKey]::Open($name, $provider)
} else {
    if (-not $Initialize -or (Test-Path -LiteralPath $pub)) {
        throw 'Release key is unavailable for this user. Refusing to replace the public key.'
    }
    $options = [Security.Cryptography.CngKeyCreationParameters]::new()
    $options.Provider = $provider
    $options.KeyUsage = [Security.Cryptography.CngKeyUsages]::Signing
    $options.ExportPolicy = [Security.Cryptography.CngExportPolicies]::None
    $options.Parameters.Add([Security.Cryptography.CngProperty]::new(
        'Length', [BitConverter]::GetBytes([int]3072), [Security.Cryptography.CngPropertyOptions]::None))
    $key = [Security.Cryptography.CngKey]::Create([Security.Cryptography.CngAlgorithm]::Rsa,$name,$options)
}
try {
    $rsa = [Security.Cryptography.RSACng]::new($key)
    if ($rsa.KeySize -ne 3072 -or $key.IsMachineKey -or $key.ExportPolicy -ne 0) {
        throw 'Unexpected release key configuration.'
    }
    $pem = $rsa.ExportSubjectPublicKeyInfoPem().Replace("`r`n","`n")
    if (Test-Path -LiteralPath $pub) {
        if ([IO.File]::ReadAllText($pub).Replace("`r`n","`n").Trim() -cne $pem.Trim()) {
            throw 'The local key does not match the repository public key.'
        }
    } elseif ($Initialize) {
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($pub))
        [IO.File]::WriteAllText($pub,$pem.Trim()+"`n",[Text.Encoding]::ASCII)
    } else { throw 'Missing release public key.' }
    $hash = [Security.Cryptography.HashAlgorithmName]::SHA256
    $padding = [Security.Cryptography.RSASignaturePadding]::Pkcs1
    $bytes = $rsa.SignData($artifact, $hash, $padding)
    if (-not $rsa.VerifyData($artifact,$bytes,$hash,$padding)) { throw 'Verification failed.' }
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($sig))
    [IO.File]::WriteAllBytes($sig, $bytes)
    Write-Output "Signed ReplayStudio-v$version.zip using $name (RSA $($rsa.KeySize), current user)"
} finally {
    if ($rsa) { $rsa.Dispose() }
    $key.Dispose()
}
