#!/usr/bin/env bash
set -euo pipefail

# Verify a unified Pluco deployment (deployments/base.json, written by
# script/Deploy.s.sol or scripts/write-manifest.mjs) against Base mainnet:
# runtime bytecode vs local artifacts, ownership, treasury, fee and the
# factory's registrar wiring. The storefront is optional in the manifest
# (null/absent = not deployed) and is only checked when present.
#
# Usage: bash scripts/verify-deployment.sh [manifest-path]
# Env:   BASE_RPC_URL (default https://mainnet.base.org)
#        EXPECTED_MARKETPLACE_FEE_BPS / EXPECTED_FACTORY_FEE_BPS /
#        EXPECTED_STOREFRONT_FEE_BPS: exact fees to assert (default 250 =
#        2.5% each; override if the owner legitimately changed a fee
#        after deployment). PAYMENT_TOKEN: if set, assert it is
#        whitelisted on the marketplace.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MANIFEST="${1:-$ROOT_DIR/deployments/base.json}"
RPC_URL="${BASE_RPC_URL:-https://mainnet.base.org}"

for command in forge cast jq python3; do
  command -v "$command" >/dev/null 2>&1 || { echo "$command is required." >&2; exit 1; }
done
[[ -f "$MANIFEST" ]] || { echo "Deployment manifest not found: $MANIFEST" >&2; exit 1; }

cd "$ROOT_DIR"
forge build --force >/dev/null

chain_id="$(cast chain-id --rpc-url "$RPC_URL")"
[[ "$chain_id" == "8453" ]] || { echo "Expected Base chain 8453, received $chain_id." >&2; exit 1; }

manifest_value() { jq -er "$1" "$MANIFEST"; }
manifest_optional() { jq -r "$1 // empty" "$MANIFEST"; }

manifest_chain="$(manifest_value '.chainId')"
[[ "$manifest_chain" == "8453" ]] || {
  echo "Manifest chainId must be 8453 (Base mainnet), received $manifest_chain." >&2
  exit 1
}
owner="$(manifest_value '.owner')"
treasury="$(manifest_value '.treasury')"
registry="$(manifest_value '.contracts.registry')"
marketplace="$(manifest_value '.contracts.marketplace')"
factory="$(manifest_value '.contracts.factory')"
attestation="$(manifest_value '.contracts.creatorAttestation')"
storefront="$(manifest_optional '.contracts.storefront')"

assert_equal() {
  local label="$1" actual="$2" expected="$3"
  [[ "${actual,,}" == "${expected,,}" ]] || {
    echo "$label mismatch: expected $expected, received $actual" >&2
    exit 1
  }
  echo "Verified $label: $actual"
}

verify_bytecode() {
  local label="$1" address="$2" artifact="$3"
  local code
  code="$(cast code "$address" --rpc-url "$RPC_URL")"
  [[ "$code" != "0x" && -n "$code" ]] || { echo "No runtime code at $label $address." >&2; exit 1; }
  python3 "$ROOT_DIR/scripts/verify-runtime-bytecode.py" "$artifact" "$code" "$label"
}

verify_bytecode "registry" "$registry" "$ROOT_DIR/out/PlucoRegistry.sol/PlucoRegistry.json"
verify_bytecode "marketplace" "$marketplace" "$ROOT_DIR/out/PlucoMarketplace.sol/PlucoMarketplace.json"
verify_bytecode "factory" "$factory" "$ROOT_DIR/out/PlucoFactory.sol/PlucoFactory.json"
verify_bytecode "creatorAttestation" "$attestation" \
  "$ROOT_DIR/out/PlucoCreatorAttestation.sol/PlucoCreatorAttestation.json"
if [[ -n "$storefront" ]]; then
  verify_bytecode "storefront" "$storefront" "$ROOT_DIR/out/PlucoStorefront.sol/PlucoStorefront.json"
else
  echo "Storefront not in manifest (optional); skipped."
fi

assert_equal "registry owner" "$(cast call "$registry" "owner()(address)" --rpc-url "$RPC_URL")" "$owner"
assert_equal "marketplace owner" "$(cast call "$marketplace" "owner()(address)" --rpc-url "$RPC_URL")" "$owner"
assert_equal "factory owner" "$(cast call "$factory" "owner()(address)" --rpc-url "$RPC_URL")" "$owner"
assert_equal "marketplace registry" \
  "$(cast call "$marketplace" "registry()(address)" --rpc-url "$RPC_URL")" "$registry"
assert_equal "marketplace treasury" \
  "$(cast call "$marketplace" "treasury()(address)" --rpc-url "$RPC_URL")" "$treasury"
