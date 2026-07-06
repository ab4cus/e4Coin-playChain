// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity 0.8.28;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ERC1155Holder} from "@openzeppelin/contracts/token/ERC1155/utils/ERC1155Holder.sol";
import {IERC1155} from "@openzeppelin/contracts/token/ERC1155/IERC1155.sol";
import {AccessControl} from "@openzeppelin/contracts/access/AccessControl.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {FederationControlled} from "../access/FederationControlled.sol";
import {GameRegistry} from "../game/GameRegistry.sol";
import {ResourceNFT} from "../resources/ResourceNFT.sol";

/// @title Marketplace
/// @notice Mercado único del ecosistema (estilo Auction House). MULTI-TOKEN desde el
///         día 1: acepta wE4C, USDC y cualquier ERC-20 que la DAO habilite — NO
///         hardcodea la moneda (corrección al diseño de la visión, ver PLAN-UNIFICADO §3).
///         Fees: 2.5% DAO + 1.5% dev del juego origen (0.5% al propositor en Tier 2 se
///         resuelve como sub-split off-chain del dev, o extensión futura).
contract Marketplace is FederationControlled, ERC1155Holder, ReentrancyGuard {
    using SafeERC20 for IERC20;

    ResourceNFT public immutable resources;
    GameRegistry public immutable registry;

    uint16 public constant DAO_FEE_BPS = 250;      // 2.5%
    uint16 public constant CREATOR_FEE_BPS = 150;  // 1.5%
    uint16 public constant BPS = 10_000;

    address public daoTreasury;
    mapping(address => bool) public acceptedToken; // wE4C, USDC, USDT...

    struct Listing {
        address seller;
        uint256 tokenId;
        uint256 quantity;
        address payToken;      // en qué ERC-20 se cobra
        uint256 pricePerUnit;  // en unidades de payToken
        bool active;
    }

    uint256 public nextListingId = 1;
    mapping(uint256 => Listing) public listings;

    event TokenAccepted(address token, bool accepted);
    event Listed(uint256 indexed id, address seller, uint256 tokenId, uint256 qty, address payToken, uint256 price);
    event Bought(uint256 indexed id, address buyer, uint256 qty, uint256 paid);
    event Cancelled(uint256 indexed id);

    error TokenNotAccepted();
    error NotSeller();
    error Inactive();
    error InsufficientQty();

    constructor(address federationAdmin, ResourceNFT _resources, GameRegistry _registry, address _daoTreasury)
        FederationControlled(federationAdmin)
    {
        resources = _resources;
        registry = _registry;
        daoTreasury = _daoTreasury;
    }

    function setAcceptedToken(address token, bool accepted) external onlyFederation {
        acceptedToken[token] = accepted;
        emit TokenAccepted(token, accepted);
    }

    function setDaoTreasury(address t) external onlyFederation {
        daoTreasury = t;
    }

    function list(uint256 tokenId, uint256 quantity, address payToken, uint256 pricePerUnit)
        external
        returns (uint256 id)
    {
        if (!acceptedToken[payToken]) revert TokenNotAccepted();
        resources.safeTransferFrom(msg.sender, address(this), tokenId, quantity, "");
        id = nextListingId++;
        listings[id] = Listing(msg.sender, tokenId, quantity, payToken, pricePerUnit, true);
        emit Listed(id, msg.sender, tokenId, quantity, payToken, pricePerUnit);
    }

    function buy(uint256 id, uint256 quantity) external nonReentrant {
        Listing storage l = listings[id];
        if (!l.active) revert Inactive();
        if (quantity > l.quantity) revert InsufficientQty();

        uint256 gross = quantity * l.pricePerUnit;
        uint256 daoFee = (gross * DAO_FEE_BPS) / BPS;
        uint256 creatorFee = (gross * CREATOR_FEE_BPS) / BPS;
        uint256 toSeller = gross - daoFee - creatorFee;

        IERC20 pay = IERC20(l.payToken);
        pay.safeTransferFrom(msg.sender, daoTreasury, daoFee);
        pay.safeTransferFrom(msg.sender, _creatorOf(l.tokenId), creatorFee);
        pay.safeTransferFrom(msg.sender, l.seller, toSeller);

        l.quantity -= quantity;
        if (l.quantity == 0) l.active = false;
        resources.safeTransferFrom(address(this), msg.sender, l.tokenId, quantity, "");
        emit Bought(id, msg.sender, quantity, gross);
    }

    function cancel(uint256 id) external {
        Listing storage l = listings[id];
        if (l.seller != msg.sender) revert NotSeller();
        if (!l.active) revert Inactive();
        l.active = false;
        resources.safeTransferFrom(address(this), msg.sender, l.tokenId, l.quantity, "");
        emit Cancelled(id);
    }

    function _creatorOf(uint256 tokenId) internal view returns (address) {
        bytes32 gameId = resources.tokenGame(tokenId);
        (address dev,,,,,) = registry.games(gameId);
        return dev == address(0) ? daoTreasury : dev;
    }

    function supportsInterface(bytes4 id)
        public
        view
        override(AccessControl, ERC1155Holder)
        returns (bool)
    {
        return super.supportsInterface(id);
    }
}
