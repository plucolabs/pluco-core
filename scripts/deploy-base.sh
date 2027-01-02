#!/usr/bin/env bash
set -euo pipefail

# Deploy the unified Pluco system to Base mainnet (chain 8453).
# Required env: BASE_RPC_URL, PRIVATE_KEY. Optional: OWNER, TREASURY,
# MARKETPLACE_FEE_BPS, PAYMENT_TOKEN, DEPLOY_STOREFRONT (+ VOUCHER_SIGNER and
# STOREFRONT_* when true). See docs/DEPLOY.md and .env.example.
# script/Deploy.s.sol writes deployments/base.json itself.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

for command in forge cast; do
  command -v "$command" >/dev/null 2>&1 || { echo "$command is required." >&2; exit 1; }
done
case "${DEPLOY_STOREFRONT:-false}" in
  true|false) ;;
  *) echo "DEPLOY_STOREFRONT must be true or false, got: ${DEPLOY_STOREFRONT}" >&2; exit 1 ;;
esac
case "${WRITE_MANIFEST:-true}" in
  true|false) ;;
  *) echo "WRITE_MANIFEST must be true or false, got: ${WRITE_MANIFEST}" >&2; exit 1 ;;
esac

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
WRITE_MANIFEST="${WRITE_MANIFEST:-true}" forge script script/Deploy.s.sol:Deploy \
  --rpc-url "$BASE_RPC_URL" \
  --broadcast

if [ "${WRITE_MANIFEST:-true}" = "false" ]; then
  echo "WRITE_MANIFEST=false: no manifest written; rebuild with node scripts/write-manifest.mjs"
else
  echo "Manifest written to deployments/base.json"
fi
echo "Next: bash scripts/verify-deployment.sh"
