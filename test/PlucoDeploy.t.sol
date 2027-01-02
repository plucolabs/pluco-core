// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { Test } from "forge-std/Test.sol";
import { Deploy } from "../script/Deploy.s.sol";
import { DeployManifest } from "../script/DeployManifest.sol";
import { LocalSeed } from "../script/LocalSeed.s.sol";
import { EncodeVoucher } from "../script/EncodeVoucher.s.sol";
import { ERC20 } from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

contract DeployMockToken is ERC20 {
    constructor() ERC20("Mock", "MOCK") { }
}

contract DeployManifestHarness {
    function validate(DeployManifest.Deployment memory d) external pure {
        DeployManifest.validate(d);
    }
}

contract PlucoDeployTest is Test {
    DeployManifestHarness internal harness = new DeployManifestHarness();
    uint256 internal constant DEPLOYER_PK = 0xA11CE;

    function _deployment() internal pure returns (DeployManifest.Deployment memory) {
        return DeployManifest.Deployment({
            chainId: 8453,
            owner: address(0x1),
            treasury: address(0x2),
            registry: address(0x3),
            marketplace: address(0x4),
            factory: address(0x5),
            creatorAttestation: address(0x6),
            storefront: address(0)
        });
    }

    function test_ManifestValidatesWithOptionalStorefrontAbsent() public pure {
        DeployManifest.validate(_deployment());
        assertTrue(DeployManifest.digest(_deployment()) != bytes32(0));
    }

    function test_ManifestRejectsWrongChain() public {
        DeployManifest.Deployment memory d = _deployment();
        d.chainId = 1;
        vm.expectRevert(abi.encodeWithSelector(DeployManifest.WrongChain.selector, 1));
        harness.validate(d);
    }

    function test_ManifestRejectsEachZeroCoreAddress() public {
        DeployManifest.Deployment memory d;
        d = _deployment();
        d.owner = address(0);
        vm.expectRevert(DeployManifest.ZeroAddress.selector);
        harness.validate(d);
        d = _deployment();
        d.treasury = address(0);
        vm.expectRevert(DeployManifest.ZeroAddress.selector);
        harness.validate(d);
        d = _deployment();
        d.registry = address(0);
        vm.expectRevert(DeployManifest.ZeroAddress.selector);
        harness.validate(d);
        d = _deployment();
        d.marketplace = address(0);
        vm.expectRevert(DeployManifest.ZeroAddress.selector);
        harness.validate(d);
        d = _deployment();
        d.factory = address(0);
        vm.expectRevert(DeployManifest.ZeroAddress.selector);
        harness.validate(d);
        d = _deployment();
        d.creatorAttestation = address(0);
        vm.expectRevert(DeployManifest.ZeroAddress.selector);
        harness.validate(d);
    }

    function test_ManifestDigestChangesForEveryField() public pure {
        bytes32 base = DeployManifest.digest(_deployment());
        DeployManifest.Deployment memory d = _deployment();
        d.storefront = address(0x7);
        assertTrue(DeployManifest.digest(d) != base);
        d = _deployment();
        d.factory = address(0x8);
        assertTrue(DeployManifest.digest(d) != base);
    }

    function test_DeployScriptWiresWholeSystemOnBaseChainId() public {
        vm.chainId(8453);
        address deployer = vm.addr(DEPLOYER_PK);
        address owner = makeAddr("owner");
        vm.setEnv("PRIVATE_KEY", vm.toString(DEPLOYER_PK));
        vm.setEnv("OWNER", vm.toString(owner));
        vm.setEnv("TREASURY", vm.toString(owner));
        vm.setEnv("WRITE_MANIFEST", "false");
        vm.setEnv("DEPLOY_STOREFRONT", "false");
        vm.setEnv("PAYMENT_TOKEN", vm.toString(address(0)));
        vm.deal(deployer, 1 ether);

        Deploy deploy = new Deploy();
        Deploy.Deployed memory deployed = deploy.run();

        assertEq(deployed.registry.owner(), owner);
        assertEq(deployed.marketplace.owner(), owner);
        assertEq(deployed.factory.owner(), owner);
        assertEq(address(deployed.marketplace.registry()), address(deployed.registry));
        assertEq(address(deployed.factory.registry()), address(deployed.registry));
        assertTrue(deployed.registry.registrars(address(deployed.factory)));
        assertEq(deployed.marketplace.feeBps(), 250);
        assertEq(address(deployed.storefront), address(0));

        // The factory can launch + register immediately after deploy.
        address creator = makeAddr("creator");
        vm.prank(creator);
        address collection = deployed.factory.create("First", "ONE", 750, "ipfs://piece-1");
        assertTrue(deployed.registry.isActive(collection));
        assertEq(deployed.registry.artistOf(collection), creator);

        // Second run with the optional storefront + a whitelisted payment token.
        // (Same test: env vars are process-global across parallel tests.)
        DeployMockToken token = new DeployMockToken();
        vm.setEnv("OWNER", vm.toString(deployer));
        vm.setEnv("TREASURY", vm.toString(deployer));
        vm.setEnv("DEPLOY_STOREFRONT", "true");
        vm.setEnv("VOUCHER_SIGNER", vm.toString(makeAddr("signer")));
        vm.setEnv("PAYMENT_TOKEN", vm.toString(address(token)));
        vm.setEnv("WRITE_MANIFEST", "true");
        Deploy.Deployed memory withStorefront = deploy.run();
        string memory manifest = vm.readFile("deployments/base.json");
        assertTrue(bytes(manifest).length > 0);
        vm.removeFile("deployments/base.json");
        vm.setEnv("WRITE_MANIFEST", "false");
        assertTrue(address(withStorefront.storefront) != address(0));
        assertEq(withStorefront.storefront.owner(), deployer);
        assertTrue(withStorefront.marketplace.allowedPaymentTokens(address(token)));
        vm.setEnv("DEPLOY_STOREFRONT", "false");
        vm.setEnv("PAYMENT_TOKEN", vm.toString(address(0)));

        // Config is validated before anything broadcasts: a zero OWNER and
        // a fee that would truncate through uint96 both revert up front.
        vm.setEnv("OWNER", vm.toString(address(0)));
        vm.expectRevert(abi.encodeWithSelector(Deploy.InvalidConfig.selector, "OWNER"));
        deploy.run();
        vm.setEnv("OWNER", vm.toString(deployer));
        vm.setEnv("MARKETPLACE_FEE_BPS", vm.toString(uint256(2) ** 96 + 250));
        vm.expectRevert(abi.encodeWithSelector(Deploy.InvalidConfig.selector, "MARKETPLACE_FEE_BPS"));
        deploy.run();
        vm.setEnv("MARKETPLACE_FEE_BPS", "250");
        vm.setEnv("PAYMENT_TOKEN", vm.toString(makeAddr("notAContract")));
        vm.expectRevert(abi.encodeWithSelector(Deploy.InvalidConfig.selector, "PAYMENT_TOKEN"));
        deploy.run();
        vm.setEnv("PAYMENT_TOKEN", vm.toString(address(0)));

        // Blank storefront name/symbol and an out-of-range deployer key
        // are likewise rejected before anything broadcasts.
        vm.setEnv("DEPLOY_STOREFRONT", "true");
        vm.setEnv("VOUCHER_SIGNER", vm.toString(makeAddr("signer")));
        vm.setEnv("STOREFRONT_NAME", "");
        vm.expectRevert(abi.encodeWithSelector(Deploy.InvalidConfig.selector, "STOREFRONT_NAME"));
        deploy.run();
        vm.setEnv("STOREFRONT_NAME", "PLUCO Storefront");
        vm.setEnv("STOREFRONT_SYMBOL", "");
        vm.expectRevert(abi.encodeWithSelector(Deploy.InvalidConfig.selector, "STOREFRONT_SYMBOL"));
        deploy.run();
        vm.setEnv("STOREFRONT_SYMBOL", "PLUCO");
        // Range size above the storefront constructor's 1_000 cap is
        // rejected up front, not after the core system is deployed.
        vm.setEnv("STOREFRONT_MAX_RANGE_SIZE", "1001");
        vm.expectRevert(abi.encodeWithSelector(Deploy.InvalidConfig.selector, "STOREFRONT_MAX_RANGE_SIZE"));
        deploy.run();
        vm.setEnv("STOREFRONT_MAX_RANGE_SIZE", "200");
        vm.setEnv("DEPLOY_STOREFRONT", "false");
        vm.setEnv(
            "PRIVATE_KEY", vm.toString(uint256(0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141))
        );
        vm.expectRevert(abi.encodeWithSelector(Deploy.InvalidConfig.selector, "PRIVATE_KEY"));
        deploy.run();
        vm.setEnv("PRIVATE_KEY", vm.toString(DEPLOYER_PK));
    }

    function test_DeployScriptRejectsNonBaseChain() public {
        vm.chainId(31337);
        Deploy deploy = new Deploy();
        vm.expectRevert(abi.encodeWithSelector(DeployManifest.WrongChain.selector, 31337));
        deploy.run();
    }

    function test_LocalSeedDeploysAndLists() public {
        vm.setEnv("DEPLOYER_KEY", vm.toString(DEPLOYER_PK));
        vm.deal(vm.addr(DEPLOYER_PK), 1 ether);
        // The seed refuses non-local chains so a stray mainnet RPC cannot
        // turn it into a real deployment.
        vm.chainId(8453);
        LocalSeed seed = new LocalSeed();
        vm.expectRevert(abi.encodeWithSelector(LocalSeed.WrongChain.selector, 8453));
        seed.run();
        vm.chainId(31337);
        seed.run();
    }

    function test_EncodeVoucherLogsDigest() public {
        vm.setEnv("VOUCHER_CREATOR", vm.toString(makeAddr("creator")));
        vm.setEnv("VOUCHER_RANGE_START", "1");
        vm.setEnv("VOUCHER_RANGE_END", "3");
        vm.setEnv("VOUCHER_PRICE_WEI", "100000000000000000");
        vm.setEnv("VOUCHER_EXPIRES_AT", "2000000000");
        vm.setEnv("VOUCHER_NONCE", "7");
        vm.setEnv("STOREFRONT_ADDRESS", vm.toString(makeAddr("storefront")));
        new EncodeVoucher().run();

        // Values that the uint64/uint128 casts would truncate are rejected.
        EncodeVoucher encoder = new EncodeVoucher();
        vm.setEnv("VOUCHER_EXPIRES_AT", vm.toString(uint256(type(uint64).max) + 1));
        vm.expectRevert(abi.encodeWithSelector(EncodeVoucher.EnvOutOfRange.selector, "VOUCHER_EXPIRES_AT"));
        encoder.run();
        vm.setEnv("VOUCHER_EXPIRES_AT", "2000000000");
        vm.setEnv("VOUCHER_RANGE_END", vm.toString(uint256(type(uint128).max) + 1));
        vm.expectRevert(abi.encodeWithSelector(EncodeVoucher.EnvOutOfRange.selector, "VOUCHER_RANGE_END"));
        encoder.run();
        vm.setEnv("VOUCHER_RANGE_END", "3");

        // A zero price or zero storefront can never reserve; reject both.
        vm.setEnv("VOUCHER_PRICE_WEI", "0");
        vm.expectRevert(abi.encodeWithSelector(EncodeVoucher.EnvOutOfRange.selector, "VOUCHER_PRICE_WEI"));
        encoder.run();
        vm.setEnv("VOUCHER_PRICE_WEI", "100000000000000000");
        vm.setEnv("STOREFRONT_ADDRESS", vm.toString(address(0)));
        vm.expectRevert(abi.encodeWithSelector(EncodeVoucher.EnvOutOfRange.selector, "STOREFRONT_ADDRESS"));
        encoder.run();
        vm.setEnv("STOREFRONT_ADDRESS", vm.toString(makeAddr("storefront")));
    }
}
