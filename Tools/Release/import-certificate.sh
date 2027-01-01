#!/bin/bash -e
# Puts the release certificate in a keychain of its own and prints the
# settings build.sh needs:
#
#   Tools/Release/import-certificate.sh <new keychain> < release-signing.pem
#
# The certificate is self-signed. macOS ties the Accessibility permission to
# it, so every release has to be signed with the same one: with a new
# certificate, everyone has to grant the permission again.
#
# codesign only finds the certificate if the keychain is on the search list.
# On GitHub this script adds it; it leaves the list on your own Mac alone.

KEYCHAIN=$1
if [[ -z $KEYCHAIN || -e $KEYCHAIN ]]; then
    echo "usage: Tools/Release/import-certificate.sh <path for a new keychain> < release-signing.pem" >&2
    exit 2
fi

umask 077
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
cat > "$WORK/signing.pem"

# Only used on this machine, to pass the key along and lock the keychain.
PASSWORD=$(/usr/bin/openssl rand -hex 24)
/usr/bin/openssl pkcs12 -export -in "$WORK/signing.pem" -out "$WORK/signing.p12" \
    -name "LinearMouse Glide" -passout "pass:$PASSWORD"

{
    security create-keychain -p "$PASSWORD" "$KEYCHAIN"
    security set-keychain-settings -lut 21600 "$KEYCHAIN"
    security unlock-keychain -p "$PASSWORD" "$KEYCHAIN"
    security import "$WORK/signing.p12" -k "$KEYCHAIN" -f pkcs12 -P "$PASSWORD" -T /usr/bin/codesign
    # Lets codesign use the key without asking.
    security set-key-partition-list -S apple-tool:,apple: -s -k "$PASSWORD" "$KEYCHAIN"
    if [[ -n $GITHUB_ACTIONS ]]; then
        security list-keychains -d user -s "$KEYCHAIN" login.keychain-db
    fi
} > /dev/null

IDENTITY=$(/usr/bin/openssl x509 -in "$WORK/signing.pem" -noout -fingerprint -sha1 | sed 's/.*=//; s/://g')
echo "GLIDE_SIGNING_KEYCHAIN=$KEYCHAIN"
echo "GLIDE_SIGNING_IDENTITY=$IDENTITY"
