// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.28;

import {AccessControl} from "@openzeppelin/contracts/access/AccessControl.sol";

/// @title FederationControlled
/// @notice Base de control de acceso para el arranque federado de Play4Chain.
///         La federación (los 25-30 masternodes operados por el proyecto) posee el
///         rol FEDERATION_ROLE. En fases posteriores el admin migra a la DAO
///         (Play4ChainDAO) y, más adelante, a un timelock — sin cambiar los contratos
///         que heredan de aquí. Ver PLAN-UNIFICADO.md (DAO progresiva Fase 0→3).
abstract contract FederationControlled is AccessControl {
    bytes32 public constant FEDERATION_ROLE = keccak256("FEDERATION_ROLE");

    constructor(address admin) {
        _grantRole(DEFAULT_ADMIN_ROLE, admin);
        _grantRole(FEDERATION_ROLE, admin);
    }

    modifier onlyFederation() {
        _checkRole(FEDERATION_ROLE);
        _;
    }
}
