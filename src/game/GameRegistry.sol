// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.28;

import {FederationControlled} from "../access/FederationControlled.sol";

/// @title GameRegistry
/// @notice Registro de juegos del ecosistema Play4Chain. Cada juego aprobado por la DAO
///         obtiene una entrada con su dev, tier, recursos permitidos y clave de firma.
///         Los servidores autoritativos (Tier 0, p.ej. HelioMultiverso/ioquake3) también
///         registran aquí su clave de servidor para firmar sesiones al Oracle.
contract GameRegistry is FederationControlled {
    enum Tier {
        Tier0_ServerAuthoritative, // el game server firma directo (máxima confianza)
        Tier1_SDK,                 // el cliente del juego firma vía SDK
        Tier2_CommunityProfile     // detección por CV/OCR (mínima confianza)
    }

    struct Game {
        address devWallet;
        Tier tier;
        address signerKey;         // clave que firma sesiones (servidor o juego)
        bool active;
        uint64 registeredAt;
        string metadataURI;        // ficha del juego (IPFS)
    }

    mapping(bytes32 => Game) public games;    // gameId => Game
    bytes32[] public gameIds;

    event GameRegistered(bytes32 indexed gameId, address devWallet, Tier tier);
    event GameSuspended(bytes32 indexed gameId);
    event GameSignerUpdated(bytes32 indexed gameId, address signerKey);

    error GameExists();
    error UnknownGame();

    constructor(address federationAdmin) FederationControlled(federationAdmin) {}

    function registerGame(
        bytes32 gameId,
        address devWallet,
        Tier tier,
        address signerKey,
        string calldata metadataURI
    ) external onlyFederation {
        if (games[gameId].registeredAt != 0) revert GameExists();
        games[gameId] = Game({
            devWallet: devWallet,
            tier: tier,
            signerKey: signerKey,
            active: true,
            registeredAt: uint64(block.timestamp),
            metadataURI: metadataURI
        });
        gameIds.push(gameId);
        emit GameRegistered(gameId, devWallet, tier);
    }

    function suspendGame(bytes32 gameId) external onlyFederation {
        if (games[gameId].registeredAt == 0) revert UnknownGame();
        games[gameId].active = false;
        emit GameSuspended(gameId);
    }

    function updateSigner(bytes32 gameId, address signerKey) external onlyFederation {
        if (games[gameId].registeredAt == 0) revert UnknownGame();
        games[gameId].signerKey = signerKey;
        emit GameSignerUpdated(gameId, signerKey);
    }

    function isActive(bytes32 gameId) external view returns (bool) {
        return games[gameId].active;
    }

    function signerOf(bytes32 gameId) external view returns (address) {
        return games[gameId].signerKey;
    }

    function gameCount() external view returns (uint256) {
        return gameIds.length;
    }
}
