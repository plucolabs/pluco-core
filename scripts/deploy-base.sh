#!/usr/bin/env bash
set -euo pipefail

# Deploy the unified Pluco system to Base mainnet (chain 8453).
# Required env: BASE_RPC_URL, PRIVATE_KEY. Optional: OWNER, TREASURY,
# MARKETPLACE_FEE_BPS, PAYMENT_TOKEN, DEPLOY_STOREFRONT (+ VOUCHER_SIGNER and
# STOREFRONT_* when true). See docs/DEPLOY.md and .env.example.
# script/Deploy.s.sol writes deployments/base.json itself.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

for key in BASE_RPC_URL PRIVATE_KEY; do
  if [ -z "${!key:-}" ]; then
    echo "Missing required env var: $key" >&2
    exit 1
  fi
done
if [ "${DEPLOY_STOREFRONT:-false}" = "true" ] && [ -z "${VOUCHER_SIGNER:-}" ]; then
  echo "VOUCHER_SIGNER is required when DEPLOY_STOREFRONT=true" >&2
  exit 1
fi

chain_id="$(cast chain-id --rpc-url "$BASE_RPC_URL")"
if [ "$chain_id" != "8453" ]; then
  echo "Expected Base mainnet chain 8453, got $chain_id" >&2
  exit 1
fi

forge build
forge script script/Deploy.s.sol:Deploy \
  --rpc-url "$BASE_RPC_URL" \
  --broadcast

echo "Manifest written to deployments/base.json"
echo "Next: bash scripts/verify-deployment.sh"
