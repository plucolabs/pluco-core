/**
 * Chain configuration as resolved from public/config.json (or the
 * NEXT_PUBLIC_* env vars) by the app's `loadChainConfig`. Contract-derived address book;
 * mirrors the app chain config shape.
 */
export type ChainConfig = {
  chainId: number;
  walletConnectProjectId: string;
  /** Public Privy App ID for the email embedded wallet. Empty until configured. */
  privyAppId: string;
  /** PlucoCollection launch template / reference collection, when configured. */
  originals: string;
  originalsDeploymentTx?: string;
  registry: string;
  marketplace: string;
  /** PlucoFactory address; absent until the unified system is deployed. */
  factory?: string;
  /** Previous immutable marketplace retained for existing listing settlement after cutover. */
  legacyMarketplace?: string;
  legacyMarketplaceDeploymentTx?: string;
  marketplaceDeploymentTx?: string;
  /** Enabled only after the unified marketplace is deployed and verified on Base. */
  marketplaceOffersEnabled?: boolean;
  creatorAttestation?: string;
  creatorAttestationDeploymentBlock?: number;
  /** PlucoStorefront address when one is deployed; absent until then. */
  storefront?: string;
};
