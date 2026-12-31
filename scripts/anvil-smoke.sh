#!/usr/bin/env bash
set -euo pipefail

# Free local deploy smoke test. No mainnet, no real funds, no spend:
#   Phase A (anvil chain 31337): LocalSeed deploys + launches + lists.
#   Phase B (anvil chain 8453):  the real Deploy script broadcasts the
#     whole system (storefront included) against a local chain that
#     reports Base's chain id, then wiring/fees/ownership are asserted
#     and a factory launch is exercised end to end.
# Any failure is fatal (non-zero exit). Requires forge, cast, anvil.
#
# The private key below is anvil's well-known public test account #0.
# It must never hold real funds or be used outside a local chain.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

for command in forge cast anvil; do
  command -v "$command" >/dev/null 2>&1 || { echo "FATAL: $command is required for the anvil smoke test." >&2; exit 1; }
done

PORT="${ANVIL_PORT:-18545}"
RPC_URL="http://127.0.0.1:$PORT"
TEST_PK="0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80"
TEST_ADDR="0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266"
SIGNER_ADDR="0x70997970C51812dc3A010C7d01b50e0d17dc79C8"

ANVIL_PID=""
stop_anvil() {
  if [ -n "$ANVIL_PID" ]; then
    kill "$ANVIL_PID" 2>/dev/null || true
    wait "$ANVIL_PID" 2>/dev/null || true
    ANVIL_PID=""
  fi
}
trap stop_anvil EXIT

start_anvil() {
  local chain_id="$1"
  stop_anvil
  anvil --port "$PORT" --chain-id "$chain_id" --silent &
  ANVIL_PID=$!
  for _ in $(seq 1 50); do
    if [ "$(cast chain-id --rpc-url "$RPC_URL" 2>/dev/null || true)" = "$chain_id" ]; then
      return 0
    fi
    sleep 0.2
  done
  echo "FATAL: anvil did not come up on $RPC_URL with chain id $chain_id." >&2
  exit 1
}

assert_eq() {
  local label="$1" actual="$2" expected="$3"
  if [ "${actual,,}" != "${expected,,}" ]; then
    echo "FATAL: $label mismatch: expected $expected, got $actual." >&2
    exit 1
  fi
  echo "ok: $label = $actual"
}

log_value() { # log_value <output> <key>
  printf '%s\n' "$1" | awk -v key="$2" '$1 == key { print $2 }' | tail -n 1
}

forge build >/dev/null

echo "== Phase A: LocalSeed on anvil (chain 31337) =="
start_anvil 31337
seed_output="$(DEPLOYER_KEY="$TEST_PK" forge script script/LocalSeed.s.sol:LocalSeed \
  --rpc-url "$RPC_URL" --broadcast 2>&1)"
printf '%s\n' "$seed_output" | grep -E '^(registry|marketplace|factory|collection) ' || true
seed_registry="$(log_value "$seed_output" registry)"
seed_market="$(log_value "$seed_output" marketplace)"
seed_collection="$(log_value "$seed_output" collection)"
[ -n "$seed_registry" ] && [ -n "$seed_market" ] && [ -n "$seed_collection" ] || {
  echo "FATAL: could not parse LocalSeed addresses." >&2; exit 1;
}
assert_eq "seed registry collectionCount" \
  "$(cast call "$seed_registry" 'collectionCount()(uint256)' --rpc-url "$RPC_URL")" "1"
assert_eq "seed registry isActive(collection)" \
  "$(cast call "$seed_registry" 'isActive(address)(bool)' "$seed_collection" --rpc-url "$RPC_URL")" "true"
assert_eq "seed marketplace listingCount" \
  "$(cast call "$seed_market" 'listingCount()(uint256)' --rpc-url "$RPC_URL")" "1"

