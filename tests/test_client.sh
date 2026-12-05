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
if "$CLIENT" check --minutes 1 >/dev/null 2>&1; then
  echo 'subscription preflight must remain blocked' >&2; exit 1
fi
echo 'transcriptions shell tests: OK'
