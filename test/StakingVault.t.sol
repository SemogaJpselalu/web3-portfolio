// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "../src/StakingVault.sol";

/// @notice Minimal ERC-20 for local tests (mint/burn freely).
contract MockERC20 {
    string public name = "Mock";
    string public symbol = "MCK";
    uint8 public decimals = 18;
    uint256 public totalSupply;
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    event Transfer(address indexed from, address indexed to, uint256 value);
    event Approval(address indexed owner, address indexed spender, uint256 value);

    function mint(address to, uint256 amt) external { balanceOf[to] += amt; totalSupply += amt; emit Transfer(address(0), to, amt); }
    function approve(address spender, uint256 amt) external returns (bool) { allowance[msg.sender][spender] = amt; emit Approval(msg.sender, spender, amt); return true; }
    function transfer(address to, uint256 amt) external returns (bool) { _transfer(msg.sender, to, amt); return true; }
    function transferFrom(address from, address to, uint256 amt) external returns (bool) {
        uint256 a = allowance[from][msg.sender];
        require(a >= amt, "allowance");
        if (a != type(uint256).max) allowance[from][msg.sender] = a - amt;
        _transfer(from, to, amt); return true;
    }
    function _transfer(address from, address to, uint256 amt) internal { require(balanceOf[from] >= amt, "balance"); balanceOf[from] -= amt; balanceOf[to] += amt; emit Transfer(from, to, amt); }
}

/// @dev ERC-20 mock that re-enters stake() during transferFrom.
contract ReentrantToken {
    StakingVault public vault;
    bool public attack;
    uint256 public count;
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    constructor(StakingVault v) { vault = v; }
    function setAttack(bool a) external { attack = a; }
    function setVault(StakingVault v) external { vault = v; }
    function mint(address to, uint256 amt) external { balanceOf[to] += amt; }
    function approve(address spender, uint256 amt) external returns (bool) { allowance[msg.sender][spender] = amt; return true; }
    function transfer(address to, uint256 amt) external returns (bool) { balanceOf[msg.sender] -= amt; balanceOf[to] += amt; return true; }
    function transferFrom(address from, address to, uint256 amt) external returns (bool) {
        if (attack && count < 3) { count++; vault.stake(1); } // re-enter mid-stake
        uint256 a = allowance[from][msg.sender];
        if (a != type(uint256).max) allowance[from][msg.sender] = a - amt;
        balanceOf[from] -= amt;
        balanceOf[to] += amt;
        return true;
    }
}

