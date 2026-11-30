# system-dns

Check that a system's DNS A and AAAA records point to its local IP addresses.
Every address returned by DNS must be local, and at least one must be returned.
Local addresses without a DNS record are allowed. Loopback and link-local
addresses are excluded. DNS aliases are followed.

## Linux (Bash)

Requires Bash, `ip` (iproute2), and `dig`. By default the system hostname is
looked up using the configured DNS servers and search domains (not the hosts file):

```bash
bash check-dns.sh
bash check-dns.sh --name host.example.com --details
bash check-dns.sh --name host.example.com --output dns-report.txt --reregister
```

## Windows (PowerShell)

Requires the Windows DNS Client and NetTCPIP PowerShell modules:

```powershell
.\check-dns.ps1
.\check-dns.ps1 -Name host.example.com -Details
.\check-dns.ps1 -Name host.example.com -Output dns-report.txt -Reregister
```

Both scripts print errors to stdout and exit with status 1 on lookup, mismatch,
or reporting errors, and status 2 for invalid arguments. A successful check exits
with status 0 and is silent by default. `--details`/`-Details` prints the full
report; `--output`/`-Output` writes it to a file instead. Errors still go to
stdout when a file is requested.

`--reregister`/`-Reregister` prints a suggested command without running it.
On Linux, replace `<interface>` with the DHCP-managed interface; DHCP-based DNS
updates depend on the network configuration. On Windows, registration requires
administrator privileges and a DNS server configured to accept updates.