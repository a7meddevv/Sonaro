<#
.SYNOPSIS
  One-time setup (owner only): one Apple Development certificate for the TestFlight workflow, kept in
  GitHub Secrets, so CI stops creating a new certificate on every run (docs/BUILD.md §4).

.DESCRIPTION
  Step 1:  .\Scripts\make-ci-signing-cert.ps1 -Step Request
           Makes a private key and a certificate signing request in $HOME\SonaroCISigning (outside the
           repository). Upload the .csr at developer.apple.com > Certificates > + > Apple Development,
           then download the certificate (.cer) into the same folder.
  Step 2:  .\Scripts\make-ci-signing-cert.ps1 -Step Secrets
           Checks that the downloaded certificate belongs to the key, then puts each secret on the
           clipboard in turn for you to paste into GitHub > Settings > Secrets and variables > Actions:
           CI_DEV_CERT_BASE64 and CI_DEV_KEY_BASE64. The clipboard is cleared afterwards.

  The key is never printed and never written inside the repository. Do not paste it into a chat.
  Uses the OpenSSL that comes with Git for Windows.
#>
param(
    [Parameter(Mandatory = $true)][ValidateSet('Request', 'Secrets')][string]$Step
)
$ErrorActionPreference = 'Stop'

$dir = Join-Path $HOME 'SonaroCISigning'
$key = Join-Path $dir 'sonaro-ci-dev.key'
$csr = Join-Path $dir 'sonaro-ci-dev.csr'

$openssl = @(
    (Get-Command openssl -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Source),
    'C:\Program Files\Git\usr\bin\openssl.exe',
    'C:\Program Files\Git\mingw64\bin\openssl.exe'
) | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
if (-not $openssl) { throw 'OpenSSL not found. Install Git for Windows, or OpenSSL, and run again.' }

function Invoke-OpenSsl([string[]]$Arguments) {
    & $openssl @Arguments
    if ($LASTEXITCODE -ne 0) { throw "openssl failed: $($Arguments[0])" }
}

if ($Step -eq 'Request') {
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir | Out-Null }
    if (Test-Path $key) { throw "A key already exists at $key. Use -Step Secrets, or move it away to start over." }
    Invoke-OpenSsl @('req', '-new', '-newkey', 'rsa:2048', '-nodes', '-keyout', $key, '-out', $csr, '-subj', '/CN=Sonaro CI')
    # Only the current Windows user may read the key.
    icacls $key /inheritance:r /grant:r "$($env:USERNAME):(R,W)" | Out-Null
    Write-Host ''
    Write-Host "Created in ${dir}:"
    Write-Host '  sonaro-ci-dev.key  (private key: keep it here, never share it)'
    Write-Host '  sonaro-ci-dev.csr  (request to upload)'
    Write-Host ''
    Write-Host 'Next: developer.apple.com > Certificates, IDs & Profiles > Certificates > +'
    Write-Host '      choose "Apple Development", upload sonaro-ci-dev.csr, download the .cer into the folder above.'
    Write-Host 'Then: .\Scripts\make-ci-signing-cert.ps1 -Step Secrets'
    return
}

# Step Secrets
if (-not (Test-Path $key)) { throw "No key at $key. Run -Step Request first." }
$cer = Get-ChildItem -Path $dir -Filter '*.cer' | Sort-Object LastWriteTime -Descending | Select-Object -First 1
if (-not $cer) { throw "No .cer in $dir. Download the Apple Development certificate there first." }

# The certificate must belong to this key (compare public keys; nothing secret is shown).
$certPub = & $openssl x509 -inform DER -in $cer.FullName -noout -pubkey 2>$null
if ($LASTEXITCODE -ne 0) { $certPub = & $openssl x509 -in $cer.FullName -noout -pubkey }
$keyPub = & $openssl pkey -in $key -pubout
if (($certPub -join "`n").Trim() -ne ($keyPub -join "`n").Trim()) {
    throw "$($cer.Name) does not belong to sonaro-ci-dev.key. Upload sonaro-ci-dev.csr and download its certificate."
}
$subject = & $openssl x509 -inform DER -in $cer.FullName -noout -subject 2>$null
if ($subject -notmatch 'Apple Development|iPhone Developer') {
    Write-Warning 'This does not look like an Apple Development certificate. Continue only if you are sure.'
}
Write-Host "Certificate $($cer.Name) matches the key."

$secrets = [ordered]@{
    'CI_DEV_CERT_BASE64' = [Convert]::ToBase64String([IO.File]::ReadAllBytes($cer.FullName))
    'CI_DEV_KEY_BASE64'  = [Convert]::ToBase64String([IO.File]::ReadAllBytes($key))
}
Write-Host 'Open GitHub > a7meddevv/Sonaro > Settings > Secrets and variables > Actions > New repository secret.'
foreach ($name in $secrets.Keys) {
    Set-Clipboard -Value $secrets[$name]
    Read-Host "The value of $name is on the clipboard. Create the secret named $name, paste, save, then press Enter"
}
Set-Clipboard -Value ' '
Write-Host 'Done; clipboard cleared. Keep the folder private (or delete the key once the secrets are saved).'
