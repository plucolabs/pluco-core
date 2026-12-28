// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import {IERC721Receiver} from "@openzeppelin/contracts/token/ERC721/IERC721Receiver.sol";
import {Strings} from "@openzeppelin/contracts/utils/Strings.sol";
import {PLUCOCollection} from "./PLUCOCollection.sol";

/**
 * @title PLUCOOwnerMinter
 * @notice Owner-only minter over an existing PLUCOCollection, for the collection owner's
 *         own pieces (studio archive, collabs, giveaways). No fees, no vouchers, no public
 *         entry point: every mint is onlyOwner.
 *
 *         PLUCOCollection.mint(uri) is owner-only and mints to msg.sender, so a separate
 *         contract can mint into a collection only while it is that collection's owner.
 *         Deploy this contract with the collection and its designated owner, then hand
 *         the collection over with collection.transferOwnership(address(minter)). Tokens
 *         minted here land on this contract and are forwarded to the chosen recipient;
 *         token ids continue the collection's numbering (totalSupply + 1, +2, ...) up to
 *         its MAX_SUPPLY cap.
 *
 *         This contract is a draft: it is not deployed.
 */
contract PLUCOOwnerMinter is Ownable, IERC721Receiver {
    PLUCOCollection public immutable collection;

    event Minted(uint256 indexed tokenId, address indexed to, string tokenURI);

    error ZeroAddress();
    error ZeroQuantity();
    error BatchExceedsSupply(uint256 requested, uint256 remaining);
    error NotCollectionOwner();
    error UnexpectedCollection();

    constructor(PLUCOCollection collection_, address owner_) Ownable(owner_) {
        if (address(collection_) == address(0)) revert ZeroAddress();
        collection = collection_;
    }

    /// @notice Collection tokens still available before MAX_SUPPLY.
    function remaining() public view returns (uint256) {
        return collection.MAX_SUPPLY() - collection.totalSupply();
    }

    /// @notice Mint the collection's next token with `uri_` to `to`.
    ///         address(0) mints to the minter owner.
    function mint(string calldata uri_, address to) external onlyOwner returns (uint256 tokenId) {
        address recipient = to == address(0) ? owner() : to;
        _requireCollectionOwner();

        tokenId = collection.mint(uri_);
        IERC721(address(collection)).safeTransferFrom(address(this), recipient, tokenId);

        emit Minted(tokenId, recipient, uri_);
    }

    /// @notice Mint `quantity` consecutive tokens to `to`; address(0) mints to the minter
    ///         owner. Token `id` gets the URI `uriPrefix + id + uriSuffix` (for example
    ///         ("ipfs://piece-", "", 3) mints ipfs://piece-2, ipfs://piece-3, ipfs://piece-4).
    ///         Returns the first token id minted.
    function mintBatch(uint256 quantity, string calldata uriPrefix, string calldata uriSuffix, address to)
        external
        onlyOwner
        returns (uint256 firstTokenId)
    {
        if (quantity == 0) revert ZeroQuantity();
        address recipient = to == address(0) ? owner() : to;
        _requireCollectionOwner();

        uint256 available = remaining();
        if (quantity > available) revert BatchExceedsSupply(quantity, available);

        firstTokenId = collection.totalSupply() + 1;
        for (uint256 i = 0; i < quantity; ++i) {
            uint256 tokenId = firstTokenId + i;
            string memory tokenURI_ = string.concat(uriPrefix, Strings.toString(tokenId), uriSuffix);
            collection.mint(tokenURI_);
            IERC721(address(collection)).safeTransferFrom(address(this), recipient, tokenId);

            emit Minted(tokenId, recipient, tokenURI_);
        }
    }

    /// @notice Hand collection ownership back or to a new address (for example to retire
    ///         this minter). Minting through this contract stops until the collection is
    ///         owned by it again.
    function transferCollectionOwnership(address newOwner) external onlyOwner {
        collection.transferOwnership(newOwner);
    }

    /// @notice Accepts tokens minted by the collection to this contract, which the mint
    ///         functions forward to the recipient in the same transaction.
    function onERC721Received(address, address, uint256, bytes calldata) external view returns (bytes4) {
        if (msg.sender != address(collection)) revert UnexpectedCollection();
        return IERC721Receiver.onERC721Received.selector;
    }

    function _requireCollectionOwner() private view {
        if (collection.owner() != address(this)) revert NotCollectionOwner();
    }
}
