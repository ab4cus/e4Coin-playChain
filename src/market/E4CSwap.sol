// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity 0.8.28;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {FederationControlled} from "../access/FederationControlled.sol";

/// @title E4CSwap — pool wE4C/USDC del ecosistema
/// @notice AMM mínimo de producto constante (x·y=k) para que el jugador pase de la
///         moneda del ecosistema (wE4C) a stablecoin y viceversa sin salir de la
///         plataforma (PLAN-WEBS §4.1). Deliberadamente simple y auditable:
///         - Un único par (wE4C/USDC). Si el ecosistema lista más monedas, se
///           evaluará un router general (decisión abierta del plan).
///         - La liquidez la aporta/retira SOLO la federación (tramo operativo del
///           premine, 1%) — sin LP tokens ni riesgo de rug de terceros.
///         - Fee sobre el input (0,30% inicial) gobernable por FEDERATION_ROLE
///           (→ DAO vía timelock, como el resto del protocolo).
///         - Pausa de emergencia.
contract E4CSwap is FederationControlled, Pausable, ReentrancyGuard {
    using SafeERC20 for IERC20;

    IERC20 public immutable wE4C; // 18 decimales
    IERC20 public immutable usdc; // 6 decimales

    /// reservas contables (uint112 como los pares UniswapV2; sobra rango)
    uint112 private reserveWE4C;
    uint112 private reserveUSDC;

    /// fee en basis points sobre el token de entrada (30 = 0,30%)
    uint16 public feeBps = 30;
    uint16 public constant MAX_FEE_BPS = 100; // techo duro: 1%

    event Swapped(
        address indexed sender,
        address indexed tokenIn,
        uint256 amountIn,
        uint256 amountOut,
        address indexed to
    );
    event LiquidityAdded(uint256 amountWE4C, uint256 amountUSDC);
    event LiquidityRemoved(uint256 amountWE4C, uint256 amountUSDC, address indexed to);
    event FeeChanged(uint16 oldFeeBps, uint16 newFeeBps);

    error InvalidToken();
    error ZeroAmount();
    error InsufficientLiquidity();
    error SlippageExceeded(uint256 amountOut, uint256 minAmountOut);
    error FeeTooHigh();
    error ReserveOverflow();

    constructor(address federationAdmin, IERC20 _wE4C, IERC20 _usdc)
        FederationControlled(federationAdmin)
    {
        wE4C = _wE4C;
        usdc = _usdc;
    }

    // ---------------------------------------------------------------- lectura

    function getReserves() external view returns (uint112 _reserveWE4C, uint112 _reserveUSDC) {
        return (reserveWE4C, reserveUSDC);
    }

    /// @notice Cotiza cuánto sale del pool para `amountIn` de `tokenIn`
    ///         (x·y=k con fee sobre el input — la misma matemática que ejecuta swap()).
    function getAmountOut(uint256 amountIn, address tokenIn)
        public
        view
        returns (uint256 amountOut)
    {
        (uint256 rIn, uint256 rOut) = _reservesFor(tokenIn);
        if (amountIn == 0) revert ZeroAmount();
        if (rIn == 0 || rOut == 0) revert InsufficientLiquidity();
        uint256 inWithFee = amountIn * (10_000 - feeBps);
        amountOut = (inWithFee * rOut) / (rIn * 10_000 + inWithFee);
    }

    // ---------------------------------------------------------------- swap

    /// @notice Intercambia `amountIn` de `tokenIn` por el otro token del par.
    ///         Requiere approve previo. `minAmountOut` protege del slippage.
    function swap(address tokenIn, uint256 amountIn, uint256 minAmountOut, address to)
        external
        nonReentrant
        whenNotPaused
        returns (uint256 amountOut)
    {
        amountOut = getAmountOut(amountIn, tokenIn);
        if (amountOut < minAmountOut) revert SlippageExceeded(amountOut, minAmountOut);

        (IERC20 tIn, IERC20 tOut) = tokenIn == address(wE4C) ? (wE4C, usdc) : (usdc, wE4C);
        tIn.safeTransferFrom(msg.sender, address(this), amountIn);
        tOut.safeTransfer(to, amountOut);

        if (tokenIn == address(wE4C)) {
            _update(uint256(reserveWE4C) + amountIn, uint256(reserveUSDC) - amountOut);
        } else {
            _update(uint256(reserveWE4C) - amountOut, uint256(reserveUSDC) + amountIn);
        }
        emit Swapped(msg.sender, tokenIn, amountIn, amountOut, to);
    }

    // ---------------------------------------------------------------- federación

    /// @notice Añade liquidez (solo federación — tramo operativo del premine).
    function addLiquidity(uint256 amountWE4C, uint256 amountUSDC) external onlyFederation {
        if (amountWE4C > 0) wE4C.safeTransferFrom(msg.sender, address(this), amountWE4C);
        if (amountUSDC > 0) usdc.safeTransferFrom(msg.sender, address(this), amountUSDC);
        _update(uint256(reserveWE4C) + amountWE4C, uint256(reserveUSDC) + amountUSDC);
        emit LiquidityAdded(amountWE4C, amountUSDC);
    }

    /// @notice Retira liquidez hacia `to` (solo federación).
    function removeLiquidity(uint256 amountWE4C, uint256 amountUSDC, address to)
        external
        onlyFederation
    {
        _update(uint256(reserveWE4C) - amountWE4C, uint256(reserveUSDC) - amountUSDC);
        if (amountWE4C > 0) wE4C.safeTransfer(to, amountWE4C);
        if (amountUSDC > 0) usdc.safeTransfer(to, amountUSDC);
        emit LiquidityRemoved(amountWE4C, amountUSDC, to);
    }

    function setFeeBps(uint16 newFeeBps) external onlyFederation {
        if (newFeeBps > MAX_FEE_BPS) revert FeeTooHigh();
        emit FeeChanged(feeBps, newFeeBps);
        feeBps = newFeeBps;
    }

    function pause() external onlyFederation {
        _pause();
    }

    function unpause() external onlyFederation {
        _unpause();
    }

    // ---------------------------------------------------------------- interno

    function _reservesFor(address tokenIn) private view returns (uint256 rIn, uint256 rOut) {
        if (tokenIn == address(wE4C)) return (reserveWE4C, reserveUSDC);
        if (tokenIn == address(usdc)) return (reserveUSDC, reserveWE4C);
        revert InvalidToken();
    }

    function _update(uint256 newWE4C, uint256 newUSDC) private {
        if (newWE4C > type(uint112).max || newUSDC > type(uint112).max) revert ReserveOverflow();
        reserveWE4C = uint112(newWE4C);
        reserveUSDC = uint112(newUSDC);
    }
}
