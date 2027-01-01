// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";
import { ReentrancyGuardTransient } from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";
import { PlucoCollection } from "./PlucoCollection.sol";
import { PlucoRegistry } from "./PlucoRegistry.sol";

/**
 * @title PlucoFactory
 * @notice Deploys one {PlucoCollection} per creator launch and registers it in
 *         {PlucoRegistry} in the same transaction, so a collection can never
 *         exist unregistered or be registered to the wrong artist.
 *
 *         Full deploy, not minimal-proxy clones: each collection is a complete,
 *         self-contained contract (no shared implementation that could be
 *         upgraded or bricked under existing creators, and explorer verification
 *         shows the real code at the collection address). The tradeoff is gas:
 *         a full collection deploy costs roughly an order of magnitude more
 *         than a clone. See README for measured deploy gas.
 *
 *         The factory must be an authorized registrar on the registry
 *         (`registry.setRegistrar(factory, true)`, done by the deploy script);
 *         otherwise `create` reverts atomically and nothing is deployed.
 */
contract PlucoFactory is Ownable, ReentrancyGuardTransient {
    uint96 public constant DEFAULT_FEE_BPS = 250;
    /// @notice Mirrors PlucoCollection.MAX_FEE_BPS (the collection enforces it).
    uint96 public constant MAX_FEE_BPS = 1_000;
    uint256 public constant DEFAULT_MAX_SUPPLY = 200;
    /// @notice Default per-wallet cap for the simple launch, so opening a
    ///         free mint cannot be drained by one wallet. Full `create`
    ///         params can set any limit (0 = max supply).
    uint256 public constant DEFAULT_MAX_PER_WALLET = 10;

    struct CreateParams {
        string name;
        string symbol;
        string category;
        string metadataURI;
        uint256 maxSupply;
        uint256 mintPrice;
        uint256 maxPerWallet;
        uint96 royaltyBps;
        string firstTokenURI;
    }

    PlucoRegistry public immutable registry;
    address public treasury;
    uint96 public feeBps;

    address[] public collections;
    mapping(address => address[]) private _byCreator;

    event CollectionCreated(address indexed collection, address indexed creator, string name, string symbol);
    event TreasurySet(address treasury);
    event FeeSet(uint96 feeBps);

    error ZeroAddress();
    error InvalidRegistry();
    error EmptyName();
    error EmptySymbol();
    error FeeTooHigh();
    error PageTooLarge();
    error RenounceDisabled();

    constructor(address owner_, address registry_, address treasury_) Ownable(owner_) {
        if (registry_ == address(0) || treasury_ == address(0)) revert ZeroAddress();
        if (registry_.code.length == 0) revert InvalidRegistry();
        registry = PlucoRegistry(registry_);
        treasury = treasury_;
        feeBps = DEFAULT_FEE_BPS;
    }

    /**
     * @notice Launch a collection with full terms and register it atomically.
     * @param params name/symbol/category/metadataURI (registry + contractURI),
     *        maxSupply/mintPrice/maxPerWallet (0 maxPerWallet = max supply),
     *        royaltyBps to the creator (cap 2_000), and firstTokenURI (when
     *        non-empty, token 1 is minted to the creator in the same tx).
     * @return collection Address of the created, registered collection.
     */
    function create(CreateParams calldata params) external nonReentrant returns (address collection) {
        return _create(params);
    }

    /**
     * @notice Launch with defaults: max supply 200, free public mint (sale closed
     *         until the creator opens it), first piece minted to the creator.
     * @param firstTokenURI_ Metadata URI for token 1 (must be non-empty).
     */
    function create(string calldata name_, string calldata symbol_, uint96 royaltyBps_, string calldata firstTokenURI_)
        external
        nonReentrant
        returns (address collection)
    {
        if (bytes(firstTokenURI_).length == 0) revert PlucoCollection.EmptyTokenURI();
        CreateParams memory params;
        params.name = name_;
        params.symbol = symbol_;
        params.maxSupply = DEFAULT_MAX_SUPPLY;
        params.maxPerWallet = DEFAULT_MAX_PER_WALLET;
        params.royaltyBps = royaltyBps_;
        params.firstTokenURI = firstTokenURI_;
        return _create(params);
    }

    function _create(CreateParams memory params) private returns (address collection) {
        if (bytes(params.name).length == 0) revert EmptyName();
        if (bytes(params.name).length > 128) revert PlucoCollection.NameTooLong();
        if (bytes(params.symbol).length == 0) revert EmptySymbol();
        if (bytes(params.symbol).length > 32) revert PlucoCollection.SymbolTooLong();
        if (bytes(params.category).length > 64) revert PlucoRegistry.CategoryTooLong();
        if (bytes(params.metadataURI).length > 512) revert PlucoRegistry.MetadataURITooLong();
        if (bytes(params.firstTokenURI).length > 512) revert PlucoCollection.TokenURITooLong();
        address creator = msg.sender;
        collection = _deploy(params, creator);
        registry.registerFor(collection, creator, params.name, params.category, params.metadataURI);
        collections.push(collection);
        _byCreator[creator].push(collection);
        emit CollectionCreated(collection, creator, params.name, params.symbol);
    }

    /// @dev The factory owns the collection only inside this transaction: it
    ///      mints the first piece (if any), then hands ownership to the creator
    ///      before registration verifies the creator as owner.
    function _deploy(CreateParams memory params, address creator) private returns (address collection) {
        PlucoCollection created = new PlucoCollection(
            params.name,
            params.symbol,
            params.maxSupply,
            params.mintPrice,
            params.maxPerWallet,
            address(this),
            creator,
            params.royaltyBps,
            treasury,
            feeBps
        );
        collection = address(created);
        if (bytes(params.metadataURI).length != 0) created.setContractURI(params.metadataURI);
        if (bytes(params.firstTokenURI).length != 0) created.ownerMint(creator, params.firstTokenURI);
        created.transferOwnership(creator);
    }

    /// @notice Total number of collections created by this factory.
    function collectionCount() external view returns (uint256) {
        return collections.length;
    }

    /// @notice Paginated global collection list (max 100 per page).
    function collectionsPage(uint256 offset, uint256 limit) external view returns (address[] memory out) {
        if (limit > 100) revert PageTooLarge();
        if (offset >= collections.length || limit == 0) return new address[](0);
        uint256 remaining = collections.length - offset;
        uint256 count = limit < remaining ? limit : remaining;
        out = new address[](count);
        for (uint256 i; i < count;) {
            out[i] = collections[offset + i];
            unchecked {
                ++i;
            }
        }
    }

    /// @notice Renouncing would freeze fee/treasury for future launches.
    function renounceOwnership() public pure override {
        revert RenounceDisabled();
    }

    /// @notice Collections created by `creator`, in creation order.
    /// @dev Unbounded: prefer `collectionsByCreatorPage` for creators with
    ///      many launches so RPC responses stay bounded.
    function collectionsByCreator(address creator) external view returns (address[] memory) {
        return _byCreator[creator];
    }

    /// @notice Paginated collections created by `creator` (max 100 per page).
    function collectionsByCreatorPage(address creator, uint256 offset, uint256 limit)
        external
        view
        returns (address[] memory out)
    {
        if (limit > 100) revert PageTooLarge();
        address[] storage all = _byCreator[creator];
        if (offset >= all.length || limit == 0) return new address[](0);
        uint256 remaining = all.length - offset;
        uint256 count = limit < remaining ? limit : remaining;
        out = new address[](count);
        for (uint256 i; i < count;) {
            out[i] = all[offset + i];
            unchecked {
                ++i;
            }
        }
    }

    /// @notice Treasury for collections created from now on (owner only).
    function setTreasury(address treasury_) external onlyOwner {
        if (treasury_ == address(0)) revert ZeroAddress();
        treasury = treasury_;
        emit TreasurySet(treasury_);
    }

    /// @notice Primary-mint fee for collections created from now on, cap 1_000.
    function setFeeBps(uint96 feeBps_) external onlyOwner {
        if (feeBps_ > MAX_FEE_BPS) revert FeeTooHigh();
        feeBps = feeBps_;
        emit FeeSet(feeBps_);
    }
}
