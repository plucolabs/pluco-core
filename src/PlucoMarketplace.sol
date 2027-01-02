// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";
import { ReentrancyGuardTransient } from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";
import { Pausable } from "@openzeppelin/contracts/utils/Pausable.sol";
import { IERC721 } from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { SafeERC20 } from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import { Math } from "@openzeppelin/contracts/utils/math/Math.sol";
import { IPlucoRegistry } from "./interfaces/IPlucoRegistry.sol";

/**
 * @title PlucoMarketplace
 * @notice The one Pluco secondary market: non-custodial listings and fully escrowed
 *         offers, settled in native ETH or an owner-whitelisted ERC-20, in a single
 *         contract. `paymentToken == address(0)` means ETH everywhere.
 *
 *         - Only collections active in {PlucoRegistry} can list or receive offers;
 *           delisting a collection also disables its existing listings and offers.
 *         - Protocol fee is capped at 500 bps (5%); deployment default is 250 bps.
 *         - EIP-2981 royalties are optional. The royalty is capped at
 *           `price - fee`, and a greedy, malformed or reverting royalty
 *           response degrades to royalty = 0, never reverting a sale.
 *         - Proceeds, royalties, fees and offer refunds are pull credits:
 *           ETH in `credits`, ERC-20 in `tokenCredits` (see `creditsOf`).
 *         - ERC-20 pulls are checked by balance delta, so fee-on-transfer or
 *           rebasing-down tokens cannot settle for less than the stated price.
 *           Whitelisting is checked when a listing/offer is created; disabling a
 *           token afterwards does not trap existing escrow (pause to halt sales).
 *         - NFT delivery is `safeTransferFrom`; a buyer contract that cannot
 *           receive ERC-721 cannot silently buy. A seller cannot buy their
 *           own listing (wash sale), mirroring the offer self-accept ban.
 *         - Listings have no expiry: a seller who transfers a listed token
 *           away and later reacquires it (approval intact) makes the stale
 *           listing buyable again at its old price. Sellers must `cancel`.
 *         - Fee/treasury changes apply to settlement of existing listings
 *           and offers; they are not snapshotted at creation.
 */
