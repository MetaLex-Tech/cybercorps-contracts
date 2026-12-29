// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.28;

import {MetaDAOPackFactoryDeployer} from "./MetaDAOPackFactoryDeployer.sol";
import {MetaDAOPack, MetaDAOPackTemplates} from "./libs/MetaDAOPackTemplates.sol";
import {Script, console2} from "forge-std/Script.sol";

/// @notice Runs `MetaDAOPackFactoryDeployer` for one pack and prints the values that
///   the app needs. `args` is the ABI encoding of the constructor's argument; the
///   webapp prints it from its own pack constants. Without `--broadcast` this is a
///   simulation on a local fork and sends nothing:
///
///   forge script script/deploy-metadao-pack-factory.s.sol --sig "run(bytes)" <args> \
///     --rpc-url <url> --sender <deploying wallet>
contract DeployMetaDAOPackFactoryScript is Script {
    function run(bytes calldata args) external returns (MetaDAOPackFactoryDeployer deployer) {
        MetaDAOPack memory pack = abi.decode(args, (MetaDAOPack));
        console2.log("chainId:", block.chainid);
        console2.log("segCo template:", pack.segCoTitle);
        console2.log(" ", pack.segCoUri);
        console2.log("board consent template:", pack.boardConsentTitle);
        console2.log(" ", pack.boardConsentUri);
        console2.log("global fields:", pack.globalFields.length);

        vm.broadcast();
        deployer = new MetaDAOPackFactoryDeployer(pack);

        console2.log("factory (proxy):", deployer.factory());
        console2.log("auth:", deployer.auth());
        console2.log("deployed by (owner until revoked):", deployer.deployedBy());
        console2.log("segCo template id:", vm.toString(MetaDAOPackTemplates.id(pack.segCoTitle)));
        console2.log("board consent template id:", vm.toString(MetaDAOPackTemplates.id(pack.boardConsentTitle)));
        console2.log("next: the registry owner allowlists the proxy; the officer stores the escrowed signatures");
    }
}
