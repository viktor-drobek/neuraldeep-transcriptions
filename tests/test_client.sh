#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
CLIENT="$ROOT/scripts/client.sh"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
[ -x "$CLIENT" ] || { echo 'client.sh must be executable' >&2; exit 1; }
"$CLIENT" --help >/dev/null
if NEURALDEEP_CONFIRM_BILLED=0 "$CLIENT" run transcribe --file /no/such.wav --minutes 1 --model gigaam-v3 --state "$TMP/state" --output "$TMP/out" >/dev/null 2>&1; then
  echo 'missing file must block' >&2; exit 1
fi
[ ! -e "$TMP/state" ] || { echo 'blocked input must not create state' >&2; exit 1; }
FAKE="$TMP/bin"; mkdir "$FAKE"
cat > "$FAKE/curl" <<'CURL'
#!/bin/sh
set -eu
url=""
for arg in "$@"; do url=$arg; done
case "$url" in
  */limits) printf '%s\n' '{"key":{"billing_mode":"wallet"},"wallet":{"balance_rub":100}}' ;;
  */wallet-prices) printf '%s\n' '{"prices":[{"model":"gigaam-v3","billing":"minute","premium":false,"rub_per_min":0.25}]}' ;;
  */audio/transcriptions) echo 'POST must not be used by check' >&2; exit 99 ;;
  *) echo "unexpected URL: $url" >&2; exit 98 ;;
esac
CURL
chmod +x "$FAKE/curl"
PATH="$FAKE:$PATH" NEURALDEEP_TRANSCRIPTIONS_API_KEY=test-key "$CLIENT" check transcribe --minutes 68 >"$TMP/quote"
jq -e '.status == "wallet_approval_required" and .estimate_rub == 17 and .balance_rub == 100' "$TMP/quote" >/dev/null
cat > "$FAKE/curl" <<'CURL'
#!/bin/sh
set -eu
url=""; for arg in "$@"; do url=$arg; done
case "$url" in
  */limits) printf '%s\n' '{"key":{"billing_mode":"subscription"}}' ;;
  */wallet-prices) printf '%s\n' '{"prices":[]}' ;;
  *) echo "unexpected URL: $url" >&2; exit 98 ;;
esac
CURL
chmod +x "$FAKE/curl"
set +e
PATH="$FAKE:$PATH" NEURALDEEP_TRANSCRIPTIONS_API_KEY=test-key "$CLIENT" check transcribe --minutes 68 >"$TMP/subscription"
rc=$?
set -e
[ "$rc" -eq 1 ] || { echo "subscription block must exit 1, got $rc" >&2; exit 1; }
[ "$(jq -r '.status' "$TMP/subscription")" = blocked ] || exit 1
echo 'transcriptions shell tests: OK'
