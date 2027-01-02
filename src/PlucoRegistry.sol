// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";
import { IPlucoRegistry } from "./interfaces/IPlucoRegistry.sol";

/// @dev Minimal ownership interface used for collection-artist verification.
interface ICollectionOwner {
    function owner() external view returns (address);
}

/**
 * @title PlucoRegistry
 * @notice The open index of Pluco collections: who the artist is, what the
 *         collection is, and whether it is currently shown. Marketplaces,
 *         galleries and indexers read from this one contract.
 *
 *         Registration requires proof of control: the caller (or, for
 *         `registerFor`, the named artist) must be the collection's current
 *         `owner()`, and the collection must answer ERC-721 + ERC-721Metadata
 *         interface checks strictly. Ownerless collections are rejected rather
 *         than attributed to whoever registered them first.
 *
 *         Authorized registrars (the {PlucoFactory}) may register a collection
 *         for its artist atomically at deploy time via `registerFor`; the
 *         artist-ownership check is identical.
 */
contract PlucoRegistry is Ownable, IPlucoRegistry {
    bytes4 private constant ERC721_INTERFACE_ID = 0x80ac58cd;
    bytes4 private constant ERC721_METADATA_INTERFACE_ID = 0x5b5e139f;

    /// @notice String caps keep `page()` payloads bounded: 100 entries with
    ///         unbounded name/category/metadata strings would make the
    ///         paged read unusable for RPC consumers. Caps are generous
    ///         for ipfs/https URIs and display names.
    uint256 public constant MAX_NAME_LENGTH = 128;
    uint256 public constant MAX_CATEGORY_LENGTH = 64;
    uint256 public constant MAX_METADATA_URI_LENGTH = 512;

    struct Collection {
        address collection;
        address artist;
        string name;
        string category;
        string metadataURI;
        uint64 registeredAt;
        bool active;
    }

    mapping(address => Collection) private _collections;
    address[] private _all;
    mapping(address => address[]) private _byArtist;
    /// @dev collection => index in `_byArtist[artist]`, so `syncArtist`
    ///      removal is O(1) instead of a scan that grows with the artist's
    ///      collection count.
    mapping(address => uint256) private _artistIndex;

    /// @notice Contracts allowed to call `registerFor` (e.g. PlucoFactory).
    mapping(address => bool) public registrars;

    event CollectionRegistered(address indexed collection, address indexed artist, string name, string category);
    event CollectionStatusChanged(address indexed collection, bool active);
    event CollectionMetadataUpdated(address indexed collection, string metadataURI);
    event CollectionNameCategoryUpdated(address indexed collection, string name, string category);
    event CollectionArtistChanged(
        address indexed collection, address indexed previousArtist, address indexed newArtist
    );
    event RegistrarSet(address indexed registrar, bool authorized);

    error ZeroAddress();
    error NotContract();
    error NotERC721();
    error NotERC721Metadata();
    error InvalidOwnershipResponse();
    error ArtistOnly();
    error NotRegistrar();
    error AlreadyRegistered(address collection);
    error NotFound(address collection);
    error EmptyName();
    error PageTooLarge();
    error NameTooLong();
    error CategoryTooLong();
    error MetadataURITooLong();
    error RenounceDisabled();

    constructor(address owner_) Ownable(owner_) { }

    /// @notice Renouncing would freeze registrar/admin forever.
    function renounceOwnership() public pure override {
        revert RenounceDisabled();
    }

    /// @notice Authorize or revoke a registrar contract (registry owner only).
    function setRegistrar(address registrar, bool authorized) external onlyOwner {
        if (registrar == address(0)) revert ZeroAddress();
        registrars[registrar] = authorized;
        emit RegistrarSet(registrar, authorized);
    }

    /// @notice Register a collection only when the caller is its current owner().
    function register(address collection, string calldata name, string calldata category, string calldata metadataURI)
        external
        returns (bool)
    {
        return _register(collection, msg.sender, name, category, metadataURI);
    }

    /// @notice Register `collection` for `artist` (authorized registrars only).
    /// @dev `artist` must be the collection's current owner, exactly as in `register`.
    function registerFor(
        address collection,
        address artist,
        string calldata name,
        string calldata category,
        string calldata metadataURI
    ) external returns (bool) {
        if (!registrars[msg.sender]) revert NotRegistrar();
        return _register(collection, artist, name, category, metadataURI);
    }

    function _register(
        address collection,
        address artist,
        string calldata name,
        string calldata category,
        string calldata metadataURI
    ) private returns (bool) {
        if (collection == address(0) || artist == address(0)) revert ZeroAddress();
        if (collection.code.length == 0) revert NotContract();
        if (_collections[collection].collection != address(0)) revert AlreadyRegistered(collection);
        if (bytes(name).length == 0) revert EmptyName();
        if (bytes(name).length > MAX_NAME_LENGTH) revert NameTooLong();
        if (bytes(category).length > MAX_CATEGORY_LENGTH) revert CategoryTooLong();
        if (bytes(metadataURI).length > MAX_METADATA_URI_LENGTH) revert MetadataURITooLong();

        _requireInterface(collection, ERC721_INTERFACE_ID, NotERC721.selector);
        _requireInterface(collection, ERC721_METADATA_INTERFACE_ID, NotERC721Metadata.selector);

        if (_currentOwner(collection) != artist) revert ArtistOnly();

        _collections[collection] = Collection({
            collection: collection,
            artist: artist,
            name: name,
            category: category,
            metadataURI: metadataURI,
            registeredAt: uint64(block.timestamp),
            active: true
        });
        _all.push(collection);
        _artistIndex[collection] = _byArtist[artist].length;
        _byArtist[artist].push(collection);

        emit CollectionRegistered(collection, artist, name, category);
        return true;
    }

    /// @notice Synchronize the recorded artist after collection ownership changes.
    /// @dev Permissionless: artist is derived from live `owner()`, so anyone
    ///      may refresh a stale snapshot (e.g. new owner is a multisig).
    function syncArtist(address collection) external returns (address artist) {
        Collection storage item = _collections[collection];
        if (item.collection == address(0)) revert NotFound(collection);
        artist = _currentOwner(collection);
        address previous = item.artist;
        if (previous != artist) {
            item.artist = artist;
            _removeArtistCollection(previous, collection);
            _artistIndex[collection] = _byArtist[artist].length;
            _byArtist[artist].push(collection);
            emit CollectionArtistChanged(collection, previous, artist);
        }
    }

    function _removeArtistCollection(address artist, address collection) private {
        address[] storage items = _byArtist[artist];
        uint256 index = _artistIndex[collection];
        uint256 last = items.length - 1;
        if (index != last) {
            address moved = items[last];
            items[index] = moved;
            _artistIndex[moved] = index;
        }
        items.pop();
    }

    /// @notice Artist (live collection owner) or registry owner toggles visibility.
    function setActive(address collection, bool active) external {
        Collection storage item = _collections[collection];
        if (item.collection == address(0)) revert NotFound(collection);
        if (owner() != msg.sender && _currentOwner(collection) != msg.sender) revert ArtistOnly();
        item.active = active;
        emit CollectionStatusChanged(collection, active);
    }

    function setMetadataURI(address collection, string calldata metadataURI) external {
        Collection storage item = _collections[collection];
        if (item.collection == address(0)) revert NotFound(collection);
        if (owner() != msg.sender && _currentOwner(collection) != msg.sender) revert ArtistOnly();
        if (bytes(metadataURI).length > MAX_METADATA_URI_LENGTH) revert MetadataURITooLong();
        item.metadataURI = metadataURI;
        emit CollectionMetadataUpdated(collection, metadataURI);
    }

    /// @notice Correct name/category (live artist or registry owner).
    function setNameCategory(address collection, string calldata name, string calldata category) external {
        Collection storage item = _collections[collection];
        if (item.collection == address(0)) revert NotFound(collection);
        if (owner() != msg.sender && _currentOwner(collection) != msg.sender) revert ArtistOnly();
        if (bytes(name).length == 0) revert EmptyName();
        if (bytes(name).length > MAX_NAME_LENGTH) revert NameTooLong();
        if (bytes(category).length > MAX_CATEGORY_LENGTH) revert CategoryTooLong();
        item.name = name;
        item.category = category;
        emit CollectionNameCategoryUpdated(collection, name, category);
        // Also emit the metadata event existing indexers already watch as
        // a "record changed, re-read it" signal.
        emit CollectionMetadataUpdated(collection, item.metadataURI);
    }

    function get(address collection) external view returns (Collection memory) {
        return _collections[collection];
    }

    function isRegistered(address collection) external view returns (bool) {
        return _collections[collection].collection != address(0);
    }

    /// @inheritdoc IPlucoRegistry
    function isActive(address collection) external view returns (bool) {
        // Invariant: `active` is only ever set true by `_register`, which
        // also sets `collection`, and `collection` is never cleared. So the
        // single packed `registeredAt`/`active` slot decides activity; an
        // unregistered address reads `active == false`.
        return _collections[collection].active;
    }

    function artistOf(address collection) external view returns (address) {
        return _collections[collection].artist;
    }

    function collectionCount() external view returns (uint256) {
        return _all.length;
    }

    /// @dev Unbounded: prefer `collectionsByArtistPage` for artists with
    ///      many collections so RPC responses stay bounded.
    function collectionsByArtist(address artist) external view returns (address[] memory) {
        return _byArtist[artist];
    }

    /// @notice Paginated collections for `artist` (max 100 per page).
    function collectionsByArtistPage(address artist, uint256 offset, uint256 limit)
        external
        view
        returns (address[] memory out)
    {
        if (limit > 100) revert PageTooLarge();
        address[] storage all = _byArtist[artist];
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

    /// @notice Paged read, newest first, max 100 per page. Bounds avoid
    ///         offset + limit overflow.
    function page(uint256 offset, uint256 limit) external view returns (Collection[] memory out) {
        if (limit > 100) revert PageTooLarge();
        uint256 total = _all.length;
        if (offset >= total || limit == 0) return new Collection[](0);
        uint256 remaining = total - offset;
        uint256 count = limit < remaining ? limit : remaining;
        out = new Collection[](count);
        for (uint256 i; i < count;) {
            out[i] = _collections[_all[total - 1 - offset - i]];
            unchecked {
                ++i;
            }
        }
    }

    /// @notice Emergency removal for contracts that turn malicious (owner only).
    function forceDelist(address collection) external onlyOwner {
        Collection storage item = _collections[collection];
        if (item.collection == address(0)) revert NotFound(collection);
        item.active = false;
        emit CollectionStatusChanged(collection, false);
    }

    function _currentOwner(address collection) private view returns (address current) {
        // Gas-capped view calls: a hostile collection must not burn the
        // caller's whole transaction budget inside `owner()`/ERC-165.
        (bool ok, uint256 ownerWord) = _staticWord(collection, abi.encodeWithSelector(ICollectionOwner.owner.selector));
        if (!ok) revert InvalidOwnershipResponse();
        if (ownerWord == 0 || ownerWord >> 160 != 0) revert InvalidOwnershipResponse();
        current = address(uint160(ownerWord));
    }

    function _requireInterface(address target, bytes4 interfaceId, bytes4 errorSelector) private view {
        (bool ok, uint256 supported) = _staticWord(target, abi.encodeWithSelector(bytes4(0x01ffc9a7), interfaceId));
        if (!ok) {
            assembly {
                mstore(0, errorSelector)
                revert(0, 4)
            }
        }
        if (supported != 1) {
            assembly {
                mstore(0, errorSelector)
                revert(0, 4)
            }
        }
    }

    /// @dev Gas-capped staticcall copying returndata only after its size is
    ///      proven to be exactly one word (no return-bomb copying).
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
}