echo "== Phase B: Deploy script on anvil reporting chain 8453 (local simulation, no spend) =="
start_anvil 8453
deploy_output="$(
  env -u PAYMENT_TOKEN -u MARKETPLACE_FEE_BPS -u STOREFRONT_NAME -u STOREFRONT_SYMBOL \
    PRIVATE_KEY="$TEST_PK" OWNER="$TEST_ADDR" TREASURY="$TEST_ADDR" \
    DEPLOY_STOREFRONT=true VOUCHER_SIGNER="$SIGNER_ADDR" WRITE_MANIFEST=false \
    forge script script/Deploy.s.sol:Deploy --rpc-url "$RPC_URL" --broadcast 2>&1
)"
printf '%s\n' "$deploy_output" | grep -E '^(chainId|deployer|owner|registry|marketplace|factory|creatorAttestation|storefront) ' || true
registry="$(log_value "$deploy_output" registry)"
marketplace="$(log_value "$deploy_output" marketplace)"
factory="$(log_value "$deploy_output" factory)"
attestation="$(log_value "$deploy_output" creatorAttestation)"
storefront="$(log_value "$deploy_output" storefront)"
for value in "$registry" "$marketplace" "$factory" "$attestation" "$storefront"; do
  [ -n "$value" ] || { echo "FATAL: could not parse Deploy addresses." >&2; exit 1; }
done

assert_eq "registry owner" "$(cast call "$registry" 'owner()(address)' --rpc-url "$RPC_URL")" "$TEST_ADDR"
assert_eq "marketplace owner" "$(cast call "$marketplace" 'owner()(address)' --rpc-url "$RPC_URL")" "$TEST_ADDR"
assert_eq "factory owner" "$(cast call "$factory" 'owner()(address)' --rpc-url "$RPC_URL")" "$TEST_ADDR"
assert_eq "storefront owner" "$(cast call "$storefront" 'owner()(address)' --rpc-url "$RPC_URL")" "$TEST_ADDR"
assert_eq "marketplace treasury" "$(cast call "$marketplace" 'treasury()(address)' --rpc-url "$RPC_URL")" "$TEST_ADDR"
assert_eq "marketplace registry" "$(cast call "$marketplace" 'registry()(address)' --rpc-url "$RPC_URL")" "$registry"
assert_eq "factory registrar" \
  "$(cast call "$registry" 'registrars(address)(bool)' "$factory" --rpc-url "$RPC_URL")" "true"
assert_eq "marketplace feeBps (2.5%)" \
  "$(cast call "$marketplace" 'feeBps()(uint96)' --rpc-url "$RPC_URL" | awk '{print $1}')" "250"
assert_eq "factory feeBps (2.5%)" \
  "$(cast call "$factory" 'feeBps()(uint96)' --rpc-url "$RPC_URL" | awk '{print $1}')" "250"
assert_eq "storefront feeBps (2.5%)" \
  "$(cast call "$storefront" 'feeBps()(uint96)' --rpc-url "$RPC_URL" | awk '{print $1}')" "250"
assert_eq "storefront voucherSigner" \
  "$(cast call "$storefront" 'voucherSigner()(address)' --rpc-url "$RPC_URL")" "$SIGNER_ADDR"
assert_eq "marketplace paused" "$(cast call "$marketplace" 'paused()(bool)' --rpc-url "$RPC_URL")" "false"
[ "$(cast code "$attestation" --rpc-url "$RPC_URL")" != "0x" ] || {
  echo "FATAL: no code at creatorAttestation $attestation." >&2; exit 1;
}
echo "ok: creatorAttestation has code"

echo "== Phase B2: factory launch against the simulated deployment =="
cast send "$factory" 'create(string,string,uint96,string)' "Smoke" "SMK" 750 "ipfs://smoke-1" \
  --private-key "$TEST_PK" --rpc-url "$RPC_URL" >/dev/null
launched="$(cast call "$factory" 'collections(uint256)(address)' 0 --rpc-url "$RPC_URL")"
assert_eq "launched collection registered+active" \
  "$(cast call "$registry" 'isActive(address)(bool)' "$launched" --rpc-url "$RPC_URL")" "true"
assert_eq "launched collection artist" \
  "$(cast call "$registry" 'artistOf(address)(address)' "$launched" --rpc-url "$RPC_URL")" "$TEST_ADDR"
assert_eq "launched collection feeBps (immutable 2.5%)" \
  "$(cast call "$launched" 'feeBps()(uint96)' --rpc-url "$RPC_URL" | awk '{print $1}')" "250"
assert_eq "launched collection treasury" \
  "$(cast call "$launched" 'treasury()(address)' --rpc-url "$RPC_URL")" "$TEST_ADDR"

echo "Anvil smoke passed: seed, full deploy simulation, wiring, fees and factory launch verified locally."
