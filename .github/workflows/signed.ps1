# Fails unless FILE carries a valid Authenticode signature with a timestamp.
param([Parameter(Mandatory)][string]$File)
$ErrorActionPreference = 'Stop'
$sig = Get-AuthenticodeSignature $File
"$(Split-Path -Leaf $File): $($sig.Status) $($sig.SignerCertificate.Subject)"
if ($sig.Status -ne 'Valid') { throw "$File is not validly signed: $($sig.Status)" }
if ($null -eq $sig.TimeStamperCertificate) { throw "$File has no timestamp" }
