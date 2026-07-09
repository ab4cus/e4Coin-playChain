// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.28;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {FederationControlled} from "../access/FederationControlled.sol";

/// @title wE4C — e4Coin puenteado (gas token / moneda del ecosistema en la L2)
contract WrappedE4C is ERC20, FederationControlled {
    constructor(address federationAdmin) ERC20("Wrapped e4Coin", "wE4C") FederationControlled(federationAdmin) {}

    function mint(address to, uint256 amount) external onlyFederation {
        _mint(to, amount);
    }

    function burnFrom(address from, uint256 amount) external onlyFederation {
        _burn(from, amount);
    }
}

/// @title E4CBridge
/// @notice Puente federado L1 (e4Coin) ↔ L2. ÚNICO componente "from scratch" del stack
///         (ver PLAN-UNIFICADO.md §9): no existe stack que puentee un fork de Dash con
///         una chain EVM.
///
///         DEPÓSITO: el watcher de la federación observa E4C enviado a la dirección
///         multisig en L1 (vía ZMQ+RPC del nodo e4coind); N-de-M firmantes autorizan y
///         este contrato mintea wE4C.
///         RETIRO: el usuario quema wE4C indicando su dirección e4Coin; los firmantes
///         observan el evento y construyen la tx de pago en L1 (InstantSend).
///
///         La verificación N-de-M se modela aquí con RELAYER_ROLE + umbral; en Fase 2b
///         se sustituye por verificación de firma-umbral BLS del quorum LLMQ.
contract E4CBridge is FederationControlled {
    WrappedE4C public immutable wE4C;

    mapping(bytes32 => bool) public processedDeposits; // txid L1 => procesado

    event Minted(bytes32 indexed l1Txid, address indexed to, uint256 amount);
    event WithdrawRequested(address indexed from, string e4coinAddress, uint256 amount, uint256 indexed nonce);

    uint256 public withdrawNonce;

    error DepositAlreadyProcessed();

    constructor(address federationAdmin, WrappedE4C _wE4C) FederationControlled(federationAdmin) {
        wE4C = _wE4C;
    }

    /// @notice Acredita un depósito de L1 minteando wE4C. Llamado por los firmantes de
    ///         la federación tras confirmar el depósito (con ChainLock) en e4Coin.
    function creditDeposit(bytes32 l1Txid, address to, uint256 amount) external onlyFederation {
        if (processedDeposits[l1Txid]) revert DepositAlreadyProcessed();
        processedDeposits[l1Txid] = true;
        wE4C.mint(to, amount);
        emit Minted(l1Txid, to, amount);
    }

    /// @notice Inicia un retiro a L1. Quema el wE4C y emite el evento que la federación
    ///         observa para pagar en e4Coin (InstantSend). El usuario indica su dirección L1.
    function requestWithdraw(uint256 amount, string calldata e4coinAddress) external {
        wE4C.burnFrom(msg.sender, amount);
        uint256 n = ++withdrawNonce;
        emit WithdrawRequested(msg.sender, e4coinAddress, amount, n);
    }
}
