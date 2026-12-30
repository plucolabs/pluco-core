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
 *   WRITE_MANIFEST         default true; writes deployments/base.json
 *
 * Run: see docs/DEPLOY.md.
 */
contract Deploy is Script {
    struct Deployed {
        PlucoRegistry registry;
        PlucoMarketplace marketplace;
        PlucoFactory factory;
        PlucoCreatorAttestation creatorAttestation;
        PlucoStorefront storefront;
    }

    function run() external returns (Deployed memory deployed) {
        if (block.chainid != 8453) revert DeployManifest.WrongChain(block.chainid);

        uint256 deployerPk = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPk);
        address owner = vm.envOr("OWNER", deployer);
        address treasury = vm.envOr("TREASURY", owner);
        uint96 marketplaceFeeBps = uint96(vm.envOr("MARKETPLACE_FEE_BPS", uint256(250)));
        address paymentToken = vm.envOr("PAYMENT_TOKEN", address(0));
        bool deployStorefront = vm.envOr("DEPLOY_STOREFRONT", false);

        // Deploy owned by the deployer so wiring calls succeed, then hand over.
        vm.startBroadcast(deployerPk);
        deployed.registry = new PlucoRegistry(deployer);
        deployed.marketplace = new PlucoMarketplace(deployer, address(deployed.registry), treasury, marketplaceFeeBps);
        deployed.factory = new PlucoFactory(deployer, address(deployed.registry), treasury);
        deployed.creatorAttestation = new PlucoCreatorAttestation();
        deployed.registry.setRegistrar(address(deployed.factory), true);
        if (paymentToken != address(0)) {
            deployed.marketplace.setPaymentToken(paymentToken, true);
        }
        if (deployStorefront) {
            deployed.storefront = new PlucoStorefront(
                vm.envOr("STOREFRONT_NAME", string("PLUCO Storefront")),
                vm.envOr("STOREFRONT_SYMBOL", string("PLUCO")),
                deployer,
                vm.envAddress("VOUCHER_SIGNER"),
                treasury,
                uint96(vm.envOr("STOREFRONT_FEE_BPS", uint256(250))),
                uint96(vm.envOr("STOREFRONT_ROYALTY_BPS", uint256(750))),
                vm.envOr("STOREFRONT_MAX_SUPPLY", uint256(10_000)),
                vm.envOr("STOREFRONT_MAX_RANGE_SIZE", uint256(200))
            );
        }
        if (owner != deployer) {
            deployed.registry.transferOwnership(owner);
            deployed.marketplace.transferOwnership(owner);
            deployed.factory.transferOwnership(owner);
            if (deployStorefront) deployed.storefront.transferOwnership(owner);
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

        if (vm.envOr("WRITE_MANIFEST", true)) {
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
