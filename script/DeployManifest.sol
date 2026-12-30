// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

/**
 * @title DeployManifest
 * @notice Validation and deterministic digests for Pluco deployment manifests.
 * @dev Only Base mainnet (chain id 8453) is accepted. Core contract addresses
 *      must be non-zero; the storefront is optional (address(0) = not deployed).
 */
library DeployManifest {
    error ZeroAddress();
    error WrongChain(uint256 chainId);

    struct Deployment {
        uint256 chainId;
        address owner;
        address treasury;
        address registry;
        address marketplace;
        address factory;
        address creatorAttestation;
        address storefront;
    }

    function validate(Deployment memory deployment) internal pure {
        if (deployment.chainId != 8453) revert WrongChain(deployment.chainId);
        if (
            deployment.owner == address(0) || deployment.treasury == address(0) || deployment.registry == address(0)
                || deployment.marketplace == address(0) || deployment.factory == address(0)
                || deployment.creatorAttestation == address(0)
        ) revert ZeroAddress();
    }

    function digest(Deployment memory deployment) internal pure returns (bytes32) {
        validate(deployment);
        return keccak256(
            abi.encode(
                deployment.chainId,
                deployment.owner,
                deployment.treasury,
                deployment.registry,
                deployment.marketplace,
                deployment.factory,
                deployment.creatorAttestation,
                deployment.storefront
            )
        );
    }
}