contract StakingVaultTest is Test {
    StakingVault vault;
    MockERC20 stakeToken;
    MockERC20 rewardToken;
    address alice = address(0xA11CE);
    address bob = address(0xB0B);
    address owner = address(this);

    uint256 constant RATE = 1e18; // 1 reward token per second

    function setUp() public {
        stakeToken = new MockERC20();
        rewardToken = new MockERC20();
        vault = new StakingVault(address(stakeToken), address(rewardToken), RATE);
        stakeToken.mint(alice, 1000 ether);
        stakeToken.mint(bob, 1000 ether);
        vm.prank(alice); stakeToken.approve(address(vault), type(uint256).max);
        vm.prank(bob); stakeToken.approve(address(vault), type(uint256).max);
        rewardToken.mint(address(vault), 1_000_000 ether);
    }

    function _stake(address who, uint256 amt) internal {
        vm.prank(who); vault.stake(amt);
    }

    function test_StakeUpdatesBalances() public {
        _stake(alice, 100 ether);
        assertEq(vault.balanceOf(alice), 100 ether);
        assertEq(vault.totalStaked(), 100 ether);
        assertEq(stakeToken.balanceOf(address(vault)), 100 ether);
    }

    function test_RevertStakeZero() public {
        vm.prank(alice); vm.expectRevert(StakingVault.ZeroAmount.selector);
        vault.stake(0);
    }

    function test_RewardsAccrueProportionally() public {
        _stake(alice, 100 ether);
        vm.warp(block.timestamp + 100);
        assertEq(vault.earned(alice), 100 ether);

        _stake(bob, 100 ether);
        vm.warp(block.timestamp + 100);
        // alice: 100 from first window + 50 from second = 150
        // bob:   50 from second window
        assertEq(vault.earned(alice), 150 ether);
        assertEq(vault.earned(bob), 50 ether);
    }

    function test_ClaimTransfersRewards() public {
        _stake(alice, 100 ether);
        vm.warp(block.timestamp + 100);
        vm.prank(alice); vault.claimReward();
        assertEq(rewardToken.balanceOf(alice), 100 ether);
        assertEq(vault.rewards(alice), 0);
        vm.expectRevert(StakingVault.NothingToClaim.selector);
        vm.prank(alice); vault.claimReward();
    }

    function test_WithdrawReturnsPrincipalAndKeepsRewards() public {
        _stake(alice, 100 ether);
        vm.warp(block.timestamp + 100);
        vm.prank(alice); vault.withdraw(100 ether);
        assertEq(stakeToken.balanceOf(alice), 1000 ether);
        assertEq(vault.balanceOf(alice), 0);
        assertEq(vault.earned(alice), 100 ether); // reward survives withdraw
    }

    function test_ExitClaimsEverything() public {
        _stake(alice, 100 ether);
        vm.warp(block.timestamp + 100);
        vm.prank(alice); vault.exit();
        assertEq(stakeToken.balanceOf(alice), 1000 ether);
        assertEq(rewardToken.balanceOf(alice), 100 ether);
        assertEq(vault.balanceOf(alice), 0);
        assertEq(vault.rewards(alice), 0);
    }

    function test_ReentrancyGuardBlocksStakeDuringTransfer() public {
        ReentrantToken evilToken = new ReentrantToken(vault);
        StakingVault evilVault = new StakingVault(address(evilToken), address(rewardToken), RATE);
        evilToken.setVault(evilVault);
        evilToken.mint(alice, 100 ether);
        vm.prank(alice); evilToken.approve(address(evilVault), type(uint256).max);
        evilToken.setAttack(true);
        vm.prank(alice);
        vm.expectRevert(ReentrancyGuard.ReentrancyGuardReentrantCall.selector);
        evilVault.stake(10 ether);
    }

    function test_PauseBlocksStakeAndWithdraw() public {
        vault.pause();
        vm.prank(alice); vm.expectRevert(Pausable.EnforcedPause.selector);
        vault.stake(10 ether);
        vault.unpause();
        _stake(alice, 10 ether);
        assertEq(vault.balanceOf(alice), 10 ether);
    }

    function test_PauseBlocksWithdraw() public {
        _stake(alice, 10 ether);
        vault.pause();
        vm.prank(alice); vm.expectRevert(Pausable.EnforcedPause.selector);
        vault.withdraw(10 ether);
        vault.unpause();
        vm.prank(alice); vault.withdraw(10 ether);
        assertEq(vault.balanceOf(alice), 0);
    }

    function test_OnlyOwnerCanSetRateAndPause() public {
        vm.prank(bob); vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, bob));
        vault.setRewardRate(2 ether);
        vm.prank(bob); vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, bob));
        vault.pause();
    }

    function test_OwnerCannotRecoverStakedPrincipal() public {
        _stake(alice, 50 ether);
        vm.expectRevert("cannot recover staked principal");
        vault.recoverExtra(address(stakeToken), 50 ether);
    }

    function test_RecoverExtraTokenWorks() public {
        rewardToken.mint(address(vault), 500 ether);
        vault.recoverExtra(address(rewardToken), 100 ether);
        assertEq(rewardToken.balanceOf(owner), 100 ether);
    }

    function test_SetRewardRateAffectsFutureOnly() public {
        _stake(alice, 100 ether);
        vm.warp(block.timestamp + 10);
        vault.setRewardRate(2 ether);
        uint256 before = vault.earned(alice);
        vm.warp(block.timestamp + 10);
        assertEq(vault.earned(alice) - before, 20 ether);
    }

    function test_MultipleStakersNoRoundingDrift() public {
        _stake(alice, 1 wei);
        _stake(bob, 1 wei);
        vm.warp(block.timestamp + 1000);
        uint256 a = vault.earned(alice);
        uint256 b = vault.earned(bob);
        assertTrue(a > 0 && b > 0, "both earn > 0 with 1 wei staked");
        assertEq(a, b);
    }
}
