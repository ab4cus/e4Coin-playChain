// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity 0.8.28;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {MerkleProof} from "@openzeppelin/contracts/utils/cryptography/MerkleProof.sol";
import {FederationControlled} from "../access/FederationControlled.sol";

/// @title CountryAirdrop
/// @notice Reparte el tramo de premine de airdrop por países (6% del supply, ver
///         DISENO-ECONOMICO-L1.md §2.3). Cada campaña por país tiene su propia raíz de
///         Merkle de asignaciones; el usuario reclama con una Merkle proof.
///
///         Gasless para el usuario en el sentido de identidad (no paga por existir); el
///         claim en sí puede patrocinarse con meta-transacción o asumir el usuario el gas
///         mínimo de mover sus propios tokens. La elegibilidad se ata a la identidad y a
///         la prueba de actividad de juego (anti-sybil) fuera de este contrato.
contract CountryAirdrop is FederationControlled {
    using SafeERC20 for IERC20;

    IERC20 public immutable wE4C;

    struct Campaign {
        bytes32 merkleRoot;   // raíz de (address, amount) elegibles del país
        uint64 expiresAt;     // lo no reclamado vuelve a tesorería
        bool active;
    }

    mapping(bytes16 => Campaign) public campaigns;                 // countryCode => Campaign
    mapping(bytes16 => mapping(address => bool)) public claimed;   // país => user => reclamado

    event CampaignSet(bytes16 indexed country, bytes32 root, uint64 expiresAt);
    event Claimed(bytes16 indexed country, address indexed user, uint256 amount);

    error CampaignInactive();
    error AlreadyClaimed();
    error Expired();
    error BadProof();

    constructor(address federationAdmin, IERC20 _wE4C) FederationControlled(federationAdmin) {
        wE4C = _wE4C;
    }

    function setCampaign(bytes16 country, bytes32 root, uint64 expiresAt) external onlyFederation {
        campaigns[country] = Campaign(root, expiresAt, true);
        emit CampaignSet(country, root, expiresAt);
    }

    function claim(bytes16 country, uint256 amount, bytes32[] calldata proof) external {
        Campaign memory c = campaigns[country];
        if (!c.active) revert CampaignInactive();
        if (block.timestamp > c.expiresAt) revert Expired();
        if (claimed[country][msg.sender]) revert AlreadyClaimed();

        bytes32 leaf = keccak256(bytes.concat(keccak256(abi.encode(msg.sender, amount))));
        if (!MerkleProof.verify(proof, c.merkleRoot, leaf)) revert BadProof();

        claimed[country][msg.sender] = true;
        wE4C.safeTransfer(msg.sender, amount);
        emit Claimed(country, msg.sender, amount);
    }

    /// @notice Recupera lo no reclamado tras expirar (vuelve a la tesorería).
    function sweep(bytes16 country, address treasury) external onlyFederation {
        Campaign storage c = campaigns[country];
        if (block.timestamp <= c.expiresAt) revert CampaignInactive();
        c.active = false;
        wE4C.safeTransfer(treasury, wE4C.balanceOf(address(this)));
    }
}
