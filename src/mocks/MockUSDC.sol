// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity 0.8.28;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {FederationControlled} from "../access/FederationControlled.sol";

/// @title MockUSDC — SOLO devnet/testnet
/// @notice Sustituto local del USDC canónico (6 decimales). En mainnet la L2 usa el
///         USDC bridged por el puente canónico de Orbit (PLAN-UNIFICADO §2) y este
///         contrato NO se despliega: DeployAndWire acepta USDC_ADDRESS por entorno.
contract MockUSDC is ERC20, FederationControlled {
    constructor(address federationAdmin)
        ERC20("USD Coin (mock)", "USDC")
        FederationControlled(federationAdmin)
    {}

    function decimals() public pure override returns (uint8) {
        return 6;
    }

    function mint(address to, uint256 amount) external onlyFederation {
        _mint(to, amount);
    }
}
