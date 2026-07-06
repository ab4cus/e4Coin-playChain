// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity 0.8.28;

import {MerkleProof} from "@openzeppelin/contracts/utils/cryptography/MerkleProof.sol";
import {FederationControlled} from "../access/FederationControlled.sol";

/// @title IdentityRegistry
/// @notice Registro de identidad SIN GAS para el usuario. La federación mantiene un
///         árbol de Merkle de todas las identidades off-chain y ancla solo su raíz
///         (32 bytes) por epoch. Un usuario NUNCA paga gas por existir: firma su
///         registro off-chain y verifica su pertenencia con una Merkle proof contra
///         una raíz pública. El game server de ioquake3, el marketplace, la DAO y el
///         airdrop verifican identidades leyendo (`view`, gratis).
///
///         Diseño completo: whitepaper/04-identidad-gasless.md
///
///         Hoja (leaf) esperada:
///           keccak256(abi.encode(pubkeyHash, e4coinAddress, gameAccountId, nonce, meta))
///         El vínculo cuenta-de-juego ↔ wallet vive DENTRO de la hoja firmada: lo que
///         el jugador gana en la arena se acredita a la misma dirección.
contract IdentityRegistry is FederationControlled {
    /// @notice Raíz de Merkle vigente del árbol de identidades.
    bytes32 public identityRoot;

    /// @notice Epoch actual; se incrementa en cada anclaje.
    uint64 public epoch;

    /// @notice Historia de raíces para validar Merkle proofs emitidas en epochs previos.
    mapping(uint64 => bytes32) public rootAtEpoch;

    /// @notice Marca de tiempo del último anclaje (para SLAs de frescura del árbol).
    uint64 public lastAnchoredAt;

    event RootAnchored(uint64 indexed epoch, bytes32 root, uint64 timestamp);

    error EmptyRoot();

    constructor(address federationAdmin) FederationControlled(federationAdmin) {}

    /// @notice Ancla una nueva raíz de identidad. ÚNICA función que gasta gas, pagada
    ///         por la federación una vez por epoch — el coste por usuario tiende a cero.
    /// @dev En Fase 2b esto se puede reemplazar por verificación de una firma-umbral
    ///      BLS del quorum LLMQ en lugar del rol de federación.
    function anchorRoot(bytes32 newRoot) external onlyFederation {
        if (newRoot == bytes32(0)) revert EmptyRoot();
        unchecked {
            epoch += 1;
        }
        identityRoot = newRoot;
        rootAtEpoch[epoch] = newRoot;
        lastAnchoredAt = uint64(block.timestamp);
        emit RootAnchored(epoch, newRoot, uint64(block.timestamp));
    }

    /// @notice Verifica una identidad contra la raíz vigente. Gratis (view).
    function isValidIdentity(bytes32 leaf, bytes32[] calldata proof) external view returns (bool) {
        return MerkleProof.verify(proof, identityRoot, leaf);
    }

    /// @notice Verifica contra la raíz de un epoch concreto (para pruebas antiguas).
    function isValidIdentityAt(bytes32 leaf, bytes32[] calldata proof, uint64 atEpoch)
        external
        view
        returns (bool)
    {
        bytes32 root = rootAtEpoch[atEpoch];
        if (root == bytes32(0)) return false;
        return MerkleProof.verify(proof, root, leaf);
    }

    /// @notice Helper canónico para construir la hoja — mantiene una sola definición
    ///         del formato entre el servicio de identidad, el game server y los tests.
    function computeLeaf(
        bytes32 pubkeyHash,
        address e4coinAddress,
        bytes32 gameAccountId,
        uint64 nonce,
        bytes32 meta
    ) external pure returns (bytes32) {
        return keccak256(abi.encode(pubkeyHash, e4coinAddress, gameAccountId, nonce, meta));
    }
}
