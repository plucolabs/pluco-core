// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { ERC721 } from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import { ERC721URIStorage } from "@openzeppelin/contracts/token/ERC721/extensions/ERC721URIStorage.sol";
import { ERC2981 } from "@openzeppelin/contracts/token/common/ERC2981.sol";
import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";
import { ReentrancyGuardTransient } from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";
import { ERC721Utils } from "@openzeppelin/contracts/token/ERC721/utils/ERC721Utils.sol";
import { Math } from "@openzeppelin/contracts/utils/math/Math.sol";

/**
 * @title PlucoCollection
 * @notice One creator's collection: ERC-721 with per-token URIs, EIP-2981 royalties
 *         and an optional paid public mint. Deployed per creator by {PlucoFactory}
 *         (full deploy, not a clone) or directly.
 *
 *         - Supply, mint price and per-wallet limit are immutable at deploy.
 *           `maxPerWallet == 0` means no per-wallet limit below max supply.
 *         - Public `mint(uri)` pays exactly `mintPrice` while the sale is open.
 *           The protocol fee (cap 1_000 bps, deployment default 250) is credited
 *           to the treasury for pull withdrawal; the rest accrues as proceeds
 *           the owner withdraws with `withdrawProceeds`.
 *         - `ownerMint` / `ownerMintBatch` mint free to any recipient, ignoring
 *           sale state and wallet limits (studio pieces, collabs, giveaways).
 *         - Protocol fee and treasury are immutable at deploy: the collection
 *           owner is the creator, so a mutable fee would let every creator
 *           zero or redirect the protocol's primary-mint fee. Factory fee
 *           changes apply to collections created afterwards only.
 *         - Default royalty is capped at 2_000 bps (20%). `royaltyInfo`
 *           returns (address(0), 0) for unminted token ids (mirroring
 *           {PlucoStorefront}) and never overflows on huge sale prices.
 *         - Provenance can be committed exactly once.
 */
