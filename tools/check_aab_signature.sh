#!/usr/bin/env bash
# Checks that an app bundle is signed, unchanged since, and signed with the key in the
# keystore. Prints the key's public fingerprint, which Google Play shows as well.
#
#   tools/check_aab_signature.sh AAB KEYSTORE ALIAS     (password in KEYSTORE_PASSWORD)
set -euo pipefail
aab="$1"; keystore="$2"; alias="$3"
fingerprint() { sed -n 's/^[[:space:]]*SHA256:[[:space:]]*//p' | head -n 1; }
wanted=$(keytool -list -v -keystore "$keystore" -alias "$alias" -storepass:env KEYSTORE_PASSWORD 2>/dev/null | fingerprint || true)
[ -n "$wanted" ] || { echo "::error::The upload key could not be read: wrong alias or password"; exit 1; }
# jarsigner says "jar is unsigned" with exit code 0, so its words are checked.
checked=$(LC_ALL=C jarsigner -verify "$aab" 2>&1 || true)
grep -q "jar verified" <<< "$checked" || { echo "::error::The AAB is not signed correctly"; echo "$checked" | tail -n 5; exit 1; }
found=$(keytool -printcert -jarfile "$aab" 2>/dev/null | fingerprint || true)
[ "$found" = "$wanted" ] || { echo "::error::The AAB is signed with another key ($found)"; exit 1; }
echo "::notice::The AAB is signed with the upload key. SHA-256: $found"
