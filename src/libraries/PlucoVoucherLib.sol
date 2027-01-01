// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

/**
 * @title PlucoVoucherLib
 * @notice EIP-712 voucher hashing for PlucoStorefront reserve and purchase flows.
 * @dev The voucher type string and domain match PlucoStorefront exactly:
 *      name "PLUCOStorefront", version "1", struct `Voucher`.
 */
library PlucoVoucherLib {
    /// @notice EIP-712 domain name of PlucoStorefront (single definition).
    string internal constant DOMAIN_NAME = "PLUCOStorefront";

    /// @notice EIP-712 domain version of PlucoStorefront (single definition).
    string internal constant DOMAIN_VERSION = "1";

    /// @notice Voucher fields, in the order they are hashed.
    struct Voucher {
        address creator;
        uint256 rangeStart;
        uint256 rangeEnd;
        uint256 price;
        uint64 expiresAt;
        uint256 nonce;
        address buyer;
    }

    /// @notice EIP-712 domain typehash.
    bytes32 internal constant EIP712_DOMAIN_TYPEHASH =
        keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)");

    /// @notice keccak256 of the canonical Voucher type string.
    bytes32 internal constant VOUCHER_TYPEHASH = keccak256(
        "Voucher(address creator,uint256 rangeStart,uint256 rangeEnd,uint256 price,uint64 expiresAt,uint256 nonce,address buyer)"
    );

    /// @notice The Voucher struct typehash used in the EIP-712 struct hash.
    function voucherTypehash() internal pure returns (bytes32) {
        return VOUCHER_TYPEHASH;
    }

    /**
     * @notice EIP-712 struct hash of a voucher.
     * @param voucher Voucher to hash.
     * @return keccak256 of the typehash followed by the ABI-encoded voucher fields.
     */
    function hashVoucher(Voucher memory voucher) internal pure returns (bytes32) {
        return keccak256(
            abi.encode(
                VOUCHER_TYPEHASH,
                voucher.creator,
                voucher.rangeStart,
                voucher.rangeEnd,
                voucher.price,
                voucher.expiresAt,
                voucher.nonce,
                voucher.buyer
            )
        );
    }

    /**
     * @notice EIP-712 domain separator for a contract.
     * @param name EIP-712 domain name ("PLUCOStorefront" for the storefront).
     * @param version EIP-712 domain version (DOMAIN_VERSION for the storefront).
     * @param chainId Chain the verifying contract is deployed on.
     * @param verifyingContract Address of the verifying contract.
     * @return The EIP-712 domain separator.
     */
    function domainSeparator(string memory name, string memory version, uint256 chainId, address verifyingContract)
        internal
        pure
        returns (bytes32)
    {
        return keccak256(
            abi.encode(
                EIP712_DOMAIN_TYPEHASH, keccak256(bytes(name)), keccak256(bytes(version)), chainId, verifyingContract
            )
        );
    }

    /**
     * @notice The digest a signer signs for this voucher.
     * @param separator EIP-712 domain separator of the verifying contract.
     * @param voucher Voucher to sign.
     * @return The EIP-712 digest (`\x19\x01 || separator || structHash`).
     */
    function digest(bytes32 separator, Voucher memory voucher) internal pure returns (bytes32) {
        return keccak256(abi.encodePacked("\x19\x01", separator, hashVoucher(voucher)));
    }

    /**
     * @notice Digest using the canonical PlucoStorefront domain.
     * @param voucher Voucher to sign.
     * @param chainId Chain the storefront is deployed on.
     * @param storefront Address of the storefront contract.
     * @return The EIP-712 digest for the storefront domain.
     */
    function storefrontDigest(Voucher memory voucher, uint256 chainId, address storefront)
        internal
        pure
        returns (bytes32)
    {
        bytes32 separator = domainSeparator(DOMAIN_NAME, DOMAIN_VERSION, chainId, storefront);
        return digest(separator, voucher);
    }
}
