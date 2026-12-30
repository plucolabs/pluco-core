#!/usr/bin/env bash
# Compatibility shim: the unified marketplace is now PlucoMarketplace in the
# one canonical system; verification lives in verify-deployment.sh.
set -euo pipefail
exec "$(dirname "$0")/verify-deployment.sh" "$@"
