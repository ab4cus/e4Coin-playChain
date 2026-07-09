// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {E4CSwap} from "../src/market/E4CSwap.sol";
import {MockUSDC} from "../src/mocks/MockUSDC.sol";
import {WrappedE4C} from "../src/bridge/E4CBridge.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

contract E4CSwapTest is Test {
    E4CSwap swapPool;
    WrappedE4C wE4C;
    MockUSDC usdc;

    address federation = makeAddr("federation");
    address player = makeAddr("player");

    // liquidez inicial: 100 000 wE4C / 85 000 USDC (≈ 1 wE4C = 0,85 USDC)
    uint256 constant L_WE4C = 100_000e18;
    uint256 constant L_USDC = 85_000e6;

    function setUp() public {
        wE4C = new WrappedE4C(federation);
        usdc = new MockUSDC(federation);
        swapPool = new E4CSwap(federation, IERC20(address(wE4C)), IERC20(address(usdc)));

        vm.startPrank(federation);
        wE4C.mint(federation, L_WE4C);
        usdc.mint(federation, L_USDC);
        wE4C.approve(address(swapPool), L_WE4C);
        usdc.approve(address(swapPool), L_USDC);
        swapPool.addLiquidity(L_WE4C, L_USDC);
        // el jugador tiene 100 wE4C para operar
        wE4C.mint(player, 100e18);
        vm.stopPrank();
    }

    function _quote(uint256 amountIn, uint256 rIn, uint256 rOut, uint256 feeBps)
        internal
        pure
        returns (uint256)
    {
        uint256 inWithFee = amountIn * (10_000 - feeBps);
        return (inWithFee * rOut) / (rIn * 10_000 + inWithFee);
    }

    function test_SwapWE4CForUSDC() public {
        uint256 amountIn = 10e18;
        uint256 expected = _quote(amountIn, L_WE4C, L_USDC, 30);
        assertEq(
            swapPool.getAmountOut(amountIn, address(wE4C)), expected, "cotizacion x*y=k con fee"
        );

        vm.startPrank(player);
        wE4C.approve(address(swapPool), amountIn);
        uint256 out = swapPool.swap(address(wE4C), amountIn, expected, player);
        vm.stopPrank();

        assertEq(out, expected);
        assertEq(usdc.balanceOf(player), expected, "el jugador recibe USDC");
        (uint112 rW, uint112 rU) = swapPool.getReserves();
        assertEq(uint256(rW), L_WE4C + amountIn, "reserva wE4C sube");
        assertEq(uint256(rU), L_USDC - expected, "reserva USDC baja");
    }

    function test_SwapRoundTripBothDirections() public {
        vm.startPrank(player);
        wE4C.approve(address(swapPool), 10e18);
        uint256 usdcOut = swapPool.swap(address(wE4C), 10e18, 0, player);
        usdc.approve(address(swapPool), usdcOut);
        uint256 we4cBack = swapPool.swap(address(usdc), usdcOut, 0, player);
        vm.stopPrank();
        // por la fee (2 x 0,30%) y el impacto en precio, vuelve menos de lo que salió
        assertLt(we4cBack, 10e18, "el round-trip paga fee dos veces");
        assertGt(we4cBack, 9.9e18, "pero la perdida es acotada con este tamano");
    }

    function test_RevertWhen_SlippageExceeded() public {
        uint256 expected = swapPool.getAmountOut(10e18, address(wE4C));
        vm.startPrank(player);
        wE4C.approve(address(swapPool), 10e18);
        vm.expectRevert(
            abi.encodeWithSelector(E4CSwap.SlippageExceeded.selector, expected, expected + 1)
        );
        swapPool.swap(address(wE4C), 10e18, expected + 1, player);
        vm.stopPrank();
    }

    function test_RevertWhen_InvalidTokenOrZero() public {
        vm.expectRevert(E4CSwap.InvalidToken.selector);
        swapPool.getAmountOut(1e18, address(0xBAD));
        vm.expectRevert(E4CSwap.ZeroAmount.selector);
        swapPool.getAmountOut(0, address(wE4C));
    }

    function test_PauseBlocksSwap() public {
        vm.prank(federation);
        swapPool.pause();
        vm.startPrank(player);
        wE4C.approve(address(swapPool), 1e18);
        vm.expectRevert(); // Pausable: EnforcedPause
        swapPool.swap(address(wE4C), 1e18, 0, player);
        vm.stopPrank();
        vm.prank(federation);
        swapPool.unpause();
        vm.startPrank(player);
        swapPool.swap(address(wE4C), 1e18, 0, player);
        vm.stopPrank();
    }

    function test_FeeGovernance() public {
        // la fee la cambia solo la federación y con techo del 1%
        vm.expectRevert();
        swapPool.setFeeBps(50); // sin rol

        vm.prank(federation);
        vm.expectRevert(E4CSwap.FeeTooHigh.selector);
        swapPool.setFeeBps(101);

        vm.prank(federation);
        swapPool.setFeeBps(50);
        assertEq(swapPool.feeBps(), 50);
        assertEq(
            swapPool.getAmountOut(10e18, address(wE4C)),
            _quote(10e18, L_WE4C, L_USDC, 50),
            "la cotizacion usa la nueva fee"
        );
    }

    function test_OnlyFederationManagesLiquidity() public {
        vm.startPrank(player);
        vm.expectRevert();
        swapPool.addLiquidity(1e18, 0);
        vm.expectRevert();
        swapPool.removeLiquidity(1e18, 0, player);
        vm.stopPrank();

        // la federación retira hacia la tesorería
        vm.prank(federation);
        swapPool.removeLiquidity(1_000e18, 850e6, federation);
        (uint112 rW, uint112 rU) = swapPool.getReserves();
        assertEq(uint256(rW), L_WE4C - 1_000e18);
        assertEq(uint256(rU), L_USDC - 850e6);
        assertEq(wE4C.balanceOf(federation), 1_000e18);
    }

    function testFuzz_QuoteNeverExceedsReserves(uint96 amountIn) public view {
        vm.assume(amountIn > 0);
        uint256 out = swapPool.getAmountOut(uint256(amountIn), address(wE4C));
        assertLt(out, L_USDC, "el output nunca vacia la reserva");
    }
}
