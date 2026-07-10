// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {E4CVotes} from "../src/governance/E4CVotes.sol";
import {Play4ChainDAO} from "../src/governance/Play4ChainDAO.sol";
import {TimelockController} from "@openzeppelin/contracts/governance/TimelockController.sol";
import {IGovernor} from "@openzeppelin/contracts/governance/IGovernor.sol";
import {GameRegistry} from "../src/game/GameRegistry.sol";

/// @notice Verifica el ciclo completo de gobernanza:
///   mint votos -> delegar -> proponer -> votar -> queue (timelock) -> ejecutar,
///   y comprueba que la acción (suspender un juego en GameRegistry) surtió efecto.
///   La DAO gobierna GameRegistry porque el timelock tiene FEDERATION_ROLE.
contract GovernanceTest is Test {
    E4CVotes votes;
    TimelockController timelock;
    Play4ChainDAO dao;
    GameRegistry registry;

    address federation = address(0xF00);
    address voter = address(0xA11CE);
    bytes32 constant GAME = keccak256("heliomultiverso");

    function setUp() public {
        // token de votos
        votes = new E4CVotes(federation);

        // timelock: minDelay 2 días; sin proposers/executors iniciales (se cablean abajo)
        address[] memory empty = new address[](0);
        timelock = new TimelockController(2 days, empty, empty, address(this));

        // governor: delay 1 bloque, period 50 bloques, threshold 0, quórum 10%
        dao = new Play4ChainDAO(votes, timelock, 1, 50, 0, 10);

        // roles del timelock: el Governor puede proponer; cualquiera ejecuta
        timelock.grantRole(timelock.PROPOSER_ROLE(), address(dao));
        timelock.grantRole(timelock.EXECUTOR_ROLE(), address(0));
        timelock.renounceRole(timelock.DEFAULT_ADMIN_ROLE(), address(this));

        // contrato gobernado: GameRegistry cuyo admin/federación es el TIMELOCK
        registry = new GameRegistry(address(timelock));
        vm.prank(address(timelock));
        registry.registerGame(GAME, address(0xBEEF), GameRegistry.Tier.Tier0_ServerAuthoritative, address(0xBEEF), "ipfs://x");

        // dar poder de voto al votante y delegar
        vm.prank(federation);
        votes.mint(voter, 1_000_000e18);
        vm.prank(voter);
        votes.delegate(voter);
        vm.roll(block.number + 1); // que el checkpoint de votos quede en el pasado
    }

    function test_FullGovernanceCycle() public {
        assertTrue(registry.isActive(GAME), "juego activo al inicio");

        // propuesta: suspender el juego (acción de gobernanza tipo D de la visión)
        address[] memory targets = new address[](1);
        uint256[] memory values = new uint256[](1);
        bytes[] memory calldatas = new bytes[](1);
        targets[0] = address(registry);
        values[0] = 0;
        calldatas[0] = abi.encodeCall(GameRegistry.suspendGame, (GAME));
        string memory desc = "Suspender heliomultiverso por prueba de gobernanza";

        uint256 pid = dao.propose(targets, values, calldatas, desc);

        // esperar a que abra la votación
        vm.roll(block.number + dao.votingDelay() + 1);
        assertEq(uint256(dao.state(pid)), uint256(IGovernor.ProposalState.Active), "activa");

        // votar a favor (support = 1)
        vm.prank(voter);
        dao.castVote(pid, 1);

        // cerrar la votación
        vm.roll(block.number + dao.votingPeriod() + 1);
        assertEq(uint256(dao.state(pid)), uint256(IGovernor.ProposalState.Succeeded), "aprobada");

        // encolar en el timelock
        bytes32 descHash = keccak256(bytes(desc));
        dao.queue(targets, values, calldatas, descHash);
        assertEq(uint256(dao.state(pid)), uint256(IGovernor.ProposalState.Queued), "en cola");

        // avanzar el timelock y ejecutar
        vm.warp(block.timestamp + 2 days + 1);
        dao.execute(targets, values, calldatas, descHash);
        assertEq(uint256(dao.state(pid)), uint256(IGovernor.ProposalState.Executed), "ejecutada");

        // efecto on-chain: el juego quedó suspendido POR LA DAO
        assertFalse(registry.isActive(GAME), "juego suspendido por la DAO");
    }

    function test_ProposalFailsWithoutVotes() public {
        address[] memory targets = new address[](1);
        uint256[] memory values = new uint256[](1);
        bytes[] memory calldatas = new bytes[](1);
        targets[0] = address(registry);
        calldatas[0] = abi.encodeCall(GameRegistry.suspendGame, (GAME));

        uint256 pid = dao.propose(targets, values, calldatas, "sin votos");
        vm.roll(block.number + dao.votingDelay() + 1);
        vm.roll(block.number + dao.votingPeriod() + 1);
        // sin votos a favor -> derrotada (no alcanza quórum)
        assertEq(uint256(dao.state(pid)), uint256(IGovernor.ProposalState.Defeated), "derrotada");
    }
}
