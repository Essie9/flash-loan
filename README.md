# Flash Loan - Smart Contract Documentation

## Overview
Flash Loan protocol enables uncollateralized instant loans within a single block, featuring dynamic fees, liquidity provision rewards, and multi-asset support.

## Problem Solved
- **Capital Inefficiency**: Zero-collateral loans for arbitrage
- **Liquidity Fragmentation**: Pooled liquidity for flash loans
- **Static Pricing**: Dynamic fees based on utilization
- **MEV Opportunities**: Democratized arbitrage access

## Key Features

### Core Functionality
- Single-block loan execution
- Dynamic fee calculation
- Share-based liquidity provision
- Reentrancy protection
- Emergency pause mechanism

### Fee Structure
- Base fee: 0.09%
- Dynamic adjustment based on utilization
- Protocol fee: 10% of collected fees
- Provider rewards: 90% of fees

## Contract Functions

### Pool Management

#### `create-pool`
- **Parameters**: asset, max-loan-size
- **Returns**: pool-id
- **Access**: Owner only

#### `provide-liquidity`
- **Parameters**: pool-id, amount
- **Returns**: shares
- **Effect**: Adds liquidity, mints shares

#### `withdraw-liquidity`
- **Parameters**: pool-id, shares
- **Returns**: amount
- **Requirements**: Sufficient available liquidity

### Flash Loan Operations

#### `borrow`
- **Parameters**: pool-id, amount
- **Returns**: loan-id
- **Requirements**: Available liquidity, within max size

#### `repay`
- **Parameters**: loan-id
- **Returns**: success
- **Requirements**: Same block, sufficient balance

#### `liquidate-expired-loan`
- **Parameters**: loan-id
- **Effect**: Marks defaulted loans

### Admin Functions
- `toggle-emergency-pause`: Emergency shutdown
- `update-pool-status`: Activate/deactivate pools
- `update-fees`: Adjust fee parameters
- `withdraw-protocol-fees`: Collect protocol revenue

### Read Functions
- `get-pool`: Pool details
- `get-loan`: Loan information
- `get-provider-position`: LP position
- `calculate-withdrawal-amount`: Share value
- `get-current-fee`: Dynamic fee quote

## Usage Examples

```clarity
;; Create liquidity pool
(contract-call? .flash-loan create-pool 
    'SP2J6Y09...  ;; asset contract
    u10000000)    ;; max 10 STX per loan

;; Provide liquidity
(contract-call? .flash-loan provide-liquidity u1 u5000000)

;; Take flash loan
(contract-call? .flash-loan borrow u1 u1000000)

;; Repay within same block
(contract-call? .flash-loan repay u1)

;; Withdraw liquidity with earned fees
(contract-call? .flash-loan withdraw-liquidity u1 u100)
```

## Fee Calculation
```
dynamic_fee = base_fee + (utilization * multiplier / 100)
utilization = borrowed / total_liquidity
```

## Security Features
1. **Reentrancy Guard**: Prevents recursive calls
2. **Same-Block Enforcement**: Loans must repay in same block
3. **Emergency Pause**: Crisis intervention
4. **Maximum Loan Size**: Risk limits per pool
5. **Utilization Caps**: Prevents over-borrowing

## Share Mechanics
```
shares = amount * 1000000 / share_price
value = shares * share_price / 1000000
share_price increases with fees
```

## Deployment
1. Deploy contract
2. Create pools for assets
3. Set initial fee parameters
4. Add initial liquidity
5. Monitor utilization rates

## Testing Checklist
- Flash loan cycle in single block
- Dynamic fee calculations
- Share price appreciation
- Liquidity provision/withdrawal
- Failed repayment handling
- Emergency pause functionality

## Risk Management
- Maximum loan sizes
- Dynamic fee adjustment
- Utilization monitoring
- Default tracking
- Emergency shutdown capability

## Use Cases
- **Arbitrage**: Cross-DEX price differences
- **Collateral Swaps**: Position refinancing
- **Liquidations**: Instant capital for liquidations
- **Self-Liquidation**: Avoid penalties
