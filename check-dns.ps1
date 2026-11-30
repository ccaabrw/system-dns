<#
.SYNOPSIS
Checks that a system's DNS addresses match its local IP addresses.

.DESCRIPTION
Looks up A and AAAA records for the selected hostname using DNS and verifies
that every returned address is assigned locally. At least one address must be
returned; extra local addresses are allowed. Loopback and link-local addresses
are excluded from the local-address list.

Errors are written to stdout and the script exits with status 1 when lookup,
comparison, or report writing fails. Invalid arguments produce status 2.
Successful checks are silent unless Details or Output is specified.

.PARAMETER Name
Hostname to check. Defaults to the local system hostname.

.PARAMETER Details
Write the complete check report to stdout.

.PARAMETER Output
Write the complete check report to this file. Errors remain on stdout.

.PARAMETER Reregister
Print (but do not run) the Windows DNS registration command. Administrator
privileges may be required to run the suggested command.

.EXAMPLE
.\check-dns.ps1
Checks the local system hostname.

.EXAMPLE
.\check-dns.ps1 -Name host.example.com -Details
Checks the specified hostname and prints the full report.

.EXAMPLE
.\check-dns.ps1 -Name host.example.com -Output dns-report.txt -Reregister
Writes the report to a file and prints DNS registration guidance.

.NOTES
Requires the Windows DNS Client and NetTCPIP PowerShell modules.
#>
param(
    [string]$Name = [System.Net.Dns]::GetHostName(),
    [switch]$Details,
    [string]$Output,
    [switch]$Reregister
)

# Reject malformed hostnames and conflicting report destinations up front.
if ($Name -notmatch '^[a-zA-Z0-9_.-]+$' -or $Name.StartsWith('-')) {
    Write-Output "ERROR: Invalid hostname: $Name"
    exit 2
}
if ($Details -and $Output) {
    Write-Output 'ERROR: Use either -Details or -Output, not both.'
    exit 2
}

# Print guidance only; leave registration itself to an explicit administrator
# action so the check has no unexpected network-configuration side effects.
function Show-Reregistration {
    if ($Reregister) {
        Write-Output 'To request DNS registration on Windows, run as administrator:'
        Write-Output '  ipconfig /registerdns'
    }
}

$status = 0
$errorsFound = @()
try {
    # Include preferred and deprecated addresses, but omit loopback, link-local,
    # and unspecified addresses that are not useful DNS destinations.
    $localIPs = @(Get-NetIPAddress -ErrorAction Stop |
        Where-Object { $_.AddressState -eq 'Preferred' -or $_.AddressState -eq 'Deprecated' } |
        ForEach-Object {
            $ip = [System.Net.IPAddress]::Parse($_.IPAddress)
            if (-not [System.Net.IPAddress]::IsLoopback($ip) -and
                -not $ip.IsIPv6LinkLocal -and
                $ip.ToString() -notmatch '^169\.254\.' -and
                $ip.ToString() -ne '0.0.0.0' -and $ip.ToString() -ne '::') {
                $ip.ToString()
            }
        } | Select-Object -Unique)
} catch {
    Write-Output "ERROR: Could not enumerate local IP addresses: $_"
    Show-Reregistration
    exit 1
}
if ($localIPs.Count -eq 0) {
    Write-Output 'ERROR: No usable local IP addresses found.'
    Show-Reregistration
    exit 1
}

try {
    # -DnsOnly avoids treating hosts-file entries as DNS records.
    $dnsIPs = @(Resolve-DnsName -Name $Name -DnsOnly -ErrorAction Stop |
        Where-Object { $_.Type -eq 'A' -or $_.Type -eq 'AAAA' } |
        ForEach-Object { [System.Net.IPAddress]::Parse($_.IPAddress).ToString() } |
        Select-Object -Unique)
} catch {
    $dnsIPs = @()
    $errorsFound += "ERROR: DNS lookup for $Name failed: $_"
    $status = 1
}

if ($status -eq 0 -and $dnsIPs.Count -eq 0) {
    $errorsFound += "ERROR: DNS returned no A or AAAA addresses for $Name."
    $status = 1
}
foreach ($address in $dnsIPs) {
    if ($address -notin $localIPs) {
        $errorsFound += "ERROR: DNS address $address for $Name is not a local IP address."
        $status = 1
    }
}
$errorsFound | Write-Output

# Build the report separately so it can be printed or written without moving
# diagnostics away from stdout.
$report = @("Hostname: $Name", 'Local IP addresses:')
$report += @($localIPs | ForEach-Object { "  $_" })
$report += 'DNS IP addresses:'
if ($dnsIPs.Count) {
    $report += @($dnsIPs | ForEach-Object { "  $_" })
} else {
    $report += '  (none)'
}
if ($Output) { $report += $errorsFound }
if ($status -eq 0) { $report += 'Result: OK' } else { $report += 'Result: ERROR' }

if ($Details) {
    $report | Write-Output
} elseif ($Output) {
    try {
        $report | Set-Content -LiteralPath $Output -Encoding UTF8 -ErrorAction Stop
    } catch {
        Write-Output "ERROR: Could not write details to ${Output}: $_"
        $status = 1
    }
}
Show-Reregistration
# Return a process status suitable for automation and scheduled checks.
exit $status
