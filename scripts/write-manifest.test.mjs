import test from "node:test";
import assert from "node:assert/strict";
import { buildManifest } from "./write-manifest.mjs";

const addr = (n) => `0x${String(n).repeat(40)}`;
const create = (contractName, n) => ({
  transactionType: "CREATE",
  contractName,
  contractAddress: addr(n),
  transactionHash: `0xtx${n}`,
  transaction: { from: "0xDeployer" },
});

const fullBroadcast = {
  chain: "8453",
  transactions: [
    create("PlucoRegistry", 1),
    create("PlucoMarketplace", 2),
    create("PlucoFactory", 3),
    create("PlucoCreatorAttestation", 4),
    create("PlucoStorefront", 5),
    { transactionType: "CALL", contractName: "PlucoRegistry", contractAddress: addr(9) },
  ],
};

test("builds the unified manifest with every contract and tx hash", () => {
  const manifest = buildManifest(fullBroadcast, { OWNER: "0xOwner", TREASURY: "0xTreasury" });
  assert.equal(manifest.chainId, 8453);
  assert.equal(manifest.network, "Base mainnet");
  assert.equal(manifest.deployer, "0xDeployer");
  assert.equal(manifest.owner, "0xOwner");
  assert.equal(manifest.treasury, "0xTreasury");
  assert.equal(manifest.contracts.registry, addr(1));
  assert.equal(manifest.contracts.marketplace, addr(2));
  assert.equal(manifest.contracts.factory, addr(3));
  assert.equal(manifest.contracts.creatorAttestation, addr(4));
  assert.equal(manifest.contracts.storefront, addr(5));
  assert.equal(manifest.transactions.factory, "0xtx3");
  assert.match(manifest.deployedAt, /^\d{4}-\d{2}-\d{2}T/);
});

test("storefront is optional and becomes null when absent", () => {
  const broadcast = {
    chain: 8453,
    transactions: fullBroadcast.transactions.filter(
      (tx) => tx.contractName !== "PlucoStorefront",
    ),
  };
  const manifest = buildManifest(broadcast);
  assert.equal(manifest.contracts.storefront, null);
  assert.equal(manifest.transactions.storefront, null);
  assert.equal(manifest.owner, "0xDeployer");
});

test("throws when a required contract CREATE is missing", () => {
  for (const missing of [
    "PlucoRegistry",
    "PlucoMarketplace",
    "PlucoFactory",
    "PlucoCreatorAttestation",
  ]) {
    const broadcast = {
      transactions: fullBroadcast.transactions.filter((tx) => tx.contractName !== missing),
    };
    assert.throws(
      () => buildManifest(broadcast),
      new RegExp(`No CREATE transaction for ${missing}`),
    );
  }
  assert.throws(() => buildManifest({}), /No CREATE transaction for PlucoRegistry/);
});
