#!/usr/bin/env bash

# Print the supported options for both help requests and argument errors.
usage() {
    echo "Usage: $0 [--name HOSTNAME] [--details | --output FILE] [--reregister]"
}

# Default to this machine's hostname; optional flags select the lookup name and
# where (if anywhere) to print the full report.
name=$(hostname 2>/dev/null) || { echo "ERROR: Could not determine the hostname."; exit 1; }
details=false
output=
reregister=false
while (($#)); do
    case $1 in
        --name|--output)
            if (($# < 2)) || [[ -z $2 ]]; then
                echo "ERROR: $1 requires a value."
                usage
                exit 2
            fi
            if [[ $1 == --name ]]; then name=$2; else output=$2; fi
            shift 2
            ;;
        --details) details=true; shift ;;
        --reregister) reregister=true; shift ;;
        --help) usage; exit 0 ;;
        *) echo "ERROR: Unknown option: $1"; usage; exit 2 ;;
    esac
done

# Restrict names to DNS hostname characters before passing them to dig.
if [[ ! $name =~ ^[a-zA-Z0-9_.-]+$ || $name == -* ]]; then
    echo "ERROR: Invalid hostname: $name"
    exit 2
fi
if $details && [[ -n $output ]]; then
    echo "ERROR: Use either --details or --output, not both."
    exit 2
fi

# Print registration guidance on every exit path, but never execute it.
if $reregister; then
    trap 'echo "To request DHCP/DNS registration where supported, run:"; echo "  sudo dhclient -v <interface>"' EXIT
fi

for command in ip dig; do
    if ! command -v "$command" >/dev/null 2>&1; then
        echo "ERROR: Required command not found: $command"
        exit 1
    fi
done

# Expand IPv6 addresses so equivalent compressed representations compare equally.
normalize_ip() {
    local address=${1,,} left right part missing
    local -a before=() after=() words=()
    if [[ $address != *:* ]]; then
        printf '%s\n' "$address"
        return
    fi
    if [[ $address == *::* ]]; then
        left=${address%%::*}
        right=${address#*::}
        [[ -z $left ]] || IFS=: read -r -a before <<< "$left"
        [[ -z $right ]] || IFS=: read -r -a after <<< "$right"
        words=("${before[@]}")
        missing=$((8 - ${#before[@]} - ${#after[@]}))
        while ((missing-- > 0)); do words+=(0); done
        words+=("${after[@]}")
    else
        IFS=: read -r -a words <<< "$address"
    fi
    for part in "${words[@]}"; do
        printf '%x:' "$((16#$part))"
    done
    printf '\n'
}

# Read assigned global-scope addresses, excluding unusable or non-routable ones
# even if an interface reports an unusual scope.
if ! addresses=$(ip -o address show scope global 2>&1); then
    echo "ERROR: Could not enumerate local IP addresses: $addresses"
    exit 1
fi
local_ips=()
local_addresses=$(awk '
    ($3 == "inet" || $3 == "inet6") && !/(^| )(tentative|dadfailed)( |$)/ {
        split($4, a, "/")
        ip = tolower(a[1])
        if (ip !~ /^127\./ && ip !~ /^169\.254\./ &&
            ip !~ /^fe[89ab][0-9a-f]:/ && ip != "::1" && ip != "::" && ip != "0.0.0.0")
            print a[1]
    }' <<< "$addresses")
while read -r address; do
    [[ -n $address ]] && local_ips+=("$(normalize_ip "$address")")
done <<< "$local_addresses"

if ((${#local_ips[@]} == 0)); then
    echo "ERROR: No local global-scope IP addresses found."
    exit 1
fi

# Query both address families. Follow CNAMEs with a bounded chain to prevent
# loops, and honor the host's configured DNS search domains for short names.
dns_ips=()
errors=()
status=0
for type in A AAAA; do
    query=$name
    for ((depth = 0; depth < 16; depth++)); do
        if ! answer=$(dig +search +noall +comments +answer "$query" "$type" 2>&1) ||
            [[ $answer != *"status: NOERROR,"* && $answer != *"status: NXDOMAIN,"* ]]; then
            errors+=("ERROR: DNS lookup for $query ($type) failed: $answer")
            status=1
            break
        fi
        records=$(awk -v type="$type" '$4 == type {print $5}' <<< "$answer")
        if [[ -n $records ]]; then
            while read -r address; do dns_ips+=("$address"); done <<< "$records"
            break
        fi
        target=$(awk '$4 == "CNAME" {target=$5} END {print target}' <<< "$answer")
        [[ -n $target ]] || break
        if [[ ! $target =~ ^[a-zA-Z0-9_.-]+$ || $target == -* ]]; then
            errors+=("ERROR: Invalid DNS alias target for $query: $target")
            status=1
            break
        fi
        query=$target
    done
    if ((depth == 16)); then
        errors+=("ERROR: DNS alias chain for $name ($type) is too long or contains a loop.")
        status=1
    fi
    ((status == 0)) || break
done

if ((status == 0 && ${#dns_ips[@]} == 0)); then
    errors+=("ERROR: DNS returned no A or AAAA addresses for $name.")
    status=1
fi
# Every returned DNS address must be assigned locally; extra local addresses
# without DNS records are permitted.
for address in "${dns_ips[@]}"; do
    normalized=$(normalize_ip "$address")
    found=false
    for local_ip in "${local_ips[@]}"; do
        if [[ $normalized == "$local_ip" ]]; then found=true; break; fi
    done
    if ! $found; then
        errors+=("ERROR: DNS address $address for $name is not a local IP address.")
        status=1
    fi
done
if ((${#errors[@]})); then printf '%s\n' "${errors[@]}"; fi

# Keep diagnostic errors on stdout even when the detailed report goes to a file.
report() {
    printf 'Hostname: %s\n' "$name"
    printf 'Local IP addresses:\n'
    while read -r address; do printf '  %s\n' "$address"; done <<< "$local_addresses"
    printf 'DNS IP addresses:\n'
    if ((${#dns_ips[@]})); then printf '  %s\n' "${dns_ips[@]}"; else echo "  (none)"; fi
    if [[ -n $output ]] && ((${#errors[@]})); then printf '%s\n' "${errors[@]}"; fi
    if ((status == 0)); then echo "Result: OK"; else echo "Result: ERROR"; fi
}

if $details; then
    report
elif [[ -n $output ]]; then
    if ! report 2>/dev/null > "$output"; then
        echo "ERROR: Could not write details to $output."
        status=1
    fi
fi
exit "$status"
