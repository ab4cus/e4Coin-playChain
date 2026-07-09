// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.28;

import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import {MessageHashUtils} from "@openzeppelin/contracts/utils/cryptography/MessageHashUtils.sol";
import {FederationControlled} from "../access/FederationControlled.sol";
import {GameRegistry} from "../game/GameRegistry.sol";
import {ResourceNFT} from "../resources/ResourceNFT.sol";

/// @title SessionOracle
/// @notice Puente entre el juego y la cadena. Recibe sesiones firmadas (Tier 0 por el
///         game server; Tier 1 por el juego; Tier 2 por el cliente), verifica la firma
///         contra la clave registrada en GameRegistry, evita doble-gasto de sesiones y
///         acuña los recursos correspondientes en ResourceNFT.
///
///         El relayer que envía la tx es un servicio de la federación (paga el gas);
///         el jugador no paga nada por recibir sus recompensas.
contract SessionOracle is FederationControlled {
    using MessageHashUtils for bytes32;

    GameRegistry public immutable registry;
    ResourceNFT public immutable resources;

    bytes32 public constant RELAYER_ROLE = keccak256("RELAYER_ROLE");

    mapping(bytes32 => bool) public processedSessions;

    struct Drop {
        string resourceType;
        uint256 amount;
        ResourceNFT.Rarity rarity;
    }

    event SessionProcessed(bytes32 indexed sessionHash, bytes32 indexed gameId, address player);

    error SessionAlreadyProcessed();
    error GameNotActive();
    error BadGameSignature();
    error RarityAboveTier();

    constructor(address federationAdmin, GameRegistry _registry, ResourceNFT _resources)
        FederationControlled(federationAdmin)
    {
        registry = _registry;
        resources = _resources;
    }

    /// @notice Procesa una sesión de juego y acuña sus drops.
    /// @param gameSignature firma de (sessionHash) por la signerKey del juego en GameRegistry.
    function submitSession(
        bytes32 sessionHash,
        bytes32 gameId,
        address player,
        Drop[] calldata drops,
        bytes calldata gameSignature
    ) external onlyRole(RELAYER_ROLE) {
        if (processedSessions[sessionHash]) revert SessionAlreadyProcessed();
        if (!registry.isActive(gameId)) revert GameNotActive();

        address signer = registry.signerOf(gameId);
        address recovered = ECDSA.recover(sessionHash.toEthSignedMessageHash(), gameSignature);
        if (recovered != signer) revert BadGameSignature();

        (, GameRegistry.Tier tier,,,,) = registry.games(gameId);
        processedSessions[sessionHash] = true;

        for (uint256 i = 0; i < drops.length; i++) {
            _enforceTierRarity(tier, drops[i].rarity);
            resources.mint(player, gameId, drops[i].resourceType, drops[i].amount, drops[i].rarity);
        }
        emit SessionProcessed(sessionHash, gameId, player);
    }

    /// @dev Tier 2 (community profile) no puede emitir por encima de Uncommon;
    ///      Tier 1 hasta Legendary; Tier 0 (servidor autoritativo) sin tope.
    function _enforceTierRarity(GameRegistry.Tier tier, ResourceNFT.Rarity rarity) internal pure {
        if (tier == GameRegistry.Tier.Tier2_CommunityProfile
            && uint8(rarity) > uint8(ResourceNFT.Rarity.Uncommon)) {
            revert RarityAboveTier();
        }
    }
}
