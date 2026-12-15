#!/usr/bin/env bash
# Prints the SHA-1 of the "Apple Development" identity for team MJ53Q33F9P, or "-" for an
# ad hoc signature when none is in the keychain. Set SIGNING_TEAM to use another team.
set -uo pipefail
team="${SIGNING_TEAM:-MJ53Q33F9P}"
while read -r hash name; do
    subject="$(security find-certificate -c "$name" -p 2>/dev/null | openssl x509 -noout -subject 2>/dev/null || true)"
    if [[ "$subject" == *"OU=$team"* ]]; then
        echo "$hash"
        exit 0
    fi
done < <(security find-identity -v -p codesigning 2>/dev/null \
    | sed -n 's/^ *[0-9]*) \([0-9A-F]\{40\}\) "\(Apple Development[^"]*\)".*/\1 \2/p')
echo "-"