contract PlucoMarketplace is Ownable, ReentrancyGuardTransient, Pausable {
    using SafeERC20 for IERC20;

    uint96 public constant MAX_FEE_BPS = 500;

    struct Listing {
        address seller;
        address collection;
        uint256 tokenId;
        uint256 price;
        address paymentToken;
        bool active;
    }

    struct Offer {
        address bidder;
        address collection;
        uint256 tokenId;
        uint256 amount;
        address paymentToken;
        uint64 expiresAt;
        bool active;
    }

    IPlucoRegistry public registry;
    address public treasury;
    uint96 public feeBps;

    /// @notice ERC-20 payment tokens the owner has whitelisted for new listings/offers.
    mapping(address => bool) public allowedPaymentTokens;

    uint256 public listingCount;
    mapping(uint256 => Listing) public listings;
    /// @notice collection => tokenId => listingId + 1 (0 = no active listing).
    mapping(address => mapping(uint256 => uint256)) public activeListing;

    /// @notice Withdrawable ETH credits.
    mapping(address => uint256) public credits;
    /// @notice Withdrawable ERC-20 credits: paymentToken => account => amount.
    mapping(address => mapping(address => uint256)) public tokenCredits;

    uint256 public offerCount;
    mapping(uint256 => Offer) public offers;
    mapping(address => mapping(uint256 => uint256[])) private _offersByToken;

    event Listed(
        uint256 indexed listingId,
        address indexed collection,
        uint256 indexed tokenId,
        address seller,
        uint256 price,
        address paymentToken
    );
    event PriceUpdated(uint256 indexed listingId, uint256 price, address paymentToken);
    event Delisted(uint256 indexed listingId);
    event Sold(
        uint256 indexed listingId,
        address indexed buyer,
        uint256 price,
        uint256 royalty,
        uint256 fee,
        address paymentToken
    );
    event Withdrawn(address indexed account, uint256 amount, address paymentToken);
    event WithdrawnTo(address indexed account, address indexed recipient, uint256 amount, address paymentToken);
    event OfferMade(
        uint256 indexed offerId,
        address indexed collection,
        uint256 indexed tokenId,
        address bidder,
        uint256 amount,
        uint64 expiresAt,
        address paymentToken
    );
    event OfferCancelled(uint256 indexed offerId);
    event OfferExpired(uint256 indexed offerId);
    event OfferAccepted(
        uint256 indexed offerId,
        address indexed seller,
        uint256 amount,
        uint256 royalty,
        uint256 fee,
        address paymentToken
    );
    event RegistrySet(address registry);
    event TreasurySet(address treasury);
    event FeeSet(uint96 feeBps);
    event PaymentTokenSet(address indexed paymentToken, bool allowed);

    error ZeroAddress();
    error InvalidRegistry();
    error InvalidPaymentToken();
    error PaymentTokenNotAllowed(address paymentToken);
    error NotRegistered();
    error NotOwnerOfToken();
    error NotApproved();
    error BadPrice();
    error NotSeller();
    error Inactive();
    error WrongValue(uint256 expected);
    error InsufficientReceived(uint256 expected, uint256 received);
    error TransferFailed();
    error FeeTooHigh();
    error NothingToWithdraw();
    error InvalidExpiry();
    error NotBidder();
    error OfferExpiredError();
    error OfferNotExpired();
    error BidderCannotAccept();
    error SellerCannotBuy();
    error OfferPageTooLarge();
    error InvalidCollectionResponse();
    error PriceAboveMax(uint256 price, uint256 maxPrice);
    error PaymentTokenMismatch(address expected, address actual);
    error RenounceDisabled();

    constructor(address owner_, address registry_, address treasury_, uint96 feeBps_) Ownable(owner_) {
        if (registry_ == address(0) || treasury_ == address(0)) revert ZeroAddress();
        if (registry_.code.length == 0) revert InvalidRegistry();
        if (feeBps_ > MAX_FEE_BPS) revert FeeTooHigh();
        registry = IPlucoRegistry(registry_);
        treasury = treasury_;
        feeBps = feeBps_;
    }

    // ------------------------------------------------------------------ views

    /// @notice Withdrawable credit of `account` in `paymentToken` (address(0) = ETH).
    function creditsOf(address paymentToken, address account) external view returns (uint256) {
        return paymentToken == address(0) ? credits[account] : tokenCredits[paymentToken][account];
    }

    // --------------------------------------------------------------- listings

    /// @notice List a token for native ETH.
    function list(address collection, uint256 tokenId, uint256 price)
        external
        nonReentrant
        whenNotPaused
        returns (uint256 listingId)
    {
        return _list(collection, tokenId, price, address(0));
    }

    /// @notice List a token for a whitelisted ERC-20 (`paymentToken != address(0)`).
    function list(address collection, uint256 tokenId, uint256 price, address paymentToken)
        external
        nonReentrant
        whenNotPaused
        returns (uint256 listingId)
    {
        if (paymentToken == address(0)) revert InvalidPaymentToken();
        if (!allowedPaymentTokens[paymentToken]) revert PaymentTokenNotAllowed(paymentToken);
        return _list(collection, tokenId, price, paymentToken);
    }

    function _list(address collection, uint256 tokenId, uint256 price, address paymentToken)
        private
        returns (uint256 listingId)
    {
        if (price == 0) revert BadPrice();
        if (!registry.isActive(collection)) revert NotRegistered();
        if (_ownerOf(collection, tokenId) != msg.sender) revert NotOwnerOfToken();
        if (!_isApproved(collection, tokenId, msg.sender)) revert NotApproved();

        uint256 existing = activeListing[collection][tokenId];
        if (existing != 0) _close(existing - 1);

        listingId = ++listingCount;
        listings[listingId] = Listing({
            seller: msg.sender,
            collection: collection,
            tokenId: tokenId,
            price: price,
            paymentToken: paymentToken,
            active: true
        });
        activeListing[collection][tokenId] = listingId + 1;

        emit Listed(listingId, collection, tokenId, msg.sender, price, paymentToken);
    }

    function updatePrice(uint256 listingId, uint256 price) external nonReentrant {
        Listing storage listing = _listing(listingId);
        if (listing.seller != msg.sender) revert NotSeller();
        if (price == 0) revert BadPrice();
        listing.price = price;
        emit PriceUpdated(listingId, price, listing.paymentToken);
    }

    function cancel(uint256 listingId) external nonReentrant {
        Listing storage listing = _listing(listingId);
        if (listing.seller != msg.sender) revert NotSeller();
        _close(listingId);
    }

    /// @notice Buy a listing. ETH listings require `msg.value == price`; ERC-20
    ///         listings require `msg.value == 0` and pull `price` from the buyer.
    /// @dev Prefer the guarded overload: a seller `updatePrice` front-running
    ///      this call would otherwise raise what an ERC-20 buyer pays.
    function buy(uint256 listingId) external payable nonReentrant whenNotPaused {
        _buy(listingId, type(uint256).max, address(0), false);
    }

    /// @notice Buy with a price ceiling and expected payment token, so a
    ///         front-run price increase or token change reverts instead of
    ///         settling at terms the buyer never saw.
    function buy(uint256 listingId, uint256 maxPrice, address expectedPaymentToken)
        external
        payable
        nonReentrant
        whenNotPaused
    {
        _buy(listingId, maxPrice, expectedPaymentToken, true);
    }

    function _buy(uint256 listingId, uint256 maxPrice, address expectedPaymentToken, bool guarded) private {
        Listing storage listing = _listing(listingId);
        address seller = listing.seller;
        address collection = listing.collection;
        uint256 tokenId = listing.tokenId;
        uint256 price = listing.price;
        address paymentToken = listing.paymentToken;

        if (guarded) {
            if (price > maxPrice) revert PriceAboveMax(price, maxPrice);
            if (paymentToken != expectedPaymentToken) {
                revert PaymentTokenMismatch(expectedPaymentToken, paymentToken);
            }
        }
        if (paymentToken == address(0)) {
            if (msg.value != price) revert WrongValue(price);
        } else if (msg.value != 0) {
            revert WrongValue(0);
        }

        if (msg.sender == seller) revert SellerCannotBuy();
        // Registry delisting must also disable previously created listings.
        if (!registry.isActive(collection)) revert NotRegistered();
        // Listings are non-custodial: the seller must still own the NFT.
        if (_ownerOf(collection, tokenId) != seller) revert NotOwnerOfToken();
        if (!_isApproved(collection, tokenId, seller)) revert NotApproved();

        (uint256 fee, uint256 royalty, address royaltyReceiver, uint256 sellerProceeds) =
            _split(collection, tokenId, price);

        // Effects before interactions; any failed pull/transfer reverts atomically.
        _close(listingId);
        _credit(paymentToken, royaltyReceiver, royalty);
        _credit(paymentToken, treasury, fee);
        _credit(paymentToken, seller, sellerProceeds);

        if (paymentToken != address(0)) _pullExact(paymentToken, msg.sender, price);
        // Emit before the receiver callback so indexers order the sale ahead
        // of any callback-driven activity; a failed transfer reverts it all.
        emit Sold(listingId, msg.sender, price, royalty, fee, paymentToken);
        IERC721(collection).safeTransferFrom(seller, msg.sender, tokenId);
    }

    // ----------------------------------------------------------------- offers

    /// @notice Place a fully escrowed native-ETH offer on a registered NFT.
    function makeOffer(address collection, uint256 tokenId, uint64 expiresAt)
        external
        payable
        nonReentrant
        whenNotPaused
        returns (uint256 offerId)
    {
        if (msg.value == 0) revert BadPrice();
        return _makeOffer(collection, tokenId, msg.value, address(0), expiresAt);
    }

    /// @notice Place a fully escrowed offer in a whitelisted ERC-20.
    function makeOffer(address collection, uint256 tokenId, uint256 amount, address paymentToken, uint64 expiresAt)
        external
        nonReentrant
        whenNotPaused
        returns (uint256 offerId)
    {
        if (amount == 0) revert BadPrice();
        if (paymentToken == address(0)) revert InvalidPaymentToken();
        if (!allowedPaymentTokens[paymentToken]) revert PaymentTokenNotAllowed(paymentToken);
        offerId = _makeOffer(collection, tokenId, amount, paymentToken, expiresAt);
        _pullExact(paymentToken, msg.sender, amount);
    }

    function _makeOffer(address collection, uint256 tokenId, uint256 amount, address paymentToken, uint64 expiresAt)
        private
        returns (uint256 offerId)
    {
        if (expiresAt <= block.timestamp) revert InvalidExpiry();
        if (!registry.isActive(collection)) revert NotRegistered();
        address currentOwner = _ownerOf(collection, tokenId);
        // A zero owner means the token does not exist (a conforming ERC-721
        // reverts in ownerOf instead); escrowing against it can never settle.
        if (currentOwner == address(0) || currentOwner == msg.sender) revert NotOwnerOfToken();
        offerId = ++offerCount;
        offers[offerId] = Offer(msg.sender, collection, tokenId, amount, paymentToken, expiresAt, true);
        _offersByToken[collection][tokenId].push(offerId);
        emit OfferMade(offerId, collection, tokenId, msg.sender, amount, expiresAt, paymentToken);
    }

    /// @notice Cancel an offer; its escrow becomes a withdrawable credit.
    function cancelOffer(uint256 offerId) external nonReentrant {
        Offer storage offer = _activeOffer(offerId);
        if (offer.bidder != msg.sender) revert NotBidder();
        offer.active = false;
        _credit(offer.paymentToken, offer.bidder, offer.amount);
        emit OfferCancelled(offerId);
    }

    /// @notice Anyone may release escrow back to the bidder after an offer expires.
    function expireOffer(uint256 offerId) external nonReentrant {
        Offer storage offer = _activeOffer(offerId);
        if (block.timestamp <= offer.expiresAt) revert OfferNotExpired();
        offer.active = false;
        _credit(offer.paymentToken, offer.bidder, offer.amount);
        emit OfferExpired(offerId);
    }

    /// @notice Current NFT owner accepts a funded offer; settlement is atomic and
    ///         also closes any active listing for the token.
    function acceptOffer(uint256 offerId) external nonReentrant whenNotPaused {
        Offer storage offer = _activeOffer(offerId);
        if (block.timestamp > offer.expiresAt) revert OfferExpiredError();
        address collection = offer.collection;
        address bidder = offer.bidder;
        uint256 tokenId = offer.tokenId;
        uint256 amount = offer.amount;
        address paymentToken = offer.paymentToken;
        if (!registry.isActive(collection)) revert NotRegistered();
        if (_ownerOf(collection, tokenId) != msg.sender) revert NotOwnerOfToken();
        if (msg.sender == bidder) revert BidderCannotAccept();
        if (!_isApproved(collection, tokenId, msg.sender)) revert NotApproved();

        (uint256 fee, uint256 royalty, address royaltyReceiver, uint256 sellerProceeds) =
            _split(collection, tokenId, amount);

        offer.active = false;
        uint256 existing = activeListing[collection][tokenId];
        if (existing != 0) _close(existing - 1);
        _credit(paymentToken, treasury, fee);
        _credit(paymentToken, royaltyReceiver, royalty);
        _credit(paymentToken, msg.sender, sellerProceeds);

        emit OfferAccepted(offerId, msg.sender, amount, royalty, fee, paymentToken);
        IERC721(collection).safeTransferFrom(msg.sender, bidder, tokenId);
    }

    function getOfferCount(address collection, uint256 tokenId) external view returns (uint256) {
        return _offersByToken[collection][tokenId].length;
    }

    /// @notice Paginated offer IDs for a token; consumers must filter inactive/expired.
    function getOffers(address collection, uint256 tokenId, uint256 offset, uint256 limit)
        external
        view
        returns (uint256[] memory ids)
    {
        if (limit > 100) revert OfferPageTooLarge();
        uint256[] storage all = _offersByToken[collection][tokenId];
        if (offset >= all.length || limit == 0) return new uint256[](0);
        uint256 remaining = all.length - offset;
        uint256 count = limit < remaining ? limit : remaining;
        ids = new uint256[](count);
        for (uint256 i; i < count;) {
            ids[i] = all[offset + i];
            unchecked {
                ++i;
            }
        }
    }

    // ------------------------------------------------------------- withdrawals

    /// @notice Withdraw the caller's ETH credits.
    function withdraw() external nonReentrant {
        _withdraw(address(0), msg.sender);
    }

    /// @notice Withdraw the caller's credits in `paymentToken` (address(0) = ETH).
    function withdraw(address paymentToken) external nonReentrant {
        _withdraw(paymentToken, msg.sender);
    }

    /// @notice Withdraw the caller's ETH credits to `recipient`, so a credit
    ///         holder that cannot receive ETH is not stuck forever. Only the
    ///         caller's own credits can move.
    function withdrawTo(address recipient) external nonReentrant {
        _withdrawTo(address(0), recipient);
    }

    /// @notice Withdraw the caller's credits in `paymentToken` to `recipient`
    ///         (address(0) = ETH); see `withdrawTo(address)`.
    function withdrawTo(address paymentToken, address recipient) external nonReentrant {
        _withdrawTo(paymentToken, recipient);
    }

    function _withdrawTo(address paymentToken, address recipient) private {
        if (recipient == address(0)) revert ZeroAddress();
        uint256 amount = _withdraw(paymentToken, recipient, false);
        emit WithdrawnTo(msg.sender, recipient, amount, paymentToken);
    }

    function _withdraw(address paymentToken, address recipient) private returns (uint256) {
        return _withdraw(paymentToken, recipient, true);
    }

    function _withdraw(address paymentToken, address recipient, bool emitWithdrawn) private returns (uint256 amount) {
        if (paymentToken == address(0)) {
            amount = credits[msg.sender];
            if (amount == 0) revert NothingToWithdraw();
            credits[msg.sender] = 0;
            (bool ok,) = payable(recipient).call{ value: amount }("");
            if (!ok) revert TransferFailed();
        } else {
            amount = tokenCredits[paymentToken][msg.sender];
            if (amount == 0) revert NothingToWithdraw();
            tokenCredits[paymentToken][msg.sender] = 0;
            IERC20(paymentToken).safeTransfer(recipient, amount);
        }
        if (emitWithdrawn) emit Withdrawn(msg.sender, amount, paymentToken);
    }

    // -------------------------------------------------------------------- admin

    /// @notice Renouncing would permanently freeze pause/admin while credits
    ///         and escrow remain; transfer ownership instead.
    function renounceOwnership() public pure override {
        revert RenounceDisabled();
    }

    /// @notice Emergency stop for new market activity; refunds/withdrawals stay open.
    function pause() external onlyOwner {
        _pause();
    }

    function unpause() external onlyOwner {
        _unpause();
    }

    function setRegistry(address registry_) external onlyOwner {
        if (registry_ == address(0)) revert ZeroAddress();
        if (registry_.code.length == 0) revert InvalidRegistry();
        registry = IPlucoRegistry(registry_);
        emit RegistrySet(registry_);
    }

    function setTreasury(address treasury_) external onlyOwner {
        if (treasury_ == address(0)) revert ZeroAddress();
        treasury = treasury_;
        emit TreasurySet(treasury_);
    }

    function setFee(uint96 feeBps_) external onlyOwner {
        if (feeBps_ > MAX_FEE_BPS) revert FeeTooHigh();
        feeBps = feeBps_;
        emit FeeSet(feeBps_);
    }

    /// @notice Whitelist or disable an ERC-20 for new listings/offers (owner only).
    /// @dev Disabling never traps existing escrow or credits; use `pause` to halt
    ///      settlement in a compromised token.
    function setPaymentToken(address paymentToken, bool allowed) external onlyOwner {
        if (paymentToken == address(0)) revert InvalidPaymentToken();
        if (allowed && paymentToken.code.length == 0) revert InvalidPaymentToken();
        allowedPaymentTokens[paymentToken] = allowed;
        emit PaymentTokenSet(paymentToken, allowed);
    }

    // ----------------------------------------------------------------- internal

    /// @dev Reserve the protocol fee first, then cap the royalty at what remains.
    function _split(address collection, uint256 tokenId, uint256 price)
        private
        view
        returns (uint256 fee, uint256 royalty, address royaltyReceiver, uint256 sellerProceeds)
    {
        fee = feeBps == 0 ? 0 : Math.mulDiv(price, feeBps, 10_000);
        uint256 available = price - fee;
        (royaltyReceiver, royalty) = _royaltyInfo(collection, tokenId, price);
        if (royaltyReceiver == address(0)) {
            royalty = 0;
        } else if (royalty > available) {
            royalty = available;
        }
        sellerProceeds = available - royalty;
    }

    function _credit(address paymentToken, address account, uint256 amount) private {
        if (amount == 0 || account == address(0)) return;
        if (paymentToken == address(0)) {
            credits[account] += amount;
        } else {
            tokenCredits[paymentToken][account] += amount;
        }
    }

    /// @dev Pull exactly `amount`; fee-on-transfer tokens revert by balance delta.
    function _pullExact(address paymentToken, address from, uint256 amount) private {
        IERC20 token = IERC20(paymentToken);
        uint256 before = token.balanceOf(address(this));
        token.safeTransferFrom(from, address(this), amount);
        uint256 received = token.balanceOf(address(this)) - before;
        if (received != amount) revert InsufficientReceived(amount, received);
    }

    /// @dev Optional EIP-2981 read that can never brick a sale: no interface,
    ///      a malformed response, or a reverting royalty query all mean
    ///      royalty = 0 (royalties are creator-set on their own collection;
    ///      a broken answer must not trap buyers/sellers). Returndata is
    ///      size-checked in assembly before any copy, so a hostile
    ///      collection cannot return-bomb the caller.
    function _royaltyInfo(address collection, uint256 tokenId, uint256 salePrice)
        private
        view
        returns (address receiver, uint256 royalty)
    {
        (bool ok, uint256 supportedWord) =
            _staticWord(collection, abi.encodeWithSignature("supportsInterface(bytes4)", bytes4(0x2a55205a)));
        if (!ok || supportedWord > 1) return (address(0), 0);
        if (supportedWord == 0) return (address(0), 0);

        bytes memory callData = abi.encodeWithSignature("royaltyInfo(uint256,uint256)", tokenId, salePrice);
        uint256 receiverWord;
        assembly {
            let success := staticcall(250000, collection, add(callData, 32), mload(callData), 0, 0)
            if and(success, eq(returndatasize(), 64)) {
                returndatacopy(0, 0, 64)
                receiverWord := mload(0)
                royalty := mload(32)
                ok := 1
            }
            if iszero(and(success, eq(returndatasize(), 64))) { ok := 0 }
        }
        if (!ok || receiverWord >> 160 != 0) return (address(0), 0);
        receiver = address(uint160(receiverWord));
    }

    /// @dev Gas-capped staticcall returning exactly one word, copying
    ///      returndata only after its size is proven to be 32 bytes.
    function _staticWord(address target, bytes memory callData) private view returns (bool ok, uint256 word) {
        assembly {
            let success := staticcall(250000, target, add(callData, 32), mload(callData), 0, 0)
            if and(success, eq(returndatasize(), 32)) {
                returndatacopy(0, 0, 32)
                word := mload(0)
                ok := 1
            }
        }
    }

    /// @dev Gas-capped, strictly decoded collection reads, matching the
    ///      registry/royalty posture: a hostile (fake) collection must not
    ///      burn a counterparty's whole budget or return-bomb `ownerOf` /
    ///      approval checks. `safeTransferFrom` stays uncapped: delivery and
    ///      the receiver callback legitimately need the caller's gas, and a
    ///      failure there reverts settlement atomically.
    function _ownerOf(address collection, uint256 tokenId) private view returns (address) {
        return address(uint160(_collectionWord(collection, abi.encodeWithSignature("ownerOf(uint256)", tokenId))));
    }

    function _isApproved(address collection, uint256 tokenId, address owner_) private view returns (bool) {
        uint256 approved = _collectionWord(collection, abi.encodeWithSignature("getApproved(uint256)", tokenId));
        if (approved == uint256(uint160(address(this)))) return true;
        uint256 forAll = _collectionWord(
            collection, abi.encodeWithSignature("isApprovedForAll(address,address)", owner_, address(this))
        );
        if (forAll > 1) revert InvalidCollectionResponse();
        return forAll == 1;
    }

    function _collectionWord(address collection, bytes memory callData) private view returns (uint256 word) {
        bool ok;
        (ok, word) = _staticWord(collection, callData);
        if (!ok) revert InvalidCollectionResponse();
        if (word >> 160 != 0) revert InvalidCollectionResponse();
    }

    function _listing(uint256 listingId) private view returns (Listing storage listing) {
        listing = listings[listingId];
        if (listing.seller == address(0) || !listing.active) revert Inactive();
    }

    function _activeOffer(uint256 offerId) private view returns (Offer storage offer) {
        offer = offers[offerId];
        if (!offer.active || offer.bidder == address(0)) revert Inactive();
    }

    function _close(uint256 listingId) private {
        Listing storage listing = listings[listingId];
        listing.active = false;
        emit Delisted(listingId);
        if (activeListing[listing.collection][listing.tokenId] == listingId + 1) {
            delete activeListing[listing.collection][listing.tokenId];
        }
    }
}
