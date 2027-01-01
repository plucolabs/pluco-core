// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { Test } from "forge-std/Test.sol";
import { ERC20 } from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import { IERC721Receiver } from "@openzeppelin/contracts/token/ERC721/IERC721Receiver.sol";
import { ECDSA } from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import { PlucoRegistry } from "../src/PlucoRegistry.sol";
import { PlucoMarketplace } from "../src/PlucoMarketplace.sol";
import { PlucoFactory } from "../src/PlucoFactory.sol";
import { PlucoCollection } from "../src/PlucoCollection.sol";
import { PlucoStorefront } from "../src/PlucoStorefront.sol";
import { PlucoCreatorAttestation } from "../src/PlucoCreatorAttestation.sol";
import { PlucoVoucherLib } from "../src/libraries/PlucoVoucherLib.sol";

/// @notice Credit holder with no receive hook: plain `withdraw()` can never
///         pay it, `withdrawTo` is the escape hatch.
contract CombCreditHolder {
    function withdrawMarket(PlucoMarketplace market) external {
        market.withdraw();
    }

    function withdrawMarketTo(PlucoMarketplace market, address recipient) external {
        market.withdrawTo(recipient);
    }
}

contract CombMockToken is ERC20 {
    constructor() ERC20("Mock", "MOCK") { }

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

/// @notice Buyer that records storefront state observed inside the mint callback.
contract CombStorefrontBuyer is IERC721Receiver {
    PlucoStorefront public storefront;
    string public uriSeen;
    uint256 public supplySeen;

    constructor(PlucoStorefront storefront_) {
        storefront = storefront_;
    }

    function buy(uint256 rangeId, uint256 tokenId, string calldata uri) external payable {
        storefront.mintOnPurchase{ value: msg.value }(rangeId, tokenId, uri);
    }

    function onERC721Received(address, address, uint256 tokenId, bytes calldata) external returns (bytes4) {
        uriSeen = storefront.tokenURI(tokenId);
        supplySeen = storefront.totalSupply();
        return IERC721Receiver.onERC721Received.selector;
    }
}

/// @notice Public minter that records collection state inside the mint callback.
contract CombCollectionMinter is IERC721Receiver {
    PlucoCollection public collection;
    string public uriSeen;

    constructor(PlucoCollection collection_) {
        collection = collection_;
    }

    function mint(string calldata uri) external payable {
        collection.mint{ value: msg.value }(uri);
    }

    function onERC721Received(address, address, uint256 tokenId, bytes calldata) external returns (bytes4) {
        uriSeen = collection.tokenURI(tokenId);
        return IERC721Receiver.onERC721Received.selector;
    }
}

/// @notice ERC-1271 wallet usable as the storefront voucher signer.
contract Comb1271Wallet {
    address public immutable signer;

    constructor(address signer_) {
        signer = signer_;
    }

    function isValidSignature(bytes32 digest, bytes calldata signature) external view returns (bytes4) {
        (address recovered, ECDSA.RecoverError err,) = ECDSA.tryRecover(digest, signature);
        if (err == ECDSA.RecoverError.NoError && recovered == signer) return 0x1626ba7e;
        return 0xffffffff;
    }
}

/// @notice ERC-1271 creator that tries to reenter `attest` with the same
///         authorization during signature validation. Validation runs under
///         STATICCALL, so the probe is view-only and encodes the outcome in
///         its return value: magic only when the reentry was blocked.
contract CombReentrantAttester {
    PlucoCreatorAttestation public attestation;
    PlucoCreatorAttestation.ClaimAuthorization public auth;
    bytes public signature;

    function configure(
        PlucoCreatorAttestation attestation_,
        PlucoCreatorAttestation.ClaimAuthorization calldata auth_,
        bytes calldata signature_
    ) external {
        attestation = attestation_;
        auth = auth_;
        signature = signature_;
    }

    function isValidSignature(bytes32, bytes calldata) external view returns (bytes4) {
        // Validation itself runs under STATICCALL; attempt the reentry the
        // same way a hostile wallet could. Magic only when it is blocked
        // (consumed nonce + static context), so the outer claim proceeds.
        (bool reentered,) =
            address(attestation).staticcall(abi.encodeCall(PlucoCreatorAttestation.attest, (auth, signature)));
        return reentered ? bytes4(0xffffffff) : bytes4(0x1626ba7e);
    }
}

/// @notice Registered collection whose royaltyInfo burns gas forever.
contract CombGasBurnerCollection {
    address public immutable artist;
    address public immutable seller;
    address public immutable market;

    constructor(address artist_, address seller_, address market_) {
        artist = artist_;
        seller = seller_;
        market = market_;
    }

    function owner() external view returns (address) {
        return artist;
    }

    function supportsInterface(bytes4 interfaceId) external pure returns (bool) {
        return interfaceId == 0x80ac58cd || interfaceId == 0x5b5e139f || interfaceId == 0x2a55205a
            || interfaceId == 0x01ffc9a7;
    }

    function ownerOf(uint256) external view returns (address) {
        return seller;
    }

    function getApproved(uint256) external view returns (address) {
        return market;
    }

    function isApprovedForAll(address, address) external pure returns (bool) {
        return true;
    }

    function royaltyInfo(uint256, uint256) external pure returns (address, uint256) {
        uint256 x;
        while (true) {
            x++;
        }
        return (address(0), x);
    }
}

/// @notice Factory creator that tries a nested `create` from the first-mint callback.
contract CombNestedCreator is IERC721Receiver {
    PlucoFactory public factory;
    bool public nestedAttempted;
    bool public nestedBlocked;

    constructor(PlucoFactory factory_) {
        factory = factory_;
    }

    function launch() external returns (address) {
        return factory.create("Nested", "NEST", 750, "ipfs://piece-1");
    }

    function onERC721Received(address, address, uint256, bytes calldata) external returns (bytes4) {
        if (!nestedAttempted) {
            nestedAttempted = true;
            try factory.create("Inner", "IN", 750, "ipfs://inner") {
                nestedBlocked = false;
            } catch {
                nestedBlocked = true;
            }
        }
        return IERC721Receiver.onERC721Received.selector;
    }
}

/// @notice Marketplace buyer that tries to relist inside the buy callback.
contract CombRelistBuyer is IERC721Receiver {
    PlucoMarketplace public market;
    PlucoCollection public art;
    bool public relistAttempted;
    bool public relistBlocked;

    constructor(PlucoMarketplace market_, PlucoCollection art_) {
        market = market_;
        art = art_;
    }

    function buy(uint256 listingId) external payable {
        market.buy{ value: msg.value }(listingId);
    }

    function onERC721Received(address, address, uint256 tokenId, bytes calldata) external returns (bytes4) {
        relistAttempted = true;
        art.setApprovalForAll(address(market), true);
        try market.list(address(art), tokenId, 2 ether) {
            relistBlocked = false;
        } catch {
            relistBlocked = true;
        }
        return IERC721Receiver.onERC721Received.selector;
    }
}

contract PlucoAdversarialCombTest is Test {
    event DefaultRoyaltyUpdated(address indexed receiver, uint96 feeBps);

    PlucoRegistry internal registry;
    PlucoMarketplace internal market;
    PlucoFactory internal factory;
    PlucoCollection internal art;

    address internal artist = makeAddr("artist");
    address internal seller = makeAddr("seller");
    address internal buyer = makeAddr("buyer");
    address internal treasury = makeAddr("treasury");
    address internal other = makeAddr("other");

    uint256 internal constant PRICE = 1 ether;

    function setUp() public {
        registry = new PlucoRegistry(address(this));
        market = new PlucoMarketplace(address(this), address(registry), treasury, 250);
        factory = new PlucoFactory(address(this), address(registry), treasury);
        registry.setRegistrar(address(factory), true);
        art = new PlucoCollection("Originals", "PLUCO", 10, 0, 0, artist, artist, 750, treasury, 250);
        vm.prank(artist);
        art.ownerMint(seller, "ipfs://piece-1");
        vm.prank(artist);
        registry.register(address(art), "Originals", "Art", "");
        vm.deal(buyer, 10 ether);
        vm.deal(seller, 10 ether);
    }

    function _list() internal returns (uint256 listingId) {
        vm.startPrank(seller);
        art.setApprovalForAll(address(market), true);
        listingId = market.list(address(art), 1, PRICE);
        vm.stopPrank();
    }

    function test_SellerCannotBuyOwnListing() public {
        uint256 listingId = _list();
        vm.prank(seller);
        vm.expectRevert(PlucoMarketplace.SellerCannotBuy.selector);
        market.buy{ value: PRICE }(listingId);
        // Listing survives and a real buyer can still settle it.
        vm.prank(buyer);
        market.buy{ value: PRICE }(listingId);
        assertEq(art.ownerOf(1), buyer);
    }

    function test_BuyCallbackCannotRelistInsideSettlement() public {
        uint256 listingId = _list();
        CombRelistBuyer relister = new CombRelistBuyer(market, art);
        vm.deal(address(relister), PRICE);
        relister.buy{ value: PRICE }(listingId);
        assertTrue(relister.relistAttempted());
        assertTrue(relister.relistBlocked());
        assertEq(art.ownerOf(1), address(relister));
        assertEq(market.activeListing(address(art), 1), 0);
    }

    function test_WithdrawToRescuesCreditsOfNonReceivingHolder() public {
        CombCreditHolder holder = new CombCreditHolder();
        // Royalty receiver is the non-receiving holder.
        PlucoCollection royaltyArt =
            new PlucoCollection("Royalty", "ROY", 10, 0, 0, artist, address(holder), 750, treasury, 250);
        vm.prank(artist);
        royaltyArt.ownerMint(seller, "ipfs://piece-1");
        vm.prank(artist);
        registry.register(address(royaltyArt), "Royalty", "Art", "");
        vm.startPrank(seller);
        royaltyArt.setApprovalForAll(address(market), true);
        uint256 listingId = market.list(address(royaltyArt), 1, PRICE);
        vm.stopPrank();
        vm.prank(buyer);
        market.buy{ value: PRICE }(listingId);

        uint256 royalty = (PRICE * 750) / 10_000;
        assertEq(market.credits(address(holder)), royalty);
        vm.expectRevert(PlucoMarketplace.TransferFailed.selector);
        holder.withdrawMarket(market);
        assertEq(market.credits(address(holder)), royalty);

        vm.expectRevert(PlucoMarketplace.ZeroAddress.selector);
        holder.withdrawMarketTo(market, address(0));
        uint256 before = other.balance;
        holder.withdrawMarketTo(market, other);
        assertEq(other.balance - before, royalty);
        assertEq(market.credits(address(holder)), 0);
    }

    function test_WithdrawToMovesOnlyCallersErc20Credits() public {
        CombMockToken token = new CombMockToken();
        market.setPaymentToken(address(token), true);
        token.mint(buyer, 1_000);
        vm.startPrank(seller);
        art.setApprovalForAll(address(market), true);
        uint256 listingId = market.list(address(art), 1, 1_000, address(token));
        vm.stopPrank();
        vm.startPrank(buyer);
        token.approve(address(market), 1_000);
        market.buy(listingId);
        vm.stopPrank();

        uint256 sellerCredit = market.tokenCredits(address(token), seller);
        assertGt(sellerCredit, 0);
        vm.prank(seller);
        market.withdrawTo(address(token), other);
        assertEq(token.balanceOf(other), sellerCredit);
        assertEq(market.tokenCredits(address(token), seller), 0);
        // A stranger cannot move the treasury's credits.
        vm.prank(other);
        vm.expectRevert(PlucoMarketplace.NothingToWithdraw.selector);
        market.withdrawTo(address(token), other);
    }

    function test_RoyaltyGasBurnerCannotBurnBuyersWholeBudget() public {
        CombGasBurnerCollection burner = new CombGasBurnerCollection(artist, seller, address(market));
        vm.prank(artist);
        registry.register(address(burner), "Burner", "Art", "");
        vm.prank(seller);
        uint256 listingId = market.list(address(burner), 1, PRICE);

        uint256 gasBefore = gasleft();
        vm.prank(buyer);
        (bool ok,) = address(market).call{ value: PRICE, gas: 3_000_000 }(
            abi.encodeWithSelector(bytes4(keccak256("buy(uint256)")), listingId)
        );
        uint256 gasUsed = gasBefore - gasleft();
        assertFalse(ok);
        // Royalty staticcalls are capped at 250k each; total burn stays far
        // below the 3M stipend the buyer offered.
        assertLt(gasUsed, 1_000_000);
    }

    function test_CollectionUriVisibleInsideMintCallback() public {
        PlucoCollection paid = new PlucoCollection("Paid", "PAID", 10, PRICE, 0, artist, artist, 750, treasury, 250);
        vm.prank(artist);
        paid.setSaleOpen(true);
        CombCollectionMinter minter = new CombCollectionMinter(paid);
        vm.deal(address(minter), PRICE);
        minter.mint{ value: PRICE }("ipfs://piece-1");
        assertEq(minter.uriSeen(), "ipfs://piece-1");
    }

    function test_CollectionWithdrawToAndRoyaltyEvent() public {
        PlucoCollection paid = new PlucoCollection("Paid", "PAID", 10, PRICE, 0, artist, artist, 750, treasury, 250);
        vm.prank(artist);
        paid.setSaleOpen(true);
        vm.prank(buyer);
        paid.mint{ value: PRICE }("ipfs://piece-1");
        uint256 fee = (PRICE * 250) / 10_000;
        vm.prank(treasury);
        vm.expectRevert(PlucoCollection.ZeroAddress.selector);
        paid.withdrawTo(payable(address(0)));
        uint256 before = other.balance;
        vm.prank(treasury);
        paid.withdrawTo(payable(other));
        assertEq(other.balance - before, fee);
        assertEq(paid.credits(treasury), 0);

        vm.expectEmit(true, false, false, true, address(paid));
        emit DefaultRoyaltyUpdated(other, 1_000);
        vm.prank(artist);
        paid.setDefaultRoyalty(other, 1_000);
    }

    function _storefront(address signer_) internal returns (PlucoStorefront) {
        return new PlucoStorefront("Storefront", "PLUCO", address(this), signer_, treasury, 250, 750, 10, 5);
    }

    function _voucher() internal view returns (PlucoVoucherLib.Voucher memory) {
        return PlucoVoucherLib.Voucher({
            creator: artist,
            rangeStart: 1,
            rangeEnd: 3,
            price: PRICE,
            expiresAt: uint64(block.timestamp + 1 days),
            nonce: 1,
            buyer: address(0)
        });
    }

    function _signVoucher(PlucoStorefront storefront, PlucoVoucherLib.Voucher memory voucher, uint256 pk)
        internal
        view
        returns (bytes memory)
    {
        bytes32 digest =
            keccak256(abi.encodePacked("\x19\x01", storefront.domainSeparator(), storefront.hashVoucher(voucher)));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(pk, digest);
        return abi.encodePacked(r, s, v);
    }

    function test_StorefrontEmptyTokenUriReverts() public {
        uint256 signerPk = 0xA11CE;
        PlucoStorefront storefront = _storefront(vm.addr(signerPk));
        PlucoVoucherLib.Voucher memory voucher = _voucher();
        uint256 rangeId = storefront.reserve(voucher, _signVoucher(storefront, voucher, signerPk));
        vm.prank(buyer);
        vm.expectRevert(PlucoStorefront.EmptyTokenURI.selector);
        storefront.mintOnPurchase{ value: PRICE }(rangeId, 1, "");
        assertEq(storefront.totalSupply(), 0);
        assertEq(storefront.credits(artist), 0);
    }

    function test_StorefrontUriAndSupplyVisibleInsideMintCallback() public {
        uint256 signerPk = 0xA11CE;
        PlucoStorefront storefront = _storefront(vm.addr(signerPk));
        PlucoVoucherLib.Voucher memory voucher = _voucher();
        uint256 rangeId = storefront.reserve(voucher, _signVoucher(storefront, voucher, signerPk));
        CombStorefrontBuyer callbackBuyer = new CombStorefrontBuyer(storefront);
        vm.deal(address(callbackBuyer), PRICE);
        callbackBuyer.buy{ value: PRICE }(rangeId, 1, "ipfs://piece-1");
        assertEq(callbackBuyer.uriSeen(), "ipfs://piece-1");
        assertEq(callbackBuyer.supplySeen(), 1);
        assertEq(storefront.totalSupply(), 1);

        // Creator credits can also be rescued to another recipient.
        uint256 creatorCredit = storefront.credits(artist);
        assertGt(creatorCredit, 0);
        uint256 before = other.balance;
        vm.prank(artist);
        storefront.withdrawTo(payable(other));
        assertEq(other.balance - before, creatorCredit);
    }

    function test_StorefrontAcceptsErc1271VoucherSigner() public {
        uint256 signerPk = 0xA11CE;
        Comb1271Wallet wallet = new Comb1271Wallet(vm.addr(signerPk));
        PlucoStorefront storefront = _storefront(address(wallet));
        PlucoVoucherLib.Voucher memory voucher = _voucher();
        uint256 rangeId = storefront.reserve(voucher, _signVoucher(storefront, voucher, signerPk));
        assertEq(rangeId, 1);
        vm.prank(buyer);
        storefront.mintOnPurchase{ value: PRICE }(rangeId, 1, "ipfs://piece-1");
        assertEq(storefront.ownerOf(1), buyer);
    }

    function test_StorefrontGarbageSignatureRevertsInvalidSigner() public {
        PlucoStorefront storefront = _storefront(vm.addr(0xA11CE));
        vm.expectRevert(PlucoStorefront.InvalidSigner.selector);
        storefront.reserve(_voucher(), hex"deadbeef");
    }

    function test_StorefrontRangeSizeCannotExceedSupply() public {
        vm.expectRevert(PlucoStorefront.BadRangeSize.selector);
        new PlucoStorefront("S", "S", address(this), other, treasury, 250, 750, 10, 11);
    }

    function test_AttestationReentrant1271CannotDuplicateClaim() public {
        PlucoCreatorAttestation attestation = new PlucoCreatorAttestation();
        CombReentrantAttester creatorWallet = new CombReentrantAttester();
        PlucoCreatorAttestation.ClaimAuthorization memory auth = PlucoCreatorAttestation.ClaimAuthorization({
            collection: address(art),
            tokenId: 1,
            creator: address(creatorWallet),
            statementHash: keccak256("statement"),
            contentHash: keccak256("content"),
            evidenceURI: "ipfs://evidence",
            nonce: 0,
            deadline: uint64(block.timestamp + 1 days),
            validUntil: 0
        });
        creatorWallet.configure(attestation, auth, hex"1234");
        bytes32 id = attestation.attest(auth, hex"1234");
        assertEq(attestation.nonces(address(creatorWallet)), 1);
        assertTrue(attestation.isClaimActive(id));
        assertFalse(attestation.getClaimById(id).superseded);
    }

    function test_FactoryEmptySymbolAndNestedCreateBlocked() public {
        vm.prank(artist);
        vm.expectRevert(PlucoFactory.EmptySymbol.selector);
        factory.create("Name", "", 750, "ipfs://piece-1");

        CombNestedCreator creator = new CombNestedCreator(factory);
        address collection = creator.launch();
        assertTrue(creator.nestedAttempted());
        assertTrue(creator.nestedBlocked());
        assertEq(factory.collectionCount(), 1);
        assertTrue(registry.isActive(collection));
        assertEq(registry.artistOf(collection), address(creator));
    }

    function test_PaginatedCreatorAndArtistReads() public {
        vm.startPrank(artist);
        address first = factory.create("One", "ONE", 750, "ipfs://1");
        address second = factory.create("Two", "TWO", 750, "ipfs://2");
        vm.stopPrank();

        address[] memory pageOne = factory.collectionsByCreatorPage(artist, 0, 1);
        assertEq(pageOne.length, 1);
        assertEq(pageOne[0], first);
        address[] memory pageTwo = factory.collectionsByCreatorPage(artist, 1, 1);
        assertEq(pageTwo[0], second);
        assertEq(factory.collectionsByCreatorPage(artist, 2, 1).length, 0);
        vm.expectRevert(PlucoFactory.PageTooLarge.selector);
        factory.collectionsByCreatorPage(artist, 0, 101);

        // Registry artist index stays correct across an ownership sync that
        // moves a collection between artists with several entries.
        vm.prank(artist);
        PlucoCollection(first).transferOwnership(other);
        vm.prank(other);
        registry.syncArtist(first);
        address[] memory artistPage = registry.collectionsByArtistPage(artist, 0, 100);
        assertEq(artistPage.length, 2); // Originals + Two
        address[] memory otherPage = registry.collectionsByArtistPage(other, 0, 100);
        assertEq(otherPage.length, 1);
        assertEq(otherPage[0], first);
        vm.expectRevert(PlucoRegistry.PageTooLarge.selector);
        registry.collectionsByArtistPage(artist, 0, 101);
    }
}
