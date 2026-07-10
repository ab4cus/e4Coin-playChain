// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.28;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {ERC20Permit} from "@openzeppelin/contracts/token/ERC20/extensions/ERC20Permit.sol";
import {ERC20Votes} from "@openzeppelin/contracts/token/ERC20/extensions/ERC20Votes.sol";
import {Nonces} from "@openzeppelin/contracts/utils/Nonces.sol";
import {FederationControlled} from "../access/FederationControlled.sol";

/// @title E4CVotes — token de gobernanza de Play4Chain (poder de voto).
/// @notice El poder de voto de la DAO. En la visión es "E4C stakeado": en producción
///         se acuña al hacer stake de wE4C/E4C; aquí la federación puede acuñarlo para
///         el arranque (Fase 0). ERC20Votes con checkpoints para el Governor.
///
///         Recuerda: para votar hay que DELEGAR (delegate(self) o a otro) — los votos
///         no cuentan hasta delegarlos (estándar ERC20Votes).
contract E4CVotes is ERC20, ERC20Permit, ERC20Votes, FederationControlled {
    constructor(address federationAdmin)
        ERC20("e4Coin Governance", "gE4C")
        ERC20Permit("e4Coin Governance")
        FederationControlled(federationAdmin)
    {}

    /// @notice Acuña poder de voto. Fase 0: la federación reparte/asigna. En Fase 2+
    ///         este rol pasa a un contrato de staking (stake wE4C -> mint gE4C).
    function mint(address to, uint256 amount) external onlyFederation {
        _mint(to, amount);
    }

    // --- resolución de herencia múltiple (OZ v5) ---
    function _update(address from, address to, uint256 value)
        internal
        override(ERC20, ERC20Votes)
    {
        super._update(from, to, value);
    }

    function nonces(address owner)
        public
        view
        override(ERC20Permit, Nonces)
        returns (uint256)
    {
        return super.nonces(owner);
    }
}
