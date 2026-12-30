// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

/// @title IPlucoRegistry
/// @notice The slice of {PlucoRegistry} other Pluco contracts depend on.
interface IPlucoRegistry {
    /// @notice True only when `collection` is registered and currently active.
    function isActive(address collection) external view returns (bool);

    /// @notice Register `collection` for `artist`; caller must be an authorized registrar
    ///         and `artist` must be the collection's current owner.
    function registerFor(
        address collection,
        address artist,
        string calldata name,
        string calldata category,
        string calldata metadataURI
    ) external returns (bool);
}
