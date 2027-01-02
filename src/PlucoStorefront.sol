// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { ERC721 } from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import { ERC721URIStorage } from "@openzeppelin/contracts/token/ERC721/extensions/ERC721URIStorage.sol";
import { ERC2981 } from "@openzeppelin/contracts/token/common/ERC2981.sol";
import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";
import { ReentrancyGuardTransient } from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";
import { ERC721Utils } from "@openzeppelin/contracts/token/ERC721/utils/ERC721Utils.sol";
import { SignatureChecker } from "@openzeppelin/contracts/utils/cryptography/SignatureChecker.sol";
import { EIP712 } from "@openzeppelin/contracts/utils/cryptography/EIP712.sol";
import { Math } from "@openzeppelin/contracts/utils/math/Math.sol";
import { PlucoVoucherLib } from "./libraries/PlucoVoucherLib.sol";
import { PlucoRangeLib } from "./libraries/PlucoRangeLib.sol";

/**
 * @title PlucoStorefront
 * @notice Primary-sale storefront: a voucher signed by the configured
 *         `voucherSigner` (EIP-712, domain "PLUCOStorefront" version "1")
 *         reserves a token range with a per-token price and expiry. The
 *         reservation consumes the voucher hash and its nonce once. Buyers
 *         then mint tokens from the reserved range on purchase; each purchase
 *         splits the price between the protocol fee credited to `treasury`
 *         and the remainder credited to the range creator (pull withdrawals).
 *         EIP-2981 royalties map minted tokens back to their creator.
 *         Vouchers can be invalidated by the owner.
 *
 *         The voucher signer may be an EOA or an ERC-1271 contract wallet.
 *         Rotating the signer invalidates every outstanding voucher signed
 *         by the previous signer. Fee/royalty changes apply to mints from
 *         already-reserved ranges (not snapshotted in the voucher), and an
 *         expired or invalidated range's unminted token ids are never
 *         reusable: the signer must reserve fresh ids.
 *
 *         Voucher hashing is defined once in {PlucoVoucherLib}; range length
 *         and containment checks use {PlucoRangeLib}. Overlap on reserve is
 *         checked per token id (bounded by `maxRangeSize`) instead of scanning
 *         every existing range, which would grow without bound.
 */