assert_equal "factory registry" "$(cast call "$factory" "registry()(address)" --rpc-url "$RPC_URL")" "$registry"
assert_equal "factory treasury" "$(cast call "$factory" "treasury()(address)" --rpc-url "$RPC_URL")" "$treasury"

registrar="$(cast call "$registry" "registrars(address)(bool)" "$factory" --rpc-url "$RPC_URL")"
[[ "$registrar" == "true" ]] || { echo "Factory is not an authorized registrar on the registry." >&2; exit 1; }
echo "Verified factory is an authorized registry registrar."

fee="$(cast call "$marketplace" "feeBps()(uint96)" --rpc-url "$RPC_URL" | awk '{print $1}')"
expected_fee="${EXPECTED_MARKETPLACE_FEE_BPS:-250}"
echo "Marketplace fee: $fee bps (expected $expected_fee, cap 500)."
(( fee <= 500 )) || { echo "Marketplace fee above cap." >&2; exit 1; }
[[ "$fee" == "$expected_fee" ]] || {
  echo "Marketplace fee mismatch: expected $expected_fee bps, received $fee. Set EXPECTED_MARKETPLACE_FEE_BPS if the owner changed it after deployment." >&2
  exit 1
}

factory_fee="$(cast call "$factory" "feeBps()(uint96)" --rpc-url "$RPC_URL" | awk '{print $1}')"
expected_factory_fee="${EXPECTED_FACTORY_FEE_BPS:-250}"
echo "Factory primary-mint fee for new collections: $factory_fee bps (expected $expected_factory_fee, cap 1000)."
(( factory_fee <= 1000 )) || { echo "Factory fee above cap." >&2; exit 1; }
[[ "$factory_fee" == "$expected_factory_fee" ]] || {
  echo "Factory fee mismatch: expected $expected_factory_fee bps, received $factory_fee. Set EXPECTED_FACTORY_FEE_BPS if the owner changed it after deployment." >&2
  exit 1
}

paused="$(cast call "$marketplace" "paused()(bool)" --rpc-url "$RPC_URL")"
[[ "$paused" == "false" ]] || { echo "Marketplace is paused; a fresh deployment must not be." >&2; exit 1; }
echo "Verified marketplace is not paused."

if [[ -n "${PAYMENT_TOKEN:-}" ]]; then
  allowed="$(cast call "$marketplace" "allowedPaymentTokens(address)(bool)" "$PAYMENT_TOKEN" --rpc-url "$RPC_URL")"
  [[ "$allowed" == "true" ]] || { echo "PAYMENT_TOKEN $PAYMENT_TOKEN is not whitelisted on the marketplace." >&2; exit 1; }
  echo "Verified payment token is whitelisted: $PAYMENT_TOKEN"
fi

if [[ -n "$storefront" ]]; then
  assert_equal "storefront owner" "$(cast call "$storefront" "owner()(address)" --rpc-url "$RPC_URL")" "$owner"
  assert_equal "storefront treasury" \
    "$(cast call "$storefront" "treasury()(address)" --rpc-url "$RPC_URL")" "$treasury"
  storefront_fee="$(cast call "$storefront" "feeBps()(uint96)" --rpc-url "$RPC_URL" | awk '{print $1}')"
  storefront_royalty="$(cast call "$storefront" "royaltyBps()(uint96)" --rpc-url "$RPC_URL" | awk '{print $1}')"
  echo "Storefront fee: $storefront_fee bps (cap 1000); royalty: $storefront_royalty bps (cap 2000)."
  (( storefront_fee <= 1000 )) || { echo "Storefront fee above cap." >&2; exit 1; }
  expected_storefront_fee="${EXPECTED_STOREFRONT_FEE_BPS:-250}"
  [[ "$storefront_fee" == "$expected_storefront_fee" ]] || {
    echo "Storefront fee mismatch: expected $expected_storefront_fee bps, received $storefront_fee. Set EXPECTED_STOREFRONT_FEE_BPS if the owner changed it after deployment." >&2
    exit 1
  }
  (( storefront_royalty <= 2000 )) || { echo "Storefront royalty above cap." >&2; exit 1; }
  voucher_signer="$(cast call "$storefront" "voucherSigner()(address)" --rpc-url "$RPC_URL")"
  [[ "${voucher_signer,,}" != "0x0000000000000000000000000000000000000000" ]] || {
    echo "Storefront voucher signer is the zero address." >&2
    exit 1
  }
  echo "Verified storefront voucher signer is set: $voucher_signer"
fi

echo "Unified Pluco deployment verified on Base: bytecode, owners, treasury, wiring and fee."
echo "Explorer source verification and an independent security review remain separate steps."
