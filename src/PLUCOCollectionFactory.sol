// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {PLUCOCollection} from "./PLUCOCollection.sol";

/**
 * @title PLUCOCollectionFactory
 * @notice Deploys one PLUCOCollection per creator launch, owned by the creator, with the
 *         collection's first artwork (token 1) minted in the same transaction.
 *
 *         The creator registers the new collection with VectolithRegistry in their own
 *         call, so the registry records them as the artist. Anyone can call create; the
 *         collection it returns belongs to msg.sender.
 */
contract PLUCOCollectionFactory {
    address[] public collections;
    mapping(address => address[]) private _byCreator;

    event CollectionCreated(address indexed collection, address indexed creator, string name, string symbol);

    error EmptyName();

    /// @notice Deploy a PLUCOCollection owned by msg.sender with token 1 minted to them.
    /// @param name_ Collection name.
    /// @param symbol_ Collection symbol.
    /// @param royaltyBps_ EIP-2981 royalty in basis points, capped at 2000.
    /// @param firstTokenURI_ Metadata URI for token 1 (must be non-empty).
    /// @return collection Address of the created collection.
    function create(
        string calldata name_,
        string calldata symbol_,
        uint96 royaltyBps_,
        string calldata firstTokenURI_
    ) external returns (address collection) {
        if (bytes(name_).length == 0) revert EmptyName();

        PLUCOCollection created = new PLUCOCollection(name_, symbol_, msg.sender, royaltyBps_, firstTokenURI_);
        collection = address(created);

        collections.push(collection);
        _byCreator[msg.sender].push(collection);

        emit CollectionCreated(collection, msg.sender, name_, symbol_);
    }

    /// @notice Total number of collections created by this factory.
    function collectionCount() external view returns (uint256) {
        return collections.length;
    }

    /// @notice Collections created by `creator`, in creation order.
    function collectionsByCreator(address creator) external view returns (address[] memory) {
        return _byCreator[creator];
    }
}
