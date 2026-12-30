// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { Test } from "forge-std/Test.sol";
import { PlucoCollection } from "../src/PlucoCollection.sol";

contract RecursiveCreditReceiver {
    PlucoCollection public target;
    bool public nestedAttempted;
    bool public nestedSucceeded;

    function setTarget(PlucoCollection target_) external {
        target = target_;
    }

    function withdrawAndAttemptReentry() external {
        target.withdraw();
    }

    receive() external payable {
        nestedAttempted = true;
        (nestedSucceeded,) = address(target).call(abi.encodeWithSignature("withdraw()"));
    }
}

contract RecursiveProceedsOwner {
    PlucoCollection public target;
    bool public nestedAttempted;
    bool public nestedSucceeded;

    function setTarget(PlucoCollection target_) external {
        target = target_;
    }

    function openSale() external {
        target.setSaleOpen(true);
    }

    function withdrawToSelf() external {
        target.withdrawProceeds(payable(address(this)));
    }

    receive() external payable {
        nestedAttempted = true;
        (nestedSucceeded,) =
            address(target).call(abi.encodeWithSignature("withdrawProceeds(address)", payable(address(this))));
    }
}

contract CollectionWithdrawalCallbackTest is Test {
    address artist = makeAddr("artist");
    address buyer = makeAddr("buyer");
    address treasury = makeAddr("treasury");
    uint256 constant PRICE = 1 ether;

    function _collection(address owner_, address treasury_) internal returns (PlucoCollection c) {
        c = new PlucoCollection("Originals", "PLUCO", 2, PRICE, 2, owner_, artist, 750, treasury_, 250);
        if (owner_ == address(this)) c.setSaleOpen(true);
    }

    function test_CreditWithdrawalCallbackCannotWithdrawRecursively() public {
        RecursiveCreditReceiver receiver = new RecursiveCreditReceiver();
        PlucoCollection c = _collection(address(this), address(receiver));
        receiver.setTarget(c);
        vm.deal(buyer, PRICE);
        vm.prank(buyer);
        c.mint{ value: PRICE }("ipfs://credit");
        assertEq(c.credits(address(receiver)), 0.025 ether);

        receiver.withdrawAndAttemptReentry();

        assertTrue(receiver.nestedAttempted());
        assertFalse(receiver.nestedSucceeded());
        assertEq(c.credits(address(receiver)), 0);
        assertEq(address(receiver).balance, 0.025 ether);
    }

    function test_ProceedsWithdrawalCallbackCannotWithdrawRecursively() public {
        RecursiveProceedsOwner ownerReceiver = new RecursiveProceedsOwner();
        PlucoCollection c = _collection(address(ownerReceiver), treasury);
        ownerReceiver.setTarget(c);
        ownerReceiver.openSale();
        vm.deal(buyer, PRICE);
        vm.prank(buyer);
        c.mint{ value: PRICE }("ipfs://proceeds");

        ownerReceiver.withdrawToSelf();

        assertTrue(ownerReceiver.nestedAttempted());
        assertFalse(ownerReceiver.nestedSucceeded());
        assertEq(c.proceedsBalance(), 0);
        assertEq(address(ownerReceiver).balance, 0.975 ether);
    }
}
