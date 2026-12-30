// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { ERC721 } from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import { ERC721URIStorage } from "@openzeppelin/contracts/token/ERC721/extensions/ERC721URIStorage.sol";
import { ERC2981 } from "@openzeppelin/contracts/token/common/ERC2981.sol";
import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";
import { ReentrancyGuard } from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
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
 *         - Default royalty is capped at 2_000 bps (20%).
 *         - Provenance can be committed exactly once.
 */
contract PlucoCollection is ERC721, ERC721URIStorage, ERC2981, Ownable, ReentrancyGuard {
    uint96 public constant MAX_FEE_BPS = 1_000;
    uint96 public constant MAX_ROYALTY_BPS = 2_000;

    uint256 public immutable maxSupply;
    uint256 public immutable mintPrice;
    uint256 public immutable maxPerWallet;

    uint256 public totalMinted;
    uint256 public proceedsBalance;
    bool public saleOpen;
    string public provenance;
    bool public provenanceFrozen;

    address public treasury;
    uint96 public feeBps;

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
    event TreasurySet(address treasury);
    event FeeSet(uint96 feeBps);
    event Withdrawn(address indexed account, uint256 amount);
    event ProceedsWithdrawn(address indexed recipient, uint256 amount);

    error ZeroAddress();
    error SaleClosed();
    error SoldOut();
    error WrongPrice(uint256 expected, uint256 sent);
    error WalletLimit(uint256 limit);
    error BadSupply();
    error FeeTooHigh();
    error RoyaltyTooHigh();
    error EmptyTokenURI();
    error EmptyBatch();
    error ProvenanceAlreadyCommitted();
    error EmptyProvenance();
    error NothingToWithdraw();
    error TransferFailed();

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
        if (maxSupply_ == 0) revert BadSupply();
        if (treasury_ == address(0)) revert ZeroAddress();
        if (feeBps_ > MAX_FEE_BPS) revert FeeTooHigh();
        if (royaltyBps_ > MAX_ROYALTY_BPS) revert RoyaltyTooHigh();

        maxSupply = maxSupply_;
        mintPrice = mintPrice_;
        maxPerWallet = maxPerWallet_ == 0 ? maxSupply_ : maxPerWallet_;
        treasury = treasury_;
        feeBps = feeBps_;
        _setDefaultRoyalty(royaltyReceiver_, royaltyBps_);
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

        // Accounting before the safe-mint callback.
        uint256 fee = Math.mulDiv(mintPrice, feeBps, 10_000);
        if (fee > 0) {
            credits[treasury] += fee;
            emit FeeAccrued(treasury, fee);
        }
        proceedsBalance += mintPrice - fee;
        mintedBy[msg.sender] += 1;

        tokenId = _mintTo(msg.sender, uri);
    }

    /// @notice Mint directly to `to` without payment or wallet limit (owner only).
    function ownerMint(address to, string calldata uri) external onlyOwner returns (uint256 tokenId) {
        if (to == address(0)) revert ZeroAddress();
        if (bytes(uri).length == 0) revert EmptyTokenURI();
        if (totalMinted >= maxSupply) revert SoldOut();
        tokenId = _mintTo(to, uri);
    }

    /// @notice Mint one token per URI to `to`, in order (owner only). Atomic:
    ///         the whole batch reverts if it would exceed max supply.
    function ownerMintBatch(address to, string[] calldata uris) external onlyOwner returns (uint256 firstTokenId) {
        if (to == address(0)) revert ZeroAddress();
        if (uris.length == 0) revert EmptyBatch();
        if (totalMinted + uris.length > maxSupply) revert SoldOut();
        firstTokenId = totalMinted + 1;
        for (uint256 i; i < uris.length; ++i) {
            if (bytes(uris[i]).length == 0) revert EmptyTokenURI();
            _mintTo(to, uris[i]);
        }
    }

    function _mintTo(address to, string calldata uri) private returns (uint256 tokenId) {
        tokenId = ++totalMinted;
        _safeMint(to, tokenId);
        _setTokenURI(tokenId, uri);
        emit ArtMinted(to, tokenId, uri);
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
        provenance = provenanceHash;
        provenanceFrozen = true;
        emit ProvenanceCommitted(provenanceHash);
    }

    /// @notice Update the EIP-2981 default royalty, capped at 2_000 bps (owner only).
    function setDefaultRoyalty(address receiver, uint96 feeNumerator) external onlyOwner {
        if (feeNumerator > MAX_ROYALTY_BPS) revert RoyaltyTooHigh();
        _setDefaultRoyalty(receiver, feeNumerator);
    }

    /// @notice Update the fee treasury address (owner only).
    function setTreasury(address treasury_) external onlyOwner {
        if (treasury_ == address(0)) revert ZeroAddress();
        treasury = treasury_;
        emit TreasurySet(treasury_);
    }

    /// @notice Update the protocol fee in basis points, capped at 1_000 (owner only).
    function setFeeBps(uint96 feeBps_) external onlyOwner {
        if (feeBps_ > MAX_FEE_BPS) revert FeeTooHigh();
        feeBps = feeBps_;
        emit FeeSet(feeBps_);
    }

    /// @notice Withdraw the caller's accrued protocol-fee credits.
    function withdraw() external nonReentrant {
        uint256 amount = credits[msg.sender];
        if (amount == 0) revert NothingToWithdraw();
        credits[msg.sender] = 0;
        (bool ok,) = payable(msg.sender).call{ value: amount }("");
        if (!ok) revert TransferFailed();
        emit Withdrawn(msg.sender, amount);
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
