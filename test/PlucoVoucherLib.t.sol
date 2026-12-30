// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { Test } from "forge-std/Test.sol";
import { PlucoVoucherLib } from "../src/libraries/PlucoVoucherLib.sol";

contract PlucoVoucherLibTest is Test {
    function _voucher() internal pure returns (PlucoVoucherLib.Voucher memory) {
        return PlucoVoucherLib.Voucher({
            creator: address(0x1111111111111111111111111111111111111111),
            rangeStart: 1,
            rangeEnd: 3,
            price: 0.1 ether,
            expiresAt: 2000000000,
            nonce: 7,
            buyer: address(0)
        });
    }

    function test_TypehashMatchesStorefront() public pure {
        bytes32 expected = keccak256(
            "Voucher(address creator,uint256 rangeStart,uint256 rangeEnd,uint256 price,uint64 expiresAt,uint256 nonce,address buyer)"
        );
        assertEq(PlucoVoucherLib.voucherTypehash(), expected);
    }

    function test_HashVoucherMatchesAbiEncode() public pure {
        PlucoVoucherLib.Voucher memory v = _voucher();
        bytes32 expected = keccak256(
            abi.encode(
                PlucoVoucherLib.voucherTypehash(),
                v.creator,
                v.rangeStart,
                v.rangeEnd,
                v.price,
                v.expiresAt,
                v.nonce,
                v.buyer
            )
        );
        assertEq(PlucoVoucherLib.hashVoucher(v), expected);
    }

    function test_DomainSeparatorAndDigest() public pure {
        PlucoVoucherLib.Voucher memory v = _voucher();
        bytes32 separator = PlucoVoucherLib.domainSeparator("PLUCOStorefront", "1", 8453, address(0xBEEF));
        bytes32 digest = PlucoVoucherLib.digest(separator, v);
        bytes32 expected = keccak256(abi.encodePacked("\x19\x01", separator, PlucoVoucherLib.hashVoucher(v)));
        assertEq(digest, expected);
        assertEq(PlucoVoucherLib.storefrontDigest(v, 8453, address(0xBEEF)), expected);
    }

    function test_TypehashReturnedByHelper() public pure {
        assertEq(
            PlucoVoucherLib.voucherTypehash(),
            keccak256(
                "Voucher(address creator,uint256 rangeStart,uint256 rangeEnd,uint256 price,uint64 expiresAt,uint256 nonce,address buyer)"
            )
        );
    }

    function test_HashChangesForEveryField() public pure {
        PlucoVoucherLib.Voucher memory base = _voucher();
        bytes32 baseHash = PlucoVoucherLib.hashVoucher(base);

        PlucoVoucherLib.Voucher memory v = _voucher();
        v.creator = address(0x2222222222222222222222222222222222222222);
        assertTrue(PlucoVoucherLib.hashVoucher(v) != baseHash);

        v = _voucher();
        v.rangeStart = 2;
        assertTrue(PlucoVoucherLib.hashVoucher(v) != baseHash);

        v = _voucher();
        v.rangeEnd = 4;
        assertTrue(PlucoVoucherLib.hashVoucher(v) != baseHash);

        v = _voucher();
        v.price = 0.2 ether;
        assertTrue(PlucoVoucherLib.hashVoucher(v) != baseHash);

        v = _voucher();
        v.expiresAt = 2000000001;
        assertTrue(PlucoVoucherLib.hashVoucher(v) != baseHash);

        v = _voucher();
        v.nonce = 8;
        assertTrue(PlucoVoucherLib.hashVoucher(v) != baseHash);

        v = _voucher();
        v.buyer = address(0x3333333333333333333333333333333333333333);
        assertTrue(PlucoVoucherLib.hashVoucher(v) != baseHash);
    }

    function test_DomainSeparatorMatchesManualEncoding() public pure {
        bytes32 expected = keccak256(
            abi.encode(
                keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"),
                keccak256(bytes("PLUCOStorefront")),
                keccak256(bytes("1")),
                8453,
                address(0xBEEF)
            )
        );
        assertEq(PlucoVoucherLib.domainSeparator("PLUCOStorefront", "1", 8453, address(0xBEEF)), expected);
    }

    function test_DomainSeparatorVariesByChainIdAndContract() public pure {
        bytes32 base = PlucoVoucherLib.domainSeparator("PLUCOStorefront", "1", 8453, address(0xBEEF));
        assertTrue(base != PlucoVoucherLib.domainSeparator("PLUCOStorefront", "1", 1, address(0xBEEF)));
        assertTrue(base != PlucoVoucherLib.domainSeparator("PLUCOStorefront", "1", 8453, address(0xCAFE)));
        assertTrue(base != PlucoVoucherLib.domainSeparator("PLUCOStorefront", "2", 8453, address(0xBEEF)));
    }
}
