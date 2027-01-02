// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { Script } from "forge-std/Script.sol";
import { console } from "forge-std/console.sol";
import { PlucoRegistry } from "../src/PlucoRegistry.sol";
import { PlucoMarketplace } from "../src/PlucoMarketplace.sol";
import { PlucoFactory } from "../src/PlucoFactory.sol";
import { PlucoCreatorAttestation } from "../src/PlucoCreatorAttestation.sol";
import { PlucoStorefront } from "../src/PlucoStorefront.sol";
import { DeployManifest } from "./DeployManifest.sol";

/**
 * @title Deploy
 * @notice Deploys the whole Pluco system to Base mainnet (chain 8453 only):
 *         registry, marketplace, factory, creator attestation, and optionally
 *         the storefront. Wires the factory as a registry registrar and
 *         whitelists an optional ERC-20 payment token, then hands ownership
 *         to OWNER and writes deployments/base.json.
 *
 * Env:
 *   PRIVATE_KEY            deployer key (required, never commit)
 *   OWNER                  final owner (default: deployer)
 *   TREASURY               fee recipient (default: OWNER)
 *   MARKETPLACE_FEE_BPS    default 250, cap 500
 *   PAYMENT_TOKEN          optional ERC-20 to whitelist (e.g. Base USDC)
 *   DEPLOY_STOREFRONT      true/false, default false
 *   VOUCHER_SIGNER         required when DEPLOY_STOREFRONT=true
 *   STOREFRONT_NAME/SYMBOL defaults "PLUCO Storefront" / "PLUCO"
 *   STOREFRONT_FEE_BPS     default 250, cap 1000
 *   STOREFRONT_ROYALTY_BPS default 750, cap 2000
 *   STOREFRONT_MAX_SUPPLY  default 10000
 *   STOREFRONT_MAX_RANGE_SIZE default 200
 *   WRITE_MANIFEST         default false; set true only on a real broadcast
 *                          (a dry run would otherwise overwrite the manifest
 *                          with simulated addresses)
 *
 * Run: see docs/DEPLOY.md.
 */
