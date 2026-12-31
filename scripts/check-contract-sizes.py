#!/usr/bin/env python3
"""Fail if any deployable Pluco contract exceeds the EIP-170 runtime limit.

Reads Foundry artifacts under out/ (run `forge build` first). Exits 1 with
the offending contract and size; prints every checked size otherwise.
"""

import json
import sys
from pathlib import Path

EIP170_LIMIT = 24_576
CONTRACTS = [
    "PlucoRegistry",
    "PlucoMarketplace",
    "PlucoFactory",
    "PlucoCollection",
    "PlucoStorefront",
    "PlucoCreatorAttestation",
]


def runtime_size(artifact: Path) -> int:
    data = json.loads(artifact.read_text())
    code = data["deployedBytecode"]["object"]
    if not code.startswith("0x"):
        raise ValueError(f"{artifact}: deployedBytecode.object is not hex")
    return (len(code) - 2) // 2


def main(root: Path) -> int:
    failures = []
    for name in CONTRACTS:
        artifact = root / "out" / f"{name}.sol" / f"{name}.json"
        if not artifact.is_file():
            failures.append(f"{name}: artifact missing at {artifact} (run forge build)")
            continue
        size = runtime_size(artifact)
        print(f"{name}: {size:,} B runtime (limit {EIP170_LIMIT:,}, margin {EIP170_LIMIT - size:,})")
        if size == 0 or size > EIP170_LIMIT:
            failures.append(f"{name}: runtime size {size} B violates EIP-170")
    if failures:
        for failure in failures:
            print(f"FAIL: {failure}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(Path(__file__).resolve().parent.parent))