contract PlucoCollection is ERC721, ERC721URIStorage, ERC2981, Ownable, ReentrancyGuardTransient {
    uint96 public constant MAX_FEE_BPS = 1_000;
    uint96 public constant MAX_ROYALTY_BPS = 2_000;
    /// @notice Caps for owner-set display strings (see PlucoRegistry caps).
    uint256 public constant MAX_CONTRACT_URI_LENGTH = 512;
    uint256 public constant MAX_PROVENANCE_LENGTH = 512;
    uint256 public constant MAX_NAME_LENGTH = 128;
    uint256 public constant MAX_SYMBOL_LENGTH = 32;
    uint256 public constant MAX_TOKEN_URI_LENGTH = 512;

    uint256 public immutable maxSupply;
    uint256 public immutable mintPrice;
    uint256 public immutable maxPerWallet;

    uint256 public totalMinted;
    uint256 public proceedsBalance;
    bool public saleOpen;
    string public provenance;
    bool public provenanceFrozen;

    /// @notice Protocol-fee recipient, fixed at deploy (see contract docs).
    address public immutable treasury;
    /// @notice Protocol fee in bps, fixed at deploy (see contract docs).
    uint96 public immutable feeBps;

    /// @notice EIP-2981 default royalty receiver/bps (source of truth for
    ///         `royaltyInfo`; tracked here so a zero receiver with 0 bps is
    ///         a valid "no royalty" state and amounts use `Math.mulDiv`).
    address public royaltyReceiver;
    uint96 public royaltyBps;

    mapping(address => uint256) public mintedBy;
    /// @notice Withdrawable protocol-fee credits (pull pattern).
    mapping(address => uint256) public credits;

    /// @notice Collection-level metadata URI, read by marketplaces via contractURI().
    string private _contractURI;

    event ContractURIUpdated(string uri);
    event SaleToggled(bool open);
    event ProvenanceCommitted(string provenanceHash);
    event ArtMinted(address indexed to, uint256 indexed tokenId, string uri);
    event FeeAccrued(address indexed treasury, uint256 amount);
    event DefaultRoyaltyUpdated(address indexed receiver, uint96 feeBps);
    event Withdrawn(address indexed account, uint256 amount);
    event WithdrawnTo(address indexed account, address indexed recipient, uint256 amount);
    event ProceedsWithdrawn(address indexed recipient, uint256 amount);

    error ZeroAddress();
    error SaleClosed();
    error SoldOut();
    error WrongPrice(uint256 expected, uint256 sent);
    error WalletLimit(uint256 limit);
    error BadSupply();
    error EmptyName();
    error EmptySymbol();
    error FeeTooHigh();
    error RoyaltyTooHigh();
    error InvalidRoyaltyReceiver();
    error EmptyTokenURI();
    error EmptyBatch();
    error ProvenanceAlreadyCommitted();
    error EmptyProvenance();
    error NothingToWithdraw();
    error TransferFailed();
    error ContractURITooLong();
    error ProvenanceTooLong();
    error NameTooLong();
    error SymbolTooLong();
    error TokenURITooLong();
    error RenounceDisabled();

    constructor(
        string memory name_,
        string memory symbol_,
        uint256 maxSupply_,
        uint256 mintPrice_,
        uint256 maxPerWallet_,
        address owner_,
        address royaltyReceiver_,
        uint96 royaltyBps_,
        address treasury_,
        uint96 feeBps_
    ) ERC721(name_, symbol_) Ownable(owner_) {
        if (bytes(name_).length == 0) revert EmptyName();
        if (bytes(name_).length > MAX_NAME_LENGTH) revert NameTooLong();
        if (bytes(symbol_).length == 0) revert EmptySymbol();
        if (bytes(symbol_).length > MAX_SYMBOL_LENGTH) revert SymbolTooLong();
        if (maxSupply_ == 0) revert BadSupply();
        if (treasury_ == address(0)) revert ZeroAddress();
        if (feeBps_ > MAX_FEE_BPS) revert FeeTooHigh();
        if (royaltyBps_ > MAX_ROYALTY_BPS) revert RoyaltyTooHigh();

        maxSupply = maxSupply_;
        mintPrice = mintPrice_;
        maxPerWallet = maxPerWallet_ == 0 ? maxSupply_ : maxPerWallet_;
        treasury = treasury_;
        feeBps = feeBps_;
        _applyDefaultRoyalty(royaltyReceiver_, royaltyBps_);
        emit DefaultRoyaltyUpdated(royaltyReceiver_, royaltyBps_);
    }

    /// @notice Alias of `totalMinted` for ERC-721 supply readers.
    function totalSupply() external view returns (uint256) {
        return totalMinted;
    }

    /// @notice Public mint while the sale is open; pays exactly `mintPrice`.
    function mint(string calldata uri) external payable nonReentrant returns (uint256 tokenId) {
        if (!saleOpen) revert SaleClosed();
        if (totalMinted >= maxSupply) revert SoldOut();
        if (msg.value != mintPrice) revert WrongPrice(mintPrice, msg.value);
        if (mintedBy[msg.sender] >= maxPerWallet) revert WalletLimit(maxPerWallet);
        if (bytes(uri).length == 0) revert EmptyTokenURI();
        if (bytes(uri).length > MAX_TOKEN_URI_LENGTH) revert TokenURITooLong();

        // Accounting before the safe-mint callback.
        uint256 fee = (mintPrice == 0 || feeBps == 0) ? 0 : Math.mulDiv(mintPrice, feeBps, 10_000);
        if (fee > 0) {
            credits[treasury] += fee;
            emit FeeAccrued(treasury, fee);
        }
        proceedsBalance += mintPrice - fee;
        mintedBy[msg.sender] += 1;

        tokenId = _mintTo(msg.sender, uri);
    }

    /// @notice Mint directly to `to` without payment or wallet limit (owner only).
    function ownerMint(address to, string calldata uri) external onlyOwner nonReentrant returns (uint256 tokenId) {
        if (to == address(0)) revert ZeroAddress();
        if (bytes(uri).length == 0) revert EmptyTokenURI();
        if (bytes(uri).length > MAX_TOKEN_URI_LENGTH) revert TokenURITooLong();
        if (totalMinted >= maxSupply) revert SoldOut();
        tokenId = _mintTo(to, uri);
    }

    /// @notice Mint one token per URI to `to`, in order (owner only). Atomic:
    ///         the whole batch reverts if it would exceed max supply.
    function ownerMintBatch(address to, string[] calldata uris)
        external
        onlyOwner
        nonReentrant
        returns (uint256 firstTokenId)
    {
        if (to == address(0)) revert ZeroAddress();
        if (uris.length == 0) revert EmptyBatch();
        if (totalMinted + uris.length > maxSupply) revert SoldOut();
        firstTokenId = totalMinted + 1;
        for (uint256 i; i < uris.length; ++i) {
            if (bytes(uris[i]).length == 0) revert EmptyTokenURI();
            if (bytes(uris[i]).length > MAX_TOKEN_URI_LENGTH) revert TokenURITooLong();
            _mintTo(to, uris[i]);
        }
    }

    /// @dev Mint, set the URI and emit before the receiver callback, so a
    ///      contract recipient never observes a token with an empty URI and
    ///      indexers see ArtMinted before any callback-driven activity. A
    ///      rejecting receiver still reverts the whole mint atomically.
    function _mintTo(address to, string calldata uri) private returns (uint256 tokenId) {
        tokenId = ++totalMinted;
        _mint(to, tokenId);
        _setTokenURI(tokenId, uri);
        emit ArtMinted(to, tokenId, uri);
        ERC721Utils.checkOnERC721Received(msg.sender, address(0), to, tokenId, "");
    }

    /// @notice Renouncing would lock proceeds and freeze the sale; transfer instead.
    function renounceOwnership() public pure override {
        revert RenounceDisabled();
    }

    /// @notice Open or close the public mint (owner only).
    function setSaleOpen(bool open) external onlyOwner {
        saleOpen = open;
        emit SaleToggled(open);
    }

    /// @notice Commit the provenance hash once; later calls revert (owner only).
    function setProvenance(string calldata provenanceHash) external onlyOwner {
        if (provenanceFrozen) revert ProvenanceAlreadyCommitted();
        if (bytes(provenanceHash).length == 0) revert EmptyProvenance();
        if (bytes(provenanceHash).length > MAX_PROVENANCE_LENGTH) revert ProvenanceTooLong();
        provenance = provenanceHash;
        provenanceFrozen = true;
        emit ProvenanceCommitted(provenanceHash);
    }

    /// @notice Update the EIP-2981 default royalty, capped at 2_000 bps (owner only).
    /// @dev `(address(0), 0)` clears the royalty; a zero receiver with a
    ///      non-zero bps reverts instead of silently burning royalties.
    function setDefaultRoyalty(address receiver, uint96 feeNumerator) external onlyOwner {
        _applyDefaultRoyalty(receiver, feeNumerator);
        emit DefaultRoyaltyUpdated(receiver, feeNumerator);
    }

    function _applyDefaultRoyalty(address receiver, uint96 feeNumerator) private {
        if (feeNumerator > MAX_ROYALTY_BPS) revert RoyaltyTooHigh();
        if (receiver == address(0) && feeNumerator != 0) revert InvalidRoyaltyReceiver();
        royaltyReceiver = receiver;
        royaltyBps = feeNumerator;
        // Keep the ERC2981 base storage in sync for any super call path;
        // it rejects a zero receiver, hence the address(this)/0 placeholder
        // for the cleared state (amount is 0 either way).
        _setDefaultRoyalty(receiver == address(0) ? address(this) : receiver, feeNumerator);
    }

    /// @notice EIP-2981 royalty for `tokenId`; (address(0), 0) when unminted.
    /// @dev Token ids are sequential from 1 with no burn, so
    ///      `1 <= tokenId <= totalMinted` is exact existence. `Math.mulDiv`
    ///      keeps huge sale prices from overflowing (the ERC2981 base
    ///      multiplies directly and would revert).
    function royaltyInfo(uint256 tokenId, uint256 salePrice)
        public
        view
        override(ERC2981)
        returns (address receiver, uint256 royaltyAmount)
    {
        if (tokenId == 0 || tokenId > totalMinted) return (address(0), 0);
        return (royaltyReceiver, Math.mulDiv(salePrice, royaltyBps, 10_000));
    }

    /// @notice Withdraw the caller's accrued protocol-fee credits.
    function withdraw() external nonReentrant {
        uint256 amount = _withdrawCredits(payable(msg.sender));
        emit Withdrawn(msg.sender, amount);
    }

    /// @notice Withdraw the caller's credits to `recipient` instead of the
    ///         caller, so a credit holder that cannot receive ETH (a contract
    ///         without a receive hook) is not stuck forever. Only the caller's
    ///         own credits can move.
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

    /// @notice Withdraw accrued primary-mint proceeds to `recipient` (owner only).
    function withdrawProceeds(address payable recipient) external onlyOwner nonReentrant {
        if (recipient == address(0)) revert ZeroAddress();
        uint256 amount = proceedsBalance;
        if (amount == 0) revert NothingToWithdraw();
        proceedsBalance = 0;
        (bool ok,) = recipient.call{ value: amount }("");
        if (!ok) revert TransferFailed();
        emit ProceedsWithdrawn(recipient, amount);
    }

    /// @notice Collection-level metadata URI (name, description, image, banner).
    function contractURI() public view returns (string memory) {
        return _contractURI;
    }

    function setContractURI(string calldata uri) external onlyOwner {
        if (bytes(uri).length > MAX_CONTRACT_URI_LENGTH) revert ContractURITooLong();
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
