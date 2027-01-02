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
const ADDRESS_RE = /^0x[0-9a-fA-F]{40}$/;
// Blank env values (as shipped in .env.example) mean "unset", matching the
// forge script's envOr behaviour; they must not become empty-string owners.
const envValue = (env, key) => {
  const value = env?.[key];
  return typeof value === "string" && value.trim() !== "" ? value.trim() : undefined;
};

export function buildManifest(broadcast, env = {}) {
  if (broadcast?.chain === undefined) throw new Error("Broadcast has no chain field; refusing to assume 8453");
  const chainId = Number(broadcast.chain);
  if (chainId !== 8453) {
    throw new Error(`Broadcast chain ${broadcast?.chain} is not Base mainnet (8453)`);
  }
  const transactions = Array.isArray(broadcast?.transactions) ? broadcast.transactions : [];
  const creates = transactions.filter(
    (tx) => tx.transactionType === "CREATE" && tx.contractAddress,
  );
  const HASH_RE = /^0x[0-9a-fA-F]{64}$/;
  const receipts = new Map(
    (Array.isArray(broadcast?.receipts) ? broadcast.receipts : []).map((r) => [r.transactionHash, r]),
  );
  const byName = (name) => {
    const matches = creates.filter((tx) => tx.contractName === name);
    if (matches.length > 1) throw new Error(`Multiple CREATE transactions for ${name}; ambiguous broadcast`);
    const tx = matches[0];
    if (!tx) return tx;
    if (/^0x0{40}$/i.test(tx.contractAddress)) throw new Error(`Zero contract address for ${name}`);
    if (!HASH_RE.test(tx.transactionHash ?? "")) throw new Error(`Invalid transaction hash for ${name}`);
    const receipt = receipts.get(tx.transactionHash);
    if (receipt && receipt.status !== undefined && Number(receipt.status) !== 1) {
      throw new Error(`CREATE for ${name} did not succeed on-chain (receipt status ${receipt.status})`);
    }
    return tx;
  };

  const contracts = {};
  const deploymentTransactions = {};
  for (const [key, name] of Object.entries(CONTRACTS)) {
    const tx = byName(name);
    if (!tx && REQUIRED.includes(key)) {
      throw new Error(`No CREATE transaction for ${name} found in broadcast`);
    }
    if (tx && !ADDRESS_RE.test(tx.contractAddress)) {
      throw new Error(`Invalid contract address for ${name}: ${tx.contractAddress}`);
    }
    contracts[key] = tx?.contractAddress ?? null;
    deploymentTransactions[key] = tx?.transactionHash ?? null;
  }

  // Distinct contracts cannot share one address; a duplicate means the
  // broadcast does not describe this deployment.
  const seenAddresses = new Map();
  for (const [key, address] of Object.entries(contracts)) {
    if (address === null) continue;
    const lower = address.toLowerCase();
    if (seenAddresses.has(lower)) {
      throw new Error(
        `Duplicate contract address ${address} for ${seenAddresses.get(lower)} and ${key}`,
      );
    }
    seenAddresses.set(lower, key);
  }

  const deployer = transactions[0]?.transaction?.from ?? null;
  if (deployer !== null && !ADDRESS_RE.test(deployer)) {
    throw new Error(`Invalid deployer address: ${deployer}`);
  }
  const owner = envValue(env, "OWNER") ?? deployer;
  const treasury = envValue(env, "TREASURY") ?? envValue(env, "OWNER") ?? deployer;
  for (const [label, value] of [["owner", owner], ["treasury", treasury]]) {
    if (value !== null && !ADDRESS_RE.test(value)) {
      throw new Error(`Invalid ${label} address: ${value}`);
    }
    if (value !== null && /^0x0{40}$/i.test(value)) {
      throw new Error(`Invalid ${label} address: zero address`);
    }
  }
  const now = new Date();
  return {
    chainId,
    network: "Base mainnet",
    deployedAt: now.toISOString(),
    // Same field script/Deploy.s.sol writes, so both manifest paths agree.
    deployedAtUnix: Math.floor(now.getTime() / 1000),
    deployer,
    owner,
    treasury,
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
