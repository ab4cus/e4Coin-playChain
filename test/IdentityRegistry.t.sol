// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {IdentityRegistry} from "../src/identity/IdentityRegistry.sol";

/// @notice Verifica el flujo gasless: la federación ancla una raíz, y un usuario prueba
///         su identidad con una Merkle proof (sin gastar gas: llamada `view`).
contract IdentityRegistryTest is Test {
    IdentityRegistry reg;
    address federation = address(0xF00);

    // Árbol de 2 hojas: root = keccak(sort(leafA, leafB))
    bytes32 leafA = keccak256("identityA");
    bytes32 leafB = keccak256("identityB");

    function setUp() public {
        reg = new IdentityRegistry(federation);
    }

    function _root() internal view returns (bytes32) {
        return leafA < leafB
            ? keccak256(abi.encodePacked(leafA, leafB))
            : keccak256(abi.encodePacked(leafB, leafA));
    }

    function test_OnlyFederationCanAnchor() public {
        vm.expectRevert();
        reg.anchorRoot(_root());

        vm.prank(federation);
        reg.anchorRoot(_root());
        assertEq(reg.epoch(), 1);
        assertEq(reg.identityRoot(), _root());
    }

    function test_ValidIdentityProof() public {
        vm.prank(federation);
        reg.anchorRoot(_root());

        // proof de leafA es [leafB]
        bytes32[] memory proof = new bytes32[](1);
        proof[0] = leafB;
        assertTrue(reg.isValidIdentity(leafA, proof));

        // una hoja falsa no verifica
        assertFalse(reg.isValidIdentity(keccak256("fake"), proof));
    }

    function test_RejectEmptyRoot() public {
        vm.prank(federation);
        vm.expectRevert(IdentityRegistry.EmptyRoot.selector);
        reg.anchorRoot(bytes32(0));
    }

    function test_LeafFormatIsStable() public view {
        bytes32 leaf = reg.computeLeaf(
            keccak256("pubkey"), address(0xABCD), bytes32("player-1"), 0, bytes32("MX")
        );
        assertEq(
            leaf,
            keccak256(abi.encode(keccak256("pubkey"), address(0xABCD), bytes32("player-1"), uint64(0), bytes32("MX")))
        );
    }
}
