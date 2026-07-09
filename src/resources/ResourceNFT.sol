// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.28;

import {ERC1155} from "@openzeppelin/contracts/token/ERC1155/ERC1155.sol";
import {AccessControl} from "@openzeppelin/contracts/access/AccessControl.sol";

/// @title ResourceNFT
/// @notice Recursos del ecosistema como ERC-1155 (semi-fungibles: muchos "hierro",
///         únicos para artefactos raros). Solo el SessionOracle puede acuñar, y solo
///         tras validar la sesión de juego firmada. El tokenId codifica gameId+recurso.
contract ResourceNFT is ERC1155, AccessControl {
    bytes32 public constant MINTER_ROLE = keccak256("MINTER_ROLE"); // el SessionOracle

    // rarezas alineadas con la taxonomía de la visión (common..legendary)
    enum Rarity { Common, Uncommon, Rare, Epic, Legendary }

    mapping(uint256 => bytes32) public tokenGame;    // tokenId => gameId de origen
    mapping(uint256 => Rarity) public tokenRarity;

    event ResourceMinted(
        address indexed to, uint256 indexed tokenId, uint256 amount, bytes32 gameId, Rarity rarity
    );

    constructor(address admin, string memory uri_) ERC1155(uri_) {
        _grantRole(DEFAULT_ADMIN_ROLE, admin);
    }

    /// @dev tokenId determinista: hash de gameId+tipo de recurso. Recursos iguales de
    ///      juegos distintos son tokens distintos (escasez por juego, como en la visión).
    function tokenIdFor(bytes32 gameId, string calldata resourceType)
        public
        pure
        returns (uint256)
    {
        return uint256(keccak256(abi.encode(gameId, resourceType)));
    }

    function mint(
        address to,
        bytes32 gameId,
        string calldata resourceType,
        uint256 amount,
        Rarity rarity
    ) external onlyRole(MINTER_ROLE) returns (uint256 tokenId) {
        tokenId = tokenIdFor(gameId, resourceType);
        if (tokenGame[tokenId] == bytes32(0)) {
            tokenGame[tokenId] = gameId;
            tokenRarity[tokenId] = rarity;
        }
        _mint(to, tokenId, amount, "");
        emit ResourceMinted(to, tokenId, amount, gameId, rarity);
    }

    function supportsInterface(bytes4 id)
        public
        view
        override(ERC1155, AccessControl)
        returns (bool)
    {
        return super.supportsInterface(id);
    }
}