contract PlucoStorefront is ERC721, ERC721URIStorage, ERC2981, Ownable, ReentrancyGuardTransient, EIP712 {
    struct Range {
        bytes32 voucherHash;
        address creator;
        address buyer;
        uint256 start;
        uint256 end;
        uint256 price;
        uint64 expiresAt;
    }

    /// @notice EIP-712 voucher typehash, defined once in PlucoVoucherLib.
    bytes32 public constant VOUCHER_TYPEHASH = PlucoVoucherLib.VOUCHER_TYPEHASH;

    uint256 public immutable maxSupply;
    uint256 public immutable maxRangeSize;

    // Packed two per slot: voucherSigner+feeBps, treasury+royaltyBps.
    address public voucherSigner;
    uint96 public feeBps;
    address public treasury;
    uint96 public royaltyBps;

    uint256 public totalSupply;
    uint256 public rangeCount;

    mapping(uint256 => Range) public ranges;
    mapping(uint256 => uint256) public tokenRange;
    mapping(uint256 => address) public tokenCreator;
    mapping(bytes32 => uint256) public voucherRange;
    mapping(bytes32 => bool) public usedVouchers;
    mapping(bytes32 => bool) public invalidatedVouchers;
    mapping(uint256 => bool) public usedNonces;
    mapping(address => uint256) public credits;
    mapping(uint256 => bool) public mintedToken;

    /// @notice Collection-level metadata URI, read via contractURI().
    string private _contractURI;

    event RangeReserved(
        uint256 indexed rangeId,
        bytes32 indexed voucherHash,
        address indexed creator,
        address buyer,
        uint256 rangeStart,
        uint256 rangeEnd,
        uint256 price,
        uint64 expiresAt
    );
    event Mint(uint256 indexed tokenId, address indexed buyer, address indexed creator, uint256 price, uint256 fee);
    event VoucherRedeemed(
        bytes32 indexed voucherHash,
        uint256 indexed rangeId,
        uint256 indexed tokenId,
        address buyer,
        address creator,
        uint256 price,
        uint256 fee
    );
    event VoucherInvalidated(bytes32 indexed voucherHash);
    event VoucherSignerSet(address voucherSigner);
    event TreasurySet(address treasury);
    event FeeSet(uint96 feeBps);
    event RoyaltySet(uint96 royaltyBps);
    event Withdrawn(address indexed account, uint256 amount);
    event WithdrawnTo(address indexed account, address indexed recipient, uint256 amount);
    event ContractURIUpdated(string uri);

    error ZeroAddress();
    error FeeTooHigh();
    error RoyaltyTooHigh();
    error BadSupply();
    error BadRangeSize();
    error BadPrice();
    error BadRange();
    error RangeExceedsCap();
    error RangeTooLarge();
    error RangeOverlap();
    error RangeNotReserved();
    error VoucherExpired();
    error VoucherIsInvalidated();
    error VoucherAlreadyUsed();
    error NonceAlreadyUsed();
    error InvalidSigner();
    error TokenOutOfRange();
    error TokenAlreadyMinted();
    error WrongValue(uint256 expected, uint256 sent);
    error CapReached();
    error NotVoucherBuyer();
    error NothingToWithdraw();
    error EmptyTokenURI();
    error TransferFailed();
    error EmptyName();
    error EmptySymbol();
    error NameTooLong();
    error SymbolTooLong();
    error TokenURITooLong();
    error RenounceDisabled();
    error BatchTooLarge();
    error ContractURITooLong();

    constructor(
        string memory name_,
        string memory symbol_,
        address owner_,
        address voucherSigner_,
        address treasury_,
        uint96 feeBps_,
        uint96 royaltyBps_,
        uint256 maxSupply_,
        uint256 maxRangeSize_
    ) ERC721(name_, symbol_) Ownable(owner_) EIP712(PlucoVoucherLib.DOMAIN_NAME, PlucoVoucherLib.DOMAIN_VERSION) {
        if (bytes(name_).length == 0) revert EmptyName();
        if (bytes(name_).length > 128) revert NameTooLong();
        if (bytes(symbol_).length == 0) revert EmptySymbol();
        if (bytes(symbol_).length > 32) revert SymbolTooLong();
        if (voucherSigner_ == address(0) || treasury_ == address(0)) revert ZeroAddress();
        if (feeBps_ > 1_000) revert FeeTooHigh();
        if (royaltyBps_ > 2_000) revert RoyaltyTooHigh();
        if (maxSupply_ == 0 || maxSupply_ > type(uint128).max) revert BadSupply();
        if (maxRangeSize_ == 0 || maxRangeSize_ > maxSupply_ || maxRangeSize_ > 1_000) revert BadRangeSize();

        voucherSigner = voucherSigner_;
        treasury = treasury_;
        feeBps = feeBps_;
        royaltyBps = royaltyBps_;
        maxSupply = maxSupply_;
        maxRangeSize = maxRangeSize_;
    }

    /// @notice EIP-712 struct hash of a voucher (PlucoVoucherLib is the definition).
    function hashVoucher(PlucoVoucherLib.Voucher calldata voucher) public pure returns (bytes32) {
        return PlucoVoucherLib.hashVoucher(voucher);
    }

    /// @notice EIP-712 domain separator of this storefront.
    function domainSeparator() external view returns (bytes32) {
        return _domainSeparatorV4();
    }

    /// @notice Reserve the token range authorised by a signed voucher.
    /// @param voucher Signed voucher fields; its hash and nonce are consumed once.
    /// @param signature EIP-712 signature of the voucher by the current voucherSigner.
    /// @return rangeId Id of the newly reserved range.
    function reserve(PlucoVoucherLib.Voucher calldata voucher, bytes calldata signature)
        external
        nonReentrant
        returns (uint256 rangeId)
    {
        bytes32 voucherHash = hashVoucher(voucher);
        if (block.timestamp > voucher.expiresAt) revert VoucherExpired();
        if (invalidatedVouchers[voucherHash]) revert VoucherIsInvalidated();
        if (usedVouchers[voucherHash]) revert VoucherAlreadyUsed();
        if (usedNonces[voucher.nonce]) revert NonceAlreadyUsed();
        if (!SignatureChecker.isValidSignatureNow(voucherSigner, _hashTypedDataV4(voucherHash), signature)) {
            revert InvalidSigner();
        }

        if (voucher.creator == address(0)) revert ZeroAddress();
        if (voucher.price == 0) revert BadPrice();
        if (voucher.rangeStart == 0 || voucher.rangeEnd < voucher.rangeStart) revert BadRange();
        if (voucher.rangeEnd > maxSupply) revert RangeExceedsCap();
        uint256 packedRange = PlucoRangeLib.encodeRange(uint128(voucher.rangeStart), uint128(voucher.rangeEnd));
        if (PlucoRangeLib.rangeLength(packedRange) > maxRangeSize) revert RangeTooLarge();

        rangeId = ++rangeCount;
        ranges[rangeId] = Range({
            voucherHash: voucherHash,
            creator: voucher.creator,
            buyer: voucher.buyer,
            start: voucher.rangeStart,
            end: voucher.rangeEnd,
            price: voucher.price,
            expiresAt: voucher.expiresAt
        });
        voucherRange[voucherHash] = rangeId;
        usedVouchers[voucherHash] = true;
        usedNonces[voucher.nonce] = true;

        // Single pass: claim each id, reverting (and rolling back the ids
        // claimed so far in this call) on the first overlap.
        for (uint256 id = voucher.rangeStart; id <= voucher.rangeEnd; ++id) {
            if (tokenRange[id] != 0) revert RangeOverlap();
            tokenRange[id] = rangeId;
        }

        emit RangeReserved(
            rangeId,
            voucherHash,
            voucher.creator,
            voucher.buyer,
            voucher.rangeStart,
            voucher.rangeEnd,
            voucher.price,
            voucher.expiresAt
        );
    }

    /// @notice Mint one token from a reserved range on purchase.
    /// @param rangeId Reserved range to mint from.
    /// @param tokenId Token id inside the range to mint.
    /// @param tokenURI_ Metadata URI for the token.
    /// @return mintedTokenId The minted token id.
    function mintOnPurchase(uint256 rangeId, uint256 tokenId, string calldata tokenURI_)
        external
        payable
        nonReentrant
        returns (uint256 mintedTokenId)
    {
        if (totalSupply >= maxSupply) revert CapReached();

        Range storage range = ranges[rangeId];
        if (rangeId == 0 || range.voucherHash == bytes32(0)) revert RangeNotReserved();
        if (invalidatedVouchers[range.voucherHash]) revert VoucherIsInvalidated();
        if (block.timestamp > range.expiresAt) revert VoucherExpired();
        if (range.buyer != address(0) && msg.sender != range.buyer) revert NotVoucherBuyer();
        if (!PlucoRangeLib.contains(PlucoRangeLib.encodeRange(uint128(range.start), uint128(range.end)), tokenId)) {
            revert TokenOutOfRange();
        }
        if (mintedToken[tokenId]) revert TokenAlreadyMinted();
        if (bytes(tokenURI_).length == 0) revert EmptyTokenURI();
        if (bytes(tokenURI_).length > 512) revert TokenURITooLong();
        if (msg.value != range.price) revert WrongValue(range.price, msg.value);

        mintedToken[tokenId] = true;
        tokenCreator[tokenId] = range.creator;

        uint256 fee = feeBps == 0 ? 0 : Math.mulDiv(range.price, feeBps, 10_000);
        uint256 proceeds = range.price - fee;
        if (fee > 0) credits[treasury] += fee;
        if (proceeds > 0) credits[range.creator] += proceeds;

        // Mint, set URI/supply and emit before the receiver callback, so a
        // contract buyer never observes an empty URI or stale totalSupply
        // and indexers order the mint ahead of callback-driven activity. A
        // rejecting receiver still reverts the whole purchase atomically.
        _mint(msg.sender, tokenId);
        _setTokenURI(tokenId, tokenURI_);
        unchecked {
            ++totalSupply;
        }
        emit Mint(tokenId, msg.sender, range.creator, range.price, fee);
        emit VoucherRedeemed(range.voucherHash, rangeId, tokenId, msg.sender, range.creator, range.price, fee);
        ERC721Utils.checkOnERC721Received(msg.sender, address(0), msg.sender, tokenId, "");
        return tokenId;
    }

    /// @notice Invalidate voucher hashes; blocks future reserve and further mints from reserved ranges.
    /// @param voucherHashes Voucher struct hashes to invalidate.
    function invalidateVouchers(bytes32[] calldata voucherHashes) external onlyOwner {
        if (voucherHashes.length > 256) revert BatchTooLarge();
        for (uint256 i = 0; i < voucherHashes.length; ++i) {
            bytes32 voucherHash = voucherHashes[i];
            if (!invalidatedVouchers[voucherHash]) {
                invalidatedVouchers[voucherHash] = true;
                emit VoucherInvalidated(voucherHash);
            }
        }
    }

    /// @notice Withdraw the caller's accrued sale proceeds and fees.
    function withdraw() external nonReentrant {
        uint256 amount = _withdrawCredits(payable(msg.sender));
        emit Withdrawn(msg.sender, amount);
    }

    /// @notice Withdraw the caller's credits to `recipient`, so a credit
    ///         holder that cannot receive ETH is not stuck forever. Only the
    ///         caller's own credits can move.
    function withdrawTo(address payable recipient) external nonReentrant {
        if (recipient == address(0)) revert ZeroAddress();
        uint256 amount = _withdrawCredits(recipient);
        emit WithdrawnTo(msg.sender, recipient, amount);
    }

    function _withdrawCredits(address payable recipient) private returns (uint256 amount) {
        amount = credits[msg.sender];
        if (amount == 0) revert NothingToWithdraw();
        credits[msg.sender] = 0;
        (bool ok,) = recipient.call{ value: amount }("");
        if (!ok) revert TransferFailed();
    }

    /// @notice Renouncing would freeze signer/treasury/fee admin.
    function renounceOwnership() public pure override {
        revert RenounceDisabled();
    }

    /// @notice Update the address allowed to sign vouchers (owner only).
    function setVoucherSigner(address voucherSigner_) external onlyOwner {
        if (voucherSigner_ == address(0)) revert ZeroAddress();
        voucherSigner = voucherSigner_;
        emit VoucherSignerSet(voucherSigner_);
    }

    /// @notice Update the treasury receiving protocol fees (owner only).
    function setTreasury(address treasury_) external onlyOwner {
        if (treasury_ == address(0)) revert ZeroAddress();
        treasury = treasury_;
        emit TreasurySet(treasury_);
    }

    /// @notice Update the protocol fee in basis points, capped at 1_000 (owner only).
    function setFeeBps(uint96 feeBps_) external onlyOwner {
        if (feeBps_ > 1_000) revert FeeTooHigh();
        feeBps = feeBps_;
        emit FeeSet(feeBps_);
    }

    /// @notice Update the EIP-2981 royalty in basis points, capped at 2_000 (owner only).
    function setRoyaltyBps(uint96 royaltyBps_) external onlyOwner {
        if (royaltyBps_ > 2_000) revert RoyaltyTooHigh();
        royaltyBps = royaltyBps_;
        emit RoyaltySet(royaltyBps_);
    }

    /// @notice EIP-2981 royalty receiver and amount for a sale of `tokenId` at `salePrice`.
    function royaltyInfo(uint256 tokenId, uint256 salePrice)
        public
        view
        override(ERC2981)
        returns (address receiver, uint256 royaltyAmount)
    {
        if (!mintedToken[tokenId]) return (address(0), 0);
        address creator = tokenCreator[tokenId];
        if (creator == address(0)) creator = owner();
        return (creator, Math.mulDiv(salePrice, royaltyBps, 10_000));
    }

    /// @notice Collection-level metadata URI (name, description, image, banner),
    ///         mirroring {PlucoCollection} so marketplaces can render the
    ///         storefront collection page.
    function contractURI() public view returns (string memory) {
        return _contractURI;
    }

    function setContractURI(string calldata uri) external onlyOwner {
        if (bytes(uri).length > 512) revert ContractURITooLong();
        _contractURI = uri;
        emit ContractURIUpdated(uri);
    }

    function tokenURI(uint256 tokenId) public view override(ERC721, ERC721URIStorage) returns (string memory) {
        return super.tokenURI(tokenId);
    }

    function supportsInterface(bytes4 interfaceId)
        public
        view
        override(ERC721, ERC721URIStorage, ERC2981)
        returns (bool)
    {
        return super.supportsInterface(interfaceId);
    }
}
