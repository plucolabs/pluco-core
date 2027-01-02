import test from "node:test";
import assert from "node:assert/strict";
import { buildManifest } from "./write-manifest.mjs";

const addr = (n) => `0x${String(n).repeat(40)}`;
const deployerAddr = `0x${"d".repeat(40)}`;
const create = (contractName, n) => ({
  transactionType: "CREATE",
  contractName,
  contractAddress: addr(n),
  transactionHash: `0x${String(n).repeat(64)}`,
  transaction: { from: deployerAddr },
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
  const manifest = buildManifest(fullBroadcast, { OWNER: addr("a"), TREASURY: addr("b") });
  assert.equal(manifest.chainId, 8453);
  assert.equal(manifest.network, "Base mainnet");
  assert.equal(manifest.deployer, deployerAddr);
  assert.equal(manifest.owner, addr("a"));
  assert.equal(manifest.treasury, addr("b"));
  assert.equal(manifest.contracts.registry, addr(1));
  assert.equal(manifest.contracts.marketplace, addr(2));
  assert.equal(manifest.contracts.factory, addr(3));
  assert.equal(manifest.contracts.creatorAttestation, addr(4));
  assert.equal(manifest.contracts.storefront, addr(5));
  assert.equal(manifest.transactions.factory, `0x${"3".repeat(64)}`);
  assert.match(manifest.deployedAt, /^\d{4}-\d{2}-\d{2}T/);
  assert.equal(typeof manifest.deployedAtUnix, "number");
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
  assert.equal(manifest.owner, deployerAddr);
});

test("throws when a required contract CREATE is missing", () => {
  for (const missing of [
    "PlucoRegistry",
    "PlucoMarketplace",
    "PlucoFactory",
    "PlucoCreatorAttestation",
  ]) {
    const broadcast = {
      chain: 8453,
      transactions: fullBroadcast.transactions.filter((tx) => tx.contractName !== missing),
    };
    assert.throws(
      () => buildManifest(broadcast),
      new RegExp(`No CREATE transaction for ${missing}`),
    );
  }
  assert.throws(() => buildManifest({}), /no chain field/);
});

test("blank OWNER/TREASURY env values fall back to the deployer", () => {
  const manifest = buildManifest(fullBroadcast, { OWNER: "", TREASURY: "  " });
  assert.equal(manifest.owner, deployerAddr);
  assert.equal(manifest.treasury, deployerAddr);
});

test("rejects a broadcast from another chain", () => {
  assert.throws(
    () => buildManifest({ ...fullBroadcast, chain: 31337 }),
    /not Base mainnet/,
  );
});

test("rejects malformed owner and contract addresses", () => {
  assert.throws(() => buildManifest(fullBroadcast, { OWNER: "0xOwner" }), /Invalid owner/);
  const bad = {
    chain: 8453,
    transactions: fullBroadcast.transactions.map((tx) =>
      tx.contractName === "PlucoFactory" ? { ...tx, contractAddress: "0x123" } : tx,
    ),
  };
  assert.throws(() => buildManifest(bad), /Invalid contract address for PlucoFactory/);
});

test("rejects zero owner/treasury, duplicate contract addresses, bad deployer", () => {
  assert.throws(
    () => buildManifest(fullBroadcast, { OWNER: addr(0) }),
    /Invalid owner address: zero address/,
  );
  assert.throws(
    () => buildManifest(fullBroadcast, { TREASURY: addr(0) }),
    /Invalid treasury address: zero address/,
  );
  const duplicate = {
    chain: 8453,
    transactions: fullBroadcast.transactions.map((tx) =>
      tx.contractName === "PlucoFactory" ? { ...tx, contractAddress: addr(1) } : tx,
    ),
  };
  assert.throws(() => buildManifest(duplicate), /Duplicate contract address/);
  const badDeployer = {
    chain: 8453,
    transactions: fullBroadcast.transactions.map((tx, i) =>
      i === 0 ? { ...tx, transaction: { from: "0x123" } } : tx,
    ),
  };
  assert.throws(() => buildManifest(badDeployer), /Invalid deployer address/);
});
