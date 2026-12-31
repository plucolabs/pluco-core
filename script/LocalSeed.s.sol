// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { Script, console } from "forge-std/Script.sol";
import { PlucoRegistry } from "../src/PlucoRegistry.sol";
import { PlucoCollection } from "../src/PlucoCollection.sol";
import { PlucoFactory } from "../src/PlucoFactory.sol";
import { PlucoMarketplace } from "../src/PlucoMarketplace.sol";

/// @notice Local verification seed: deploys the system, launches a collection
/// through the factory (registered atomically) and lists one piece so the
/// gallery read layer can be exercised end to end. Local chain 31337 only,
/// enforced below so a stray mainnet RPC cannot turn the seed into a real
/// deployment; use script/Deploy.s.sol for Base mainnet.
///   DEPLOYER_KEY=... forge script script/LocalSeed.s.sol --rpc-url <rpc> --broadcast
contract LocalSeed is Script {
    error WrongChain(uint256 chainId);

    function run() external {
        if (block.chainid != 31337) revert WrongChain(block.chainid);
        uint256 pk = vm.envUint("DEPLOYER_KEY");
        address deployer = vm.addr(pk);

        vm.startBroadcast(pk);
        PlucoRegistry registry = new PlucoRegistry(deployer);
        PlucoMarketplace market = new PlucoMarketplace(deployer, address(registry), deployer, 250);
        PlucoFactory factory = new PlucoFactory(deployer, address(registry), deployer);
        registry.setRegistrar(address(factory), true);

        address collection = factory.create(
            PlucoFactory.CreateParams({
                name: "Pluco Originals",
                symbol: "PLUCO",
                category: "Digital Art",
                metadataURI: "ipfs://collection.json",
                maxSupply: 10,
                mintPrice: 0.1 ether,
                maxPerWallet: 3,
                royaltyBps: 750,
                firstTokenURI: "ipfs://piece-1.json"
            })
        );
        PlucoCollection art = PlucoCollection(collection);
        art.setSaleOpen(true);
        art.setApprovalForAll(address(market), true);
        market.list(collection, 1, 1 ether);
        vm.stopBroadcast();

        console.log("registry", address(registry));
        console.log("marketplace", address(market));
        console.log("factory", address(factory));
        console.log("collection", collection);
    }
}
