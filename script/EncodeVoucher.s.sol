// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { Script } from "forge-std/Script.sol";
import { console } from "forge-std/console.sol";
import { PlucoVoucherLib } from "../src/libraries/PlucoVoucherLib.sol";
import { PlucoRangeLib } from "../src/libraries/PlucoRangeLib.sol";

/// @notice Logs the EIP-712 digest and packed range for a voucher from env vars.
/// Usage: forge script script/EncodeVoucher.s.sol --rpc-url $BASE_RPC_URL
contract EncodeVoucher is Script {
    error EnvOutOfRange(string field);

    function run() external view {
        PlucoVoucherLib.Voucher memory voucher = PlucoVoucherLib.Voucher({
            creator: vm.envAddress("VOUCHER_CREATOR"),
            rangeStart: vm.envUint("VOUCHER_RANGE_START"),
            rangeEnd: vm.envUint("VOUCHER_RANGE_END"),
            price: vm.envUint("VOUCHER_PRICE_WEI"),
            expiresAt: uint64(vm.envUint("VOUCHER_EXPIRES_AT")),
            nonce: vm.envUint("VOUCHER_NONCE"),
            buyer: vm.envOr("VOUCHER_BUYER", address(0))
        });

        // Reject values the uint64/uint128 casts below would silently
        // truncate: the logged digest/packed range must describe the exact
        // voucher the operator configured.
        if (vm.envUint("VOUCHER_EXPIRES_AT") > type(uint64).max) revert EnvOutOfRange("VOUCHER_EXPIRES_AT");
        if (voucher.rangeStart > type(uint128).max) revert EnvOutOfRange("VOUCHER_RANGE_START");
        if (voucher.rangeEnd > type(uint128).max) revert EnvOutOfRange("VOUCHER_RANGE_END");
        if (voucher.creator == address(0)) revert EnvOutOfRange("VOUCHER_CREATOR");
        // reserve() rejects a zero price; do not log a digest for a
        // voucher that can never be reserved.
        if (voucher.price == 0) revert EnvOutOfRange("VOUCHER_PRICE_WEI");

        uint256 chainId = block.chainid;
        address storefront = vm.envAddress("STOREFRONT_ADDRESS");
        if (storefront == address(0)) revert EnvOutOfRange("STOREFRONT_ADDRESS");
        bytes32 separator = PlucoVoucherLib.domainSeparator(
            PlucoVoucherLib.DOMAIN_NAME, PlucoVoucherLib.DOMAIN_VERSION, chainId, storefront
        );
        bytes32 digest = PlucoVoucherLib.digest(separator, voucher);
        uint256 packed = PlucoRangeLib.encodeRange(uint128(voucher.rangeStart), uint128(voucher.rangeEnd));

        console.log("chainId", chainId);
        console.log("storefront", storefront);
        console.logBytes32(separator);
        console.logBytes32(PlucoVoucherLib.voucherTypehash());
        console.logBytes32(PlucoVoucherLib.hashVoucher(voucher));
        console.logBytes32(digest);
        console.log("packedRange", packed);
    }
}
