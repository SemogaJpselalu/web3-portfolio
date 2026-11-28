# StakingVault — Solidity / Foundry Portfolio

Production-grade staking vault built with Solidity 0.8.24 + OpenZeppelin v5.
Written as a portfolio piece to demonstrate secure smart-contract development
and test-driven design.

## What it does

- Stake an ERC-20 token, earn a proportional share of a per-second reward rate.
- `stake`, `withdraw`, `claimReward`, `exit` (one-shot withdraw + claim).
- Owner can set reward rate and pause/unpause in an emergency.
- Rewards use a 1e18-per-share accumulator (`rewardPerTokenStored`) so tiny
  stakes (1 wei) still earn without rounding to zero.

## Security decisions (what a client should see)

| Concern | Mitigation |
|---|---|
| Reentrancy on token transfer | `ReentrancyGuard` on all token-moving functions; test drives a malicious token that re-enters `stake()` |
| Non-standard ERC-20 returns (USDT) | `SafeERC20` for `transferFrom` / `transfer` |
| Owner rug / fund takeover | Owner **cannot** recover staked principal — `recoverExtra` reverts on `stakingToken`; test proves it |
| Emergency stop | `Pausable` blocks stake/withdraw/claim; tests prove it |
| Reward math drift | Per-share accumulator with 1e18 precision; 1 wei stake test proves no rounding to zero |
| Access control | `Ownable`; custom errors tested |

## Verified results

```
forge build    -> success (warnings only)
forge test     -> 14 passed, 0 failed
forge coverage -> StakingVault.sol: 100% lines, 98.61% statements, 100% funcs
```

Run it yourself:

```bash
forge install
forge build
forge test -vv
forge coverage --report summary
```

## Files

- `src/StakingVault.sol` — the contract
- `test/StakingVault.t.sol` — 14 tests including adversarial cases
- `script/Deploy.s.sol` — deployment script (local / testnet via `--rpc-url`)

## Author

Wahyudi A — Solidity / Web3 developer (Indonesia, remote).
