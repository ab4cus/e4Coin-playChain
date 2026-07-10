// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.28;

import {Script, console} from "forge-std/Script.sol";
import {GameRegistry} from "../src/game/GameRegistry.sol";
import {ResourceNFT} from "../src/resources/ResourceNFT.sol";
import {SessionOracle} from "../src/oracle/SessionOracle.sol";
import {WrappedE4C, E4CBridge} from "../src/bridge/E4CBridge.sol";
import {Marketplace} from "../src/market/Marketplace.sol";
import {E4CSwap} from "../src/market/E4CSwap.sol";
import {MockUSDC} from "../src/mocks/MockUSDC.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IdentityRegistry} from "../src/identity/IdentityRegistry.sol";
import {E4CVotes} from "../src/governance/E4CVotes.sol";
import {Play4ChainDAO} from "../src/governance/Play4ChainDAO.sol";
import {TimelockController} from "@openzeppelin/contracts/governance/TimelockController.sol";

/// @notice Despliega y cablea todo el stack L2 en una cadena EVM (anvil/testnet).
///         Registra HelioMultiverso como juego Tier 0 y deja el Oracle listo para
///         acuñar recursos. Imprime las direcciones en JSON para los sidecars.
///
/// Variables de entorno:
///   DEPLOYER_PK      clave del deployer/federación (anvil account 0 por defecto)
///   GAME_SIGNER      dirección que firma las sesiones del game server (Tier 0)
///   ORACLE_RELAYER   dirección del relayer que envía sesiones (paga gas)
contract DeployAndWire is Script {
    // gameId de HelioMultiverso (el juego insignia)
    bytes32 constant HELIO_GAME_ID = keccak256("heliomultiverso");

    function run() external {
        uint256 pk = vm.envOr("DEPLOYER_PK", uint256(0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80));
        address deployer = vm.addr(pk);
        address gameSigner = vm.envOr("GAME_SIGNER", deployer);
        address relayer = vm.envOr("ORACLE_RELAYER", deployer);

        vm.startBroadcast(pk);

        // --- núcleo ---
        IdentityRegistry identity = new IdentityRegistry(deployer);
        GameRegistry registry = new GameRegistry(deployer);
        ResourceNFT resources = new ResourceNFT(deployer, "https://meta.play4chain.gg/resource/{id}.json");
        SessionOracle oracle = new SessionOracle(deployer, registry, resources);

        // --- moneda, puente y mercado ---
        WrappedE4C wE4C = new WrappedE4C(deployer);
        E4CBridge bridge = new E4CBridge(deployer, wE4C);
        Marketplace market = new Marketplace(deployer, resources, registry, deployer);

        // --- cableado de permisos ---
        // El Oracle es el ÚNICO que puede acuñar recursos
        resources.grantRole(resources.MINTER_ROLE(), address(oracle));
        // El relayer de la federación puede enviar sesiones
        oracle.grantRole(oracle.RELAYER_ROLE(), relayer);
        // El bridge necesita mint/burn sobre wE4C (depósitos y retiros)
        wE4C.grantRole(wE4C.FEDERATION_ROLE(), address(bridge));
        // El mercado acepta wE4C desde el día 1 (USDC se añade en mainnet)
        market.setAcceptedToken(address(wE4C), true);

        // --- USDC + swap wE4C↔USDC (PLAN-WEBS §4.1) ---
        // En mainnet USDC es el token bridged canónico (USDC_ADDRESS por entorno);
        // en devnet/anvil se despliega el mock.
        address usdcAddr = vm.envOr("USDC_ADDRESS", address(0));
        if (usdcAddr == address(0)) {
            usdcAddr = address(new MockUSDC(deployer));
        }
        market.setAcceptedToken(usdcAddr, true);
        E4CSwap swapPool = new E4CSwap(deployer, IERC20(address(wE4C)), IERC20(usdcAddr));
        // liquidez inicial del pool (tramo operativo del premine): 100k wE4C / 85k USDC
        wE4C.mint(deployer, 100_000e18);
        wE4C.approve(address(swapPool), 100_000e18);
        uint256 usdcLiquidity = 85_000e6;
        if (MockUSDC(usdcAddr).hasRole(MockUSDC(usdcAddr).FEDERATION_ROLE(), deployer)) {
            MockUSDC(usdcAddr).mint(deployer, usdcLiquidity);
            IERC20(usdcAddr).approve(address(swapPool), usdcLiquidity);
            swapPool.addLiquidity(100_000e18, usdcLiquidity);
        }

        // --- registrar HelioMultiverso como juego Tier 0 (server-authoritative) ---
        registry.registerGame(
            HELIO_GAME_ID,
            deployer,                                   // dev wallet
            GameRegistry.Tier.Tier0_ServerAuthoritative,
            gameSigner,                                 // clave que firma las sesiones
            "ipfs://heliomultiverso-meta"
        );

        // --- gobernanza (DAO progresiva) ---
        E4CVotes votes = new E4CVotes(deployer);
        // timelock: en local 1 día (mainnet: 48h). Sin proposers/executors iniciales.
        address[] memory none = new address[](0);
        TimelockController timelock = new TimelockController(1 days, none, none, deployer);
        // Governor: delay 1 bloque, period 50 bloques (local), threshold 0, quórum 10%
        Play4ChainDAO dao = new Play4ChainDAO(votes, timelock, 1, 50, 0, 10);
        // el Governor propone; cualquiera ejecuta lo ya encolado
        timelock.grantRole(timelock.PROPOSER_ROLE(), address(dao));
        timelock.grantRole(timelock.EXECUTOR_ROLE(), address(0));

        // --- descentralización progresiva: el TIMELOCK (la DAO) gobierna el protocolo ---
        // Se le concede FEDERATION_ROLE en los contratos clave. La federación conserva
        // el suyo durante la Fase 0/1 (co-gobierno); en Fase 3 renuncia y la DAO manda sola.
        registry.grantRole(registry.FEDERATION_ROLE(), address(timelock));
        market.grantRole(market.FEDERATION_ROLE(), address(timelock));
        identity.grantRole(identity.FEDERATION_ROLE(), address(timelock));
        swapPool.grantRole(swapPool.FEDERATION_ROLE(), address(timelock));

        vm.stopBroadcast();

        // --- deploy.json para los sidecars (qd-oracle), escrito directamente ---
        string memory obj = "deploy";
        vm.serializeAddress(obj, "identityRegistry", address(identity));
        vm.serializeAddress(obj, "gameRegistry", address(registry));
        vm.serializeAddress(obj, "resourceNFT", address(resources));
        vm.serializeAddress(obj, "sessionOracle", address(oracle));
        vm.serializeAddress(obj, "wE4C", address(wE4C));
        vm.serializeAddress(obj, "e4cBridge", address(bridge));
        vm.serializeAddress(obj, "marketplace", address(market));
        vm.serializeAddress(obj, "e4cSwap", address(swapPool));
        vm.serializeAddress(obj, "usdc", usdcAddr);
        vm.serializeAddress(obj, "votesToken", address(votes));
        vm.serializeAddress(obj, "timelock", address(timelock));
        vm.serializeAddress(obj, "play4ChainDAO", address(dao));
        vm.serializeAddress(obj, "gameSigner", gameSigner);
        string memory out = vm.serializeBytes32(obj, "gameId", HELIO_GAME_ID);
        vm.writeJson(out, "./deploy.json");
        console.log("deploy.json escrito");
    }
}
