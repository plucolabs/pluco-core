#!/usr/bin/env bash
set -euo pipefail

# Read-only Base mainnet deploy preflight. Broadcasts nothing and spends
# nothing: validates the deploy config, reads chain id / gas price /
# deployer balance, and estimates the deploy cost from docs/GAS.md with
# headroom, failing loudly when the balance cannot cover it.
#
# Usage:
#   set -a && . ./.env && set +a
#   bash scripts/preflight-base.sh
# Env: BASE_RPC_URL and DEPLOYER_ADDRESS (the key itself is never read
#      or put in argv), plus the same optional config as
#      scripts/deploy-base.sh.
#
# Offline estimate check (no RPC, used by CI):
#   GAS_PRICE_WEI=1000000000 DEPLOYER_BALANCE_WEI=20000000000000000 \
#     bash scripts/preflight-base.sh --estimate-only

# Deployment gas from docs/GAS.md: ~10.52M core creation + wiring buffer;
# storefront adds ~3.24M + buffer. Re-measure after contract changes.
CORE_DEPLOY_GAS=11000000
STOREFRONT_DEPLOY_GAS=3400000
HEADROOM_PERCENT=125

fail() { echo "PREFLIGHT FAIL: $1" >&2; exit 1; }

is_uint() { [[ "$1" =~ ^[0-9]+$ ]]; }
is_address() { [[ "$1" =~ ^0x[0-9a-fA-F]{40}$ ]]; }
is_zero_address() { [[ "${1,,}" == "0x0000000000000000000000000000000000000000" ]]; }

check_bps() { # check_bps <name> <value> <cap> (python: no 64-bit overflow)
  is_uint "$2" || fail "$1 must be a non-negative integer, got: $2"
  python3 -c 'import sys; sys.exit(0 if int(sys.argv[1]) <= int(sys.argv[2]) else 1)' "$2" "$3" \
    || fail "$1=$2 exceeds cap $3"
}
check_uint_range() { # check_uint_range <name> <value> <min> <max>
  is_uint "$2" || fail "$1 must be a non-negative integer, got: $2"
  python3 -c 'import sys; v=int(sys.argv[1]); sys.exit(0 if int(sys.argv[2]) <= v <= int(sys.argv[3]) else 1)' \
    "$2" "$3" "$4" || fail "$1=$2 outside $3..$4"
}

# --- config validation (mirrors script/Deploy.s.sol, before any spend) ---
check_bps MARKETPLACE_FEE_BPS "${MARKETPLACE_FEE_BPS:-250}" 500
case "${DEPLOY_STOREFRONT:-false}" in
  true|false) ;;
  *) fail "DEPLOY_STOREFRONT must be true or false, got: ${DEPLOY_STOREFRONT}" ;;
esac
if [ "${DEPLOY_STOREFRONT:-false}" = "true" ]; then
  [ -n "${VOUCHER_SIGNER:-}" ] || fail "VOUCHER_SIGNER is required when DEPLOY_STOREFRONT=true"
  is_address "$VOUCHER_SIGNER" || fail "VOUCHER_SIGNER is not an address: $VOUCHER_SIGNER"
  is_zero_address "$VOUCHER_SIGNER" && fail "VOUCHER_SIGNER must not be the zero address"
  check_bps STOREFRONT_FEE_BPS "${STOREFRONT_FEE_BPS:-250}" 1000
  check_bps STOREFRONT_ROYALTY_BPS "${STOREFRONT_ROYALTY_BPS:-750}" 2000
  [ -n "${STOREFRONT_NAME-PLUCO Storefront}" ] || fail "STOREFRONT_NAME must not be blank"
  [ -n "${STOREFRONT_SYMBOL-PLUCO}" ] || fail "STOREFRONT_SYMBOL must not be blank"
  # Byte-length caps mirror the storefront constructor (128 / 32 bytes).
  name_bytes=$(printf %s "${STOREFRONT_NAME-PLUCO Storefront}" | wc -c)
  [ "$name_bytes" -le 128 ] || fail "STOREFRONT_NAME is $name_bytes bytes, cap is 128"
  symbol_bytes=$(printf %s "${STOREFRONT_SYMBOL-PLUCO}" | wc -c)
  [ "$symbol_bytes" -le 32 ] || fail "STOREFRONT_SYMBOL is $symbol_bytes bytes, cap is 32"
  check_uint_range STOREFRONT_MAX_SUPPLY "${STOREFRONT_MAX_SUPPLY:-10000}" 1 340282366920938463463374607431768211455
  check_uint_range STOREFRONT_MAX_RANGE_SIZE "${STOREFRONT_MAX_RANGE_SIZE:-200}" 1 1000
  python3 -c 'import sys; sys.exit(0 if int(sys.argv[1]) <= int(sys.argv[2]) else 1)' \
    "${STOREFRONT_MAX_RANGE_SIZE:-200}" "${STOREFRONT_MAX_SUPPLY:-10000}" \
    || fail "STOREFRONT_MAX_RANGE_SIZE exceeds STOREFRONT_MAX_SUPPLY"
