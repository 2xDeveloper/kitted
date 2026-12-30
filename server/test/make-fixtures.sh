# Makes test/fixtures.json: a throwaway certificate chain shaped like Apple's, plus real and bad
# certificates from Apple's own library tests. Run once. Nothing here is secret or used in production.
#   bash test/make-fixtures.sh <path to Apple's jws_verification.test.ts>
#   https://github.com/apple/app-store-server-library-node/blob/main/tests/unit-tests/jws_verification.test.ts
set -eu
export MSYS_NO_PATHCONV=1
APPLE_TESTS=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
HERE=$(cd "$(dirname "$0")" && pwd)
W=$(mktemp -d)
cd "$W"

ca() { printf 'basicConstraints=critical,CA:TRUE\n%s\n' "$1" > ext; }
leaf() { printf 'basicConstraints=critical,CA:FALSE\n%s\n' "$1" > ext; }
pem2b64() { openssl x509 -in "$1" -outform der | base64 -w0; }

openssl ecparam -name secp384r1 -genkey -noout -out root.key
openssl req -x509 -new -key root.key -sha384 -days 7300 -subj "/CN=Kitted Test Root" -addext "basicConstraints=critical,CA:TRUE" -out root.pem

openssl ecparam -name secp384r1 -genkey -noout -out mid.key
openssl req -new -key mid.key -subj "/CN=Kitted Test Intermediate" -out mid.csr
ca "1.2.840.113635.100.6.2.1=ASN1:NULL"
openssl x509 -req -in mid.csr -CA root.pem -CAkey root.key -CAcreateserial -sha384 -days 7300 -extfile ext -out mid.pem 2>/dev/null

openssl ecparam -name prime256v1 -genkey -noout -out leaf.key
openssl req -new -key leaf.key -subj "/CN=Kitted Test Signing" -out leaf.csr
leaf "1.2.840.113635.100.6.11.1=ASN1:NULL"
openssl x509 -req -in leaf.csr -CA mid.pem -CAkey mid.key -CAcreateserial -sha384 -days 7300 -extfile ext -out leaf.pem 2>/dev/null

# Same chain, but the signing certificate lacks Apple's marker.
leaf "subjectKeyIdentifier=hash"
openssl x509 -req -in leaf.csr -CA mid.pem -CAkey mid.key -CAcreateserial -sha384 -days 7300 -extfile ext -out leaf-unmarked.pem 2>/dev/null

openssl pkcs8 -topk8 -nocrypt -in leaf.key -outform der -out leaf.pk8

apple() { grep -E "^const $1 = " "$APPLE_TESTS" | sed -E 's/^[^"]*"([^"]*)".*/\1/'; }

cat > "$HERE/fixtures.json" <<EOF
{
  "test": {
    "leaf": "$(pem2b64 leaf.pem)",
    "leafUnmarked": "$(pem2b64 leaf-unmarked.pem)",
    "intermediate": "$(pem2b64 mid.pem)",
    "root": "$(pem2b64 root.pem)",
    "rootSha256": "$(openssl x509 -in root.pem -outform der | sha256sum | cut -d' ' -f1)",
    "leafKey": "$(base64 -w0 leaf.pk8)"
  },
  "appleReal": {
    "leaf": "$(apple REAL_APPLE_SIGNING_CERTIFICATE_BASE64_ENCODED)",
    "intermediate": "$(apple REAL_APPLE_INTERMEDIATE_BASE64_ENCODED)",
    "root": "$(apple REAL_APPLE_ROOT_BASE64_ENCODED)",
    "effectiveDate": 1761962975000
  },
  "appleVectors": {
    "root": "$(apple ROOT_CA_BASE64_ENCODED)",
    "intermediate": "$(apple INTERMEDIATE_CA_BASE64_ENCODED)",
    "leaf": "$(apple LEAF_CERT_BASE64_ENCODED)",
    "intermediateBadMarker": "$(apple INTERMEDIATE_CA_INVALID_OID_BASE64_ENCODED)",
    "leafForBadIntermediate": "$(apple LEAF_CERT_FOR_INTERMEDIATE_CA_INVALID_OID_BASE64_ENCODED)",
    "leafBadMarker": "$(apple LEAF_CERT_INVALID_OID_BASE64_ENCODED)"
  }
}
EOF
rm -rf "$W"
echo "wrote $HERE/fixtures.json"
