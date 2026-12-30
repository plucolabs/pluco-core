#!/usr/bin/env node
// Rebuild deployments/base.json from the latest Forge broadcast of
// script/Deploy.s.sol. Deploy.s.sol already writes the manifest; this is the
// recovery path when the manifest was lost but broadcast/ survives, and it
// adds the deployment transaction hashes.
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const CONTRACTS = {
  registry: "PlucoRegistry",
  marketplace: "PlucoMarketplace",
  factory: "PlucoFactory",
  creatorAttestation: "PlucoCreatorAttestation",
  storefront: "PlucoStorefront",
};
const REQUIRED = ["registry", "marketplace", "factory", "creatorAttestation"];

/**
 * Build the unified deployment manifest from a parsed Forge broadcast object.
 * Core contracts are required; the storefront is optional (null when absent).
 * Throws when a required CREATE transaction is missing.
 */
export function buildManifest(broadcast, env = {}) {
  const transactions = Array.isArray(broadcast?.transactions) ? broadcast.transactions : [];
  const creates = transactions.filter(
    (tx) => tx.transactionType === "CREATE" && tx.contractAddress,
  );
  const byName = (name) => creates.find((tx) => tx.contractName === name);

  const contracts = {};
  const deploymentTransactions = {};
  for (const [key, name] of Object.entries(CONTRACTS)) {
    const tx = byName(name);
    if (!tx && REQUIRED.includes(key)) {
      throw new Error(`No CREATE transaction for ${name} found in broadcast`);
    }
    contracts[key] = tx?.contractAddress ?? null;
    deploymentTransactions[key] = tx?.transactionHash ?? null;
  }

  return {
    chainId: Number(broadcast.chain ?? 8453),
    network: "Base mainnet",
    deployedAt: new Date().toISOString(),
    deployer: transactions[0]?.transaction?.from ?? null,
    owner: env.OWNER ?? transactions[0]?.transaction?.from ?? null,
    treasury: env.TREASURY ?? env.OWNER ?? transactions[0]?.transaction?.from ?? null,
    contracts,
    transactions: deploymentTransactions,
  };
}

function isMainModule() {
  return (
    process.argv[1] !== undefined &&
    import.meta.url === pathToFileURL(resolve(process.argv[1])).href
  );
}

if (isMainModule()) {
  const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
  const broadcastPath = resolve(root, "broadcast/Deploy.s.sol/8453/run-latest.json");
  const outPath = resolve(root, "deployments/base.json");
  try {
    const broadcast = JSON.parse(readFileSync(broadcastPath, "utf8"));
    const manifest = buildManifest(broadcast, process.env);
    mkdirSync(dirname(outPath), { recursive: true });
    writeFileSync(outPath, JSON.stringify(manifest, null, 2) + "\n");
    console.log("Wrote", outPath, manifest.contracts);
  } catch (error) {
    console.error(error instanceof Error ? error.message : String(error));
    process.exit(1);
  }
}