fi
for name in OWNER TREASURY PAYMENT_TOKEN; do
  value="${!name:-}"
  if [ -n "$value" ]; then
    is_address "$value" || fail "$name is not an address: $value"
    if [ "$name" != "PAYMENT_TOKEN" ] && is_zero_address "$value"; then
      fail "$name must not be the zero address"
    fi
  fi
done

deploy_gas=$CORE_DEPLOY_GAS
[ "${DEPLOY_STOREFRONT:-false}" = "true" ] && deploy_gas=$((deploy_gas + STOREFRONT_DEPLOY_GAS))

report_estimate() { # report_estimate <gas-price-wei> <balance-wei>
  python3 - "$deploy_gas" "$1" "$2" "$HEADROOM_PERCENT" <<'PY'
import sys
gas, price, balance, headroom = (int(x) for x in sys.argv[1:5])
cost = gas * price
recommended = cost * headroom // 100
def eth(wei): return f"{wei / 10**18:.6f} ETH"
print(f"Estimated deploy gas:        {gas:,}")
print(f"Gas price:                   {price / 10**9:.4f} gwei")
print(f"Estimated cost:              {eth(cost)}")
print(f"Recommended balance (+{headroom - 100}%): {eth(recommended)}")
print(f"Deployer balance:            {eth(balance)}")
if balance < recommended:
    print(f"PREFLIGHT FAIL: balance is short by {eth(recommended - balance)} "
          f"against the recommended amount.", file=sys.stderr)
    sys.exit(1)
print("Balance covers the estimated deploy cost with headroom.")
PY
}

if [ "${1:-}" = "--estimate-only" ]; then
  is_uint "${GAS_PRICE_WEI:-}" || fail "GAS_PRICE_WEI (integer wei) is required with --estimate-only"
  is_uint "${DEPLOYER_BALANCE_WEI:-}" || fail "DEPLOYER_BALANCE_WEI (integer wei) is required with --estimate-only"
  report_estimate "$GAS_PRICE_WEI" "$DEPLOYER_BALANCE_WEI"
  echo "Preflight estimate check passed (offline; no RPC read)."
  exit 0
fi

for command in cast python3; do
  command -v "$command" >/dev/null 2>&1 || fail "$command is required."
done
[ -n "${BASE_RPC_URL:-}" ] || fail "BASE_RPC_URL is required."

deployer="${DEPLOYER_ADDRESS:-}"
[ -n "$deployer" ] || fail "Set DEPLOYER_ADDRESS so the balance can be checked (PRIVATE_KEY is never put in argv)."
is_address "$deployer" || fail "Deployer is not an address: $deployer"

chain_id="$(cast chain-id --rpc-url "$BASE_RPC_URL")"
[ "$chain_id" = "8453" ] || fail "Expected Base mainnet chain 8453, got $chain_id."
echo "Chain: Base mainnet (8453)"
echo "Deployer: $deployer"
echo "Owner: ${OWNER:-<deployer>}  Treasury: ${TREASURY:-<owner>}  Marketplace fee: ${MARKETPLACE_FEE_BPS:-250} bps"
echo "Storefront: ${DEPLOY_STOREFRONT:-false}"

if [ -n "${PAYMENT_TOKEN:-}" ] && ! is_zero_address "$PAYMENT_TOKEN"; then
  code="$(cast code "$PAYMENT_TOKEN" --rpc-url "$BASE_RPC_URL")"
  [ "$code" != "0x" ] && [ -n "$code" ] || fail "PAYMENT_TOKEN $PAYMENT_TOKEN has no code on Base."
  echo "Payment token has code: $PAYMENT_TOKEN"
fi

gas_price="$(cast gas-price --rpc-url "$BASE_RPC_URL" | awk '{print $1}')"
balance="$(cast balance "$deployer" --rpc-url "$BASE_RPC_URL" | awk '{print $1}')"
is_uint "$gas_price" || fail "Could not read a numeric gas price (got: $gas_price)."
is_uint "$balance" || fail "Could not read a numeric deployer balance (got: $balance)."
report_estimate "$gas_price" "$balance"
echo "Preflight passed. Nothing was broadcast. Next: bash scripts/deploy-base.sh"
