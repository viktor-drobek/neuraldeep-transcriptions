#!/bin/sh
set -eu
BASE=${NEURALDEEP_BASE_URL:-https://api.neuraldeep.ru/v1}
KEY=${NEURALDEEP_TRANSCRIPTIONS_API_KEY:-${NEURALDEEP_API_KEY:-}}
TIMEOUT=${HTTP_TIMEOUT:-300}
HUB=${NEURALDEEP_HUB_URL:-https://api.neuraldeep.ru/v1}
PRICES=https://neuraldeep.ru/api/public/wallet-prices
STATE=job-state.json
OUTPUT=result.json
MODEL=gigaam-v3
FILE=
MINUTES=0
WALLET_LIMIT=
COMMAND=help
err(){ printf '%s\n' "{\"status\":\"blocked\",\"errors\":[\"$1\"]}"; exit 1; }
usage(){ echo 'Usage: client.sh check|run transcribe --file FILE --minutes N --model MODEL [--wallet-limit RUB] --state STATE --output OUTPUT'; }
need_tools(){ command -v curl >/dev/null 2>&1 || err 'curl is required'; command -v jq >/dev/null 2>&1 || err 'jq is required'; }
need_key(){ [ -n "$KEY" ] || err 'missing credential'; }
get_json(){ curl --fail-with-body --silent --show-error --connect-timeout 30 --max-time "$TIMEOUT" -H "Authorization: Bearer $KEY" "$1"; }
write_state(){ tmp="$1.tmp.$$"; umask 077; printf '%s\n' "$2" >"$tmp" && mv -f "$tmp" "$1"; }
check(){
  need_key; [ "$MINUTES" -gt 0 ] 2>/dev/null || err '--minutes must be positive'
  limits=$(get_json "$HUB/limits") || err 'limits preflight failed; no billed request was sent'
  prices=$(get_json "$PRICES") || err 'price preflight failed; no billed request was sent'
  mode=$(printf '%s' "$limits" | jq -r '.key.billing_mode // empty')
  case "$mode" in
    subscription)
      printf '%s\n' '{"status":"blocked","billing":"subscription","errors":["subscription transcription quota endpoint is unverified; no billed request was sent"]}'
      exit 1;;
    wallet) :;;
    *) err 'unrecognized billing mode; no billed request was sent';;
  esac
  rate=$(printf '%s' "$prices" | jq -r --arg model "$MODEL" '[.prices[]|select(.model==$model and .billing=="minute" and .premium==false)|.rub_per_min][0] // empty') || err 'invalid price response; no billed request was sent'
  balance=$(printf '%s' "$limits" | jq -r '.wallet.balance_rub // empty') || err 'invalid limits response; no billed request was sent'
  case "$rate" in ''|*[!0-9.]*|.*|*.*.*) err 'missing or invalid model price; no billed request was sent';; esac
  case "$balance" in ''|*[!0-9.]*|.*|*.*.*) err 'missing or invalid wallet balance; no billed request was sent';; esac
  jq -n --argjson minutes "$MINUTES" --argjson rate "$rate" --argjson balance "$balance" --arg model "$MODEL" '
    ($minutes * $rate * 100 | ceil / 100) as $estimate |
    if $estimate > $balance then
      {status:"blocked",billing:"wallet",model:$model,minutes:$minutes,rate_rub_per_min:$rate,balance_rub:$balance,estimate_rub:$estimate,errors:["wallet balance is below estimated cost"]}
    else
      {status:"wallet_approval_required",billing:"wallet",model:$model,minutes:$minutes,rate_rub_per_min:$rate,balance_rub:$balance,estimate_rub:$estimate}
    end'
  exit 0
}
run_job(){
  need_key; [ -n "$FILE" ] && [ -f "$FILE" ] || err 'regular --file is required'; [ "$MINUTES" -gt 0 ] 2>/dev/null || err '--minutes must be positive';
  [ -n "$WALLET_LIMIT" ] || err 'wallet approval is required'; [ "${NEURALDEEP_CONFIRM_BILLED:-0}" = 1 ] || err 'set NEURALDEEP_CONFIRM_BILLED=1 after reviewing the quote';
  [ ! -e "$STATE" ] || err 'state exists; reconcile before retrying';
  write_state "$STATE" '{"status":"reconciliation_required","provider_job_id":null}'
  response=$(mktemp); trap 'rm -f "$response"' EXIT
  if ! curl --fail-with-body --silent --show-error --connect-timeout 30 --max-time "$TIMEOUT" -H "Authorization: Bearer $KEY" -F "file=@$FILE" -F "model=$MODEL" "$BASE/audio/transcriptions" -o "$response"; then
    write_state "$STATE" '{"status":"reconciliation_required","provider_job_id":null}'
    err 'request outcome is unknown; inspect provider before retrying'
  fi
  jq -e 'type=="object" and ((.text|type)=="string" or (.segments|type)=="array")' "$response" >/dev/null || err 'invalid transcription result schema'
  cp "$response" "$OUTPUT"
  write_state "$STATE" '{"status":"completed","provider_job_id":null}'
  cat "$OUTPUT"
}
need_tools
while [ $# -gt 0 ]; do case $1 in check|run) COMMAND=$1; shift;; transcribe) shift;; --file) FILE=$2; shift 2;; --minutes) MINUTES=$2; shift 2;; --model) case $2 in gigaam-v3|whisper-1|whisper-podlodka-turbo) MODEL=$2;; *) err 'unsupported model';; esac; shift 2;; --wallet-limit) WALLET_LIMIT=$2; shift 2;; --state) STATE=$2; shift 2;; --output) OUTPUT=$2; shift 2;; --timeout) TIMEOUT=$2; shift 2;; -h|--help) usage; exit 0;; *) err "unknown option: $1";; esac; done
case $COMMAND in help) usage;; check) check;; run) run_job;; esac