contract Deploy is Script {
    error InvalidConfig(string field);

    struct Config {
        uint256 deployerPk;
        address deployer;
        address owner;
        address treasury;
        address paymentToken;
        bool deployStorefront;
        uint96 marketplaceFeeBps;
        address voucherSigner;
        uint96 storefrontFeeBps;
        uint96 storefrontRoyaltyBps;
        uint256 storefrontMaxSupply;
        uint256 storefrontMaxRangeSize;
        string storefrontName;
        string storefrontSymbol;
        bool writeManifest;
    }

    struct Deployed {
        PlucoRegistry registry;
        PlucoMarketplace marketplace;
        PlucoFactory factory;
        PlucoCreatorAttestation creatorAttestation;
        PlucoStorefront storefront;
    }

    /// @dev Read and validate every config value BEFORE broadcasting
    ///      anything, checking raw uint256 env values against caps before
    ///      any uint96 cast can silently truncate (e.g. 2**96 + 250 would
    ///      otherwise become 250). A bad OWNER must fail here, not at
    ///      transferOwnership after the system is deployed and paid for.
    function _readConfig() private view returns (Config memory cfg) {
        cfg.deployerPk = vm.envUint("PRIVATE_KEY");
        // secp256k1 group order: keys at/above it are invalid; reject here
        // with a named field instead of a cheatcode failure mid-setup.
        if (cfg.deployerPk == 0 || cfg.deployerPk >= 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141)
        {
            revert InvalidConfig("PRIVATE_KEY");
        }
        cfg.deployer = vm.addr(cfg.deployerPk);
        cfg.owner = vm.envOr("OWNER", cfg.deployer);
        cfg.treasury = vm.envOr("TREASURY", cfg.owner);
        cfg.paymentToken = vm.envOr("PAYMENT_TOKEN", address(0));
        cfg.deployStorefront = vm.envOr("DEPLOY_STOREFRONT", false);
        // Read now, not after broadcast: a malformed WRITE_MANIFEST value
        // must fail before anything is deployed and paid for.
        cfg.writeManifest = vm.envOr("WRITE_MANIFEST", false);
        if (cfg.owner == address(0)) revert InvalidConfig("OWNER");
        if (cfg.treasury == address(0)) revert InvalidConfig("TREASURY");
        uint256 marketplaceFeeRaw = vm.envOr("MARKETPLACE_FEE_BPS", uint256(250));
        if (marketplaceFeeRaw > 500) revert InvalidConfig("MARKETPLACE_FEE_BPS");
        cfg.marketplaceFeeBps = uint96(marketplaceFeeRaw);
        if (cfg.paymentToken != address(0) && cfg.paymentToken.code.length == 0) {
            revert InvalidConfig("PAYMENT_TOKEN");
        }
        if (cfg.deployStorefront) {
            cfg.voucherSigner = vm.envAddress("VOUCHER_SIGNER");
            if (cfg.voucherSigner == address(0)) revert InvalidConfig("VOUCHER_SIGNER");
            uint256 feeRaw = vm.envOr("STOREFRONT_FEE_BPS", uint256(250));
            if (feeRaw > 1_000) revert InvalidConfig("STOREFRONT_FEE_BPS");
            cfg.storefrontFeeBps = uint96(feeRaw);
            uint256 royaltyRaw = vm.envOr("STOREFRONT_ROYALTY_BPS", uint256(750));
            if (royaltyRaw > 2_000) revert InvalidConfig("STOREFRONT_ROYALTY_BPS");
            cfg.storefrontRoyaltyBps = uint96(royaltyRaw);
            cfg.storefrontMaxSupply = vm.envOr("STOREFRONT_MAX_SUPPLY", uint256(10_000));
            if (cfg.storefrontMaxSupply == 0 || cfg.storefrontMaxSupply > type(uint128).max) {
                revert InvalidConfig("STOREFRONT_MAX_SUPPLY");
            }
            cfg.storefrontMaxRangeSize = vm.envOr("STOREFRONT_MAX_RANGE_SIZE", uint256(200));
            // The storefront constructor also caps range size at 1_000;
            // check it here so that revert cannot land after the core
            // system has already been deployed and paid for.
            if (
                cfg.storefrontMaxRangeSize == 0 || cfg.storefrontMaxRangeSize > cfg.storefrontMaxSupply
                    || cfg.storefrontMaxRangeSize > 1_000
            ) {
                revert InvalidConfig("STOREFRONT_MAX_RANGE_SIZE");
            }
            // Validate before broadcast: a blank name/symbol env value must
            // not revert the storefront constructor after the core system
            // has already been deployed and paid for.
            cfg.storefrontName = vm.envOr("STOREFRONT_NAME", string("PLUCO Storefront"));
            if (bytes(cfg.storefrontName).length == 0 || bytes(cfg.storefrontName).length > 128) {
                revert InvalidConfig("STOREFRONT_NAME");
            }
            cfg.storefrontSymbol = vm.envOr("STOREFRONT_SYMBOL", string("PLUCO"));
            if (bytes(cfg.storefrontSymbol).length == 0 || bytes(cfg.storefrontSymbol).length > 32) {
                revert InvalidConfig("STOREFRONT_SYMBOL");
            }
        }
    }

    function run() external returns (Deployed memory deployed) {
        if (block.chainid != 8453) revert DeployManifest.WrongChain(block.chainid);
        Config memory cfg = _readConfig();
        address deployer = cfg.deployer;
        address owner = cfg.owner;
        address treasury = cfg.treasury;

        // Deploy owned by the deployer so wiring calls succeed, then hand over.
        vm.startBroadcast(cfg.deployerPk);
        deployed.registry = new PlucoRegistry(deployer);
        deployed.marketplace =
            new PlucoMarketplace(deployer, address(deployed.registry), treasury, cfg.marketplaceFeeBps);
        deployed.factory = new PlucoFactory(deployer, address(deployed.registry), treasury);
        deployed.creatorAttestation = new PlucoCreatorAttestation();
        deployed.registry.setRegistrar(address(deployed.factory), true);
        if (cfg.paymentToken != address(0)) {
            deployed.marketplace.setPaymentToken(cfg.paymentToken, true);
        }
        if (cfg.deployStorefront) {
            deployed.storefront = new PlucoStorefront(
                cfg.storefrontName,
                cfg.storefrontSymbol,
                deployer,
                cfg.voucherSigner,
                treasury,
                cfg.storefrontFeeBps,
                cfg.storefrontRoyaltyBps,
                cfg.storefrontMaxSupply,
                cfg.storefrontMaxRangeSize
            );
        }
        if (owner != deployer) {
            deployed.registry.transferOwnership(owner);
            deployed.marketplace.transferOwnership(owner);
            deployed.factory.transferOwnership(owner);
            if (cfg.deployStorefront) deployed.storefront.transferOwnership(owner);
        }
        vm.stopBroadcast();

        DeployManifest.Deployment memory manifest = DeployManifest.Deployment({
            chainId: block.chainid,
            owner: owner,
            treasury: treasury,
            registry: address(deployed.registry),
            marketplace: address(deployed.marketplace),
            factory: address(deployed.factory),
            creatorAttestation: address(deployed.creatorAttestation),
            storefront: address(deployed.storefront)
        });
        DeployManifest.validate(manifest);

        if (cfg.writeManifest) {
            vm.writeFile("deployments/base.json", _manifestJson(manifest, deployer));
            console.log("manifest written to deployments/base.json");
        }
        console.log("chainId", block.chainid);
        console.log("deployer", deployer);
        console.log("owner", owner);
        console.log("registry", manifest.registry);
        console.log("marketplace", manifest.marketplace);
        console.log("factory", manifest.factory);
        console.log("creatorAttestation", manifest.creatorAttestation);
        console.log("storefront", manifest.storefront);
    }

    function _manifestJson(DeployManifest.Deployment memory m, address deployer) private view returns (string memory) {
        string memory storefront =
            m.storefront == address(0) ? "null" : string.concat('"', vm.toString(m.storefront), '"');
        return string.concat(
            "{\n",
            '  "chainId": 8453,\n',
            '  "network": "Base mainnet",\n',
            '  "deployedAtUnix": ',
            vm.toString(block.timestamp),
            ",\n",
            '  "deployer": "',
            vm.toString(deployer),
            '",\n',
            '  "owner": "',
            vm.toString(m.owner),
            '",\n',
            '  "treasury": "',
            vm.toString(m.treasury),
            '",\n',
            '  "contracts": {\n',
            '    "registry": "',
            vm.toString(m.registry),
            '",\n',
            '    "marketplace": "',
            vm.toString(m.marketplace),
            '",\n',
            '    "factory": "',
            vm.toString(m.factory),
            '",\n',
            '    "creatorAttestation": "',
            vm.toString(m.creatorAttestation),
            '",\n',
            '    "storefront": ',
            storefront,
            "\n  }\n}\n"
        );
    }
}
