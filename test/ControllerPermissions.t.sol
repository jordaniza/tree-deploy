// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Recipes} from "capital-tree/script/Recipes.sol";
import {ComponentRegistry} from "capital-tree/src/registry/ComponentRegistry.sol";
import {Test} from "forge-std/Test.sol";
import {PrepareInstallation} from "../script/PrepareInstallation.s.sol";
import {CapitalTreePluginSetup as Setup} from "capital-tree/src/setup/CapitalTreePluginSetup.sol";
import {
    PAUSE_PERMISSION_ID,
    CHECKPOINT_PERMISSION_ID,
    SYNC_PERMISSION_ID,
    SET_SETTINGS_PERMISSION_ID,
    TRIGGER_PERMISSION_ID
} from "capital-tree/src/lib/constants.sol";

contract ControllerPermissionsTest is Test {
    PrepareInstallation internal preparation;
    address internal constant DAO = address(0xDA0);
    address internal constant CONTROLLER = address(0xC0);

    /// Use the same config reader and recipe builder as deployment.
    function setUp() public {
        preparation = new PrepareInstallation();
    }

    /// Both recipes keep DAO permissions and give the controller pause, checkpoint and sync.
    function testControllerGrantsForBothRecipesAndTriggerModes() public view {
        PrepareInstallation.RecipeSettings memory settings = preparation.readRecipe(vm.readFile("config/katana.json"));
        settings.trustedController = CONTROLLER;
        settings.feeRecipient = address(0xFEE);
        for (uint256 i; i < 4; ++i) {
            settings.kind = i < 2 ? "donate" : "keep";
            settings.publicTrigger = i % 2 == 0;
            Setup.InstallParams memory recipe = preparation.buildRecipe(settings, DAO);
            uint256 offset = settings.publicTrigger ? 1 : 0;
            assertEq(recipe.pluginPermissions.length, offset + 2);
            if (settings.publicTrigger) {
                assertGrant(recipe.pluginPermissions[0], address(type(uint160).max), TRIGGER_PERMISSION_ID);
            }
            assertGrant(recipe.pluginPermissions[offset], DAO, PAUSE_PERMISSION_ID);
            assertGrant(recipe.pluginPermissions[offset + 1], CONTROLLER, PAUSE_PERMISSION_ID);
            assertEq(recipe.budget.permissions.length, 4);
            assertGrant(recipe.budget.permissions[0], DAO, SET_SETTINGS_PERMISSION_ID);
            assertGrant(recipe.budget.permissions[1], DAO, SYNC_PERMISSION_ID);
            assertGrant(recipe.budget.permissions[2], CONTROLLER, CHECKPOINT_PERMISSION_ID);
            assertGrant(recipe.budget.permissions[3], CONTROLLER, SYNC_PERMISSION_ID);
        }
    }

    /// An unset placeholder must stop preparation before any deployment.
    function testRejectUnsetController() public {
        PrepareInstallation.RecipeSettings memory settings = preparation.readRecipe(vm.readFile("config/katana.json"));
        settings.trustedController = address(0);
        vm.expectRevert(bytes("Set trusted controller address"));
        preparation.validateRecipe(settings);
    }

    /// Each registry contains the four shared components and only its selected recipe leaf.
    function testDeployOnlyRecipeComponents() public {
        bytes32[10] memory ids = [
            Recipes.STREAM_BUDGET,
            Recipes.OPEN_FILL,
            Recipes.WEIGHT_SPLITTER,
            Recipes.TRANSFER,
            Recipes.KEEP,
            Recipes.VAULT_DONATE,
            Recipes.BALANCE_BUDGET,
            Recipes.MERKLE_CLAIM,
            Recipes.TRANSFER_TO_BENEFICIARY,
            Recipes.BURN
        ];
        for (uint256 recipe; recipe < 2; ++recipe) {
            ComponentRegistry registry = preparation.deployComponents(DAO, recipe == 0 ? "keep" : "donate").registry();
            for (uint256 i; i < ids.length; ++i) {
                (address implementation,) = registry.entries(ids[i]);
                bool required = i < 4 || i == 4 + recipe;
                if (required) assertGt(implementation.code.length, 0);
                else assertEq(implementation, address(0));
            }
        }
    }

    /// Reject an unsupported recipe before deploying components.
    function testRejectUnknownComponentRecipe() public {
        vm.expectRevert(bytes("Unknown recipe"));
        preparation.deployComponents(DAO, "unknown");
    }

    /// Compare both the recipient and the permission, not just the number of grants.
    function assertGrant(Setup.Grant memory grant, address who, bytes32 permission) internal pure {
        assertEq(grant.who, who);
        assertEq(grant.permissionId, permission);
    }
}
