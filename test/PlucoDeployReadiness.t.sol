// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { Test } from "forge-std/Test.sol";
import { PlucoRegistry } from "../src/PlucoRegistry.sol";
import { PlucoMarketplace } from "../src/PlucoMarketplace.sol";
import { PlucoCollection } from "../src/PlucoCollection.sol";
import { PlucoFactory } from "../src/PlucoFactory.sol";
import { PlucoStorefront } from "../src/PlucoStorefront.sol";
import { PlucoVoucherLib } from "../src/libraries/PlucoVoucherLib.sol";

/// @dev Fake ERC-721 that passes registry interface/owner checks, then turns
///      hostile in the reads the marketplace performs: mode 1 burns far more
///      than the 250k view cap, mode 2 return-bombs with oversized data,
///      mode 3 returns a dirty (non-address) word.
contract HostileReadCollection {
    address public owner;
    uint256 public mode;

    constructor(address owner_) {
        owner = owner_;
    }

    function setMode(uint256 mode_) external {
        mode = mode_;
    }

    function supportsInterface(bytes4 id) external pure returns (bool) {
        return id == 0x01ffc9a7 || id == 0x80ac58cd || id == 0x5b5e139f || id == 0x2a55205a;
    }

    function royaltyInfo(uint256, uint256) external pure returns (address, uint256) {
        return (address(0), 0);
    }

    function _hostile() private view {
        if (mode == 1) {
            uint256 x;
            for (uint256 i; i < 200_000; ++i) {
                x += i;
            }
            require(x != 0, "unreachable");
        } else if (mode == 2) {
            assembly {
                return(0, 4096)
            }
        } else if (mode == 3) {
            assembly {
                mstore(0, shl(200, 1))
                return(0, 32)
            }
        }
    }

    function ownerOf(uint256) external view returns (address) {
        _hostile();
        return owner;
    }

    function getApproved(uint256) external view returns (address) {
        _hostile();
        return msg.sender;
    }

    function isApprovedForAll(address, address) external view returns (bool) {
        _hostile();
        return true;
    }
}

contract PlucoDeployReadinessTest is Test {
    address internal artist = makeAddr("artist");
    address internal treasury = makeAddr("treasury");
    address internal buyer = makeAddr("buyer");

    function _longString(uint256 length) internal pure returns (string memory) {
        bytes memory value = new bytes(length);
        for (uint256 i; i < length; ++i) value[i] = "a";
        return string(value);
    }

    function test_HostileCollectionReadsAreGasCappedAndStrict() public {
        PlucoRegistry registry = new PlucoRegistry(address(this));
        PlucoMarketplace market = new PlucoMarketplace(address(this), address(registry), treasury, 250);
        HostileReadCollection hostile = new HostileReadCollection(artist);
        vm.deal(buyer, 10 ether);
        vm.prank(artist);
        registry.register(address(hostile), "Hostile", "Art", "ipfs://hostile");

        for (uint256 mode = 1; mode <= 3; ++mode) {
            hostile.setMode(mode);
            vm.prank(artist);
            vm.expectRevert(PlucoMarketplace.InvalidCollectionResponse.selector);
            market.list(address(hostile), 1, 1 ether);

            vm.prank(buyer);
            vm.expectRevert(PlucoMarketplace.InvalidCollectionResponse.selector);
            market.makeOffer{ value: 1 ether }(address(hostile), 1, uint64(block.timestamp + 1 days));
        }
        assertEq(market.listingCount(), 0);
        assertEq(market.offerCount(), 0);
    }

    function test_RegistryStringCapsBoundPagePayloads() public {
        PlucoRegistry registry = new PlucoRegistry(address(this));
        HostileReadCollection collection = new HostileReadCollection(artist);

        vm.startPrank(artist);
        vm.expectRevert(PlucoRegistry.NameTooLong.selector);
        registry.register(address(collection), _longString(129), "Art", "ipfs://x");
        vm.expectRevert(PlucoRegistry.CategoryTooLong.selector);
        registry.register(address(collection), "Name", _longString(65), "ipfs://x");
        vm.expectRevert(PlucoRegistry.MetadataURITooLong.selector);
        registry.register(address(collection), "Name", "Art", _longString(513));
        // Exactly at the caps registers fine.
        registry.register(address(collection), _longString(128), _longString(64), _longString(512));
        vm.expectRevert(PlucoRegistry.MetadataURITooLong.selector);
        registry.setMetadataURI(address(collection), _longString(513));
        vm.stopPrank();

        assertTrue(registry.isActive(address(collection)));
        registry.forceDelist(address(collection));
        assertFalse(registry.isActive(address(collection)));
        assertTrue(registry.isRegistered(address(collection)));
        assertFalse(registry.isActive(makeAddr("neverRegistered")));
    }

    function test_CollectionDisplayStringCaps() public {
        PlucoCollection collection =
            new PlucoCollection("Name", "SYM", 10, 0, 0, address(this), address(this), 750, treasury, 250);
        vm.expectRevert(PlucoCollection.ContractURITooLong.selector);
        collection.setContractURI(_longString(513));
        collection.setContractURI(_longString(512));
        vm.expectRevert(PlucoCollection.ProvenanceTooLong.selector);
        collection.setProvenance(_longString(513));
        collection.setProvenance(_longString(512));
    }

    function test_StorefrontRejectsEmptyNameAndSymbol() public {
        vm.expectRevert(PlucoStorefront.EmptyName.selector);
        new PlucoStorefront("", "PLUCO", address(this), artist, treasury, 250, 750, 10, 5);
        vm.expectRevert(PlucoStorefront.EmptySymbol.selector);
        new PlucoStorefront("PLUCO Storefront", "", address(this), artist, treasury, 250, 750, 10, 5);
    }

    function test_MintOnPurchaseReturnsMintedTokenId() public {
        uint256 signerPk = 0xA11CE;
        PlucoStorefront storefront = new PlucoStorefront(
            "PLUCO Storefront", "PLUCO", address(this), vm.addr(signerPk), treasury, 250, 750, 10, 5
        );
        PlucoVoucherLib.Voucher memory voucher = PlucoVoucherLib.Voucher({
            creator: artist,
            rangeStart: 1,
            rangeEnd: 3,
            price: 0.1 ether,
            expiresAt: uint64(block.timestamp + 1 days),
            nonce: 1,
            buyer: address(0)
        });
        bytes32 digest =
            keccak256(abi.encodePacked("\x19\x01", storefront.domainSeparator(), storefront.hashVoucher(voucher)));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(signerPk, digest);
        uint256 rangeId = storefront.reserve(voucher, abi.encodePacked(r, s, v));

        vm.deal(buyer, 0.1 ether);
        vm.prank(buyer);
        uint256 minted = storefront.mintOnPurchase{ value: 0.1 ether }(rangeId, 2, "ipfs://piece-2");
        assertEq(minted, 2);
        assertEq(storefront.ownerOf(2), buyer);
        // 2.5% fee to treasury, remainder to creator: unchanged.
        assertEq(storefront.credits(treasury), 0.0025 ether);
        assertEq(storefront.credits(artist), 0.0975 ether);
    }

    function test_FactoryFeeCapConstantMatchesCollection() public {
        PlucoRegistry registry = new PlucoRegistry(address(this));
        PlucoFactory factory = new PlucoFactory(address(this), address(registry), treasury);
        assertEq(factory.MAX_FEE_BPS(), 1_000);
        assertEq(factory.feeBps(), 250);
        vm.expectRevert(PlucoFactory.FeeTooHigh.selector);
        factory.setFeeBps(1_001);
    }
}
