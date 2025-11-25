# Sylvan - Total Return Swaps Protocol

## Overview

Sylvan is an enterprise-grade Total Return Swap (TRS) protocol built on the Stacks blockchain, enabling users to gain synthetic exposure to various assets without direct ownership. The protocol facilitates financial derivatives that exchange the total return of an underlying asset for a fixed payment stream.

## Key Features

### 🎯 Core Capabilities
- **Synthetic Asset Exposure**: Gain exposure to asset price movements without holding the asset
- **Fixed/Floating Exchange**: Payer receives floating returns, pays fixed rate; Receiver receives fixed, pays floating
- **Collateralized Safety**: Over-collateralization requirements protect both parties
- **Mark-to-Market**: Real-time P&L tracking and position valuation
- **Automated Liquidation**: Undercollateralized positions are automatically liquidated
- **Multi-Asset Support**: Extensible to any asset with reliable price feeds

### 🏗️ Architecture Highlights
- **Modular Design**: Separated oracle, asset management, and swap logic
- **Gas Optimized**: Efficient data structures and calculation methods
- **Security First**: Comprehensive validation, authorization checks, and emergency pause
- **Enterprise Ready**: Robust error handling and detailed event tracking

## Protocol Mechanics

### How Total Return Swaps Work

```
Payer (Long Synthetic Position)
├─ Posts Collateral (150%+ of notional)
├─ Receives: Asset Price Returns (floating leg)
└─ Pays: Fixed Rate (annual basis points)

Receiver (Short Synthetic Position)
├─ Posts Collateral (150%+ of notional)
├─ Receives: Fixed Rate Payments
└─ Pays: Asset Price Returns (floating leg)

Net Settlement = Floating Returns - Fixed Payments
```

### Example Trade Flow

**Scenario**: Alice wants BTC exposure without buying BTC

1. **Setup**
   - Alice (Payer) creates swap: 1M STX notional, 3% fixed rate, 6 months
   - Bob (Receiver) accepts by posting collateral
   - Current BTC price: $40,000

2. **During Swap Life**
   - Mark-to-market updates track unrealized P&L
   - If BTC rises to $50,000: Alice gains, Bob loses
   - If collateral ratio falls below 120%: Liquidation triggers

3. **At Maturity**
   - Final BTC price: $48,000 (+20% return)
   - Alice receives: 200K STX (20% of notional)
   - Alice pays: 15K STX (3% fixed rate for 6 months)
   - Net to Alice: +185K STX
   - Bob receives fixed payment but loses on floating leg

## Technical Architecture

### Smart Contract Structure

```
Sylvan Protocol
│
├── Oracle Management
│   ├── Price Feed Registry
│   ├── Oracle Authorization
│   └── Staleness Detection
│
├── Asset Configuration
│   ├── Supported Assets Registry
│   ├── Min/Max Notional Limits
│   └── Collateral Requirements
│
├── Swap Lifecycle
│   ├── Creation & Initialization
│   ├── Collateral Management
│   ├── Mark-to-Market Updates
│   ├── Settlement Execution
│   └── Liquidation Processing
│
└── Position Tracking
    ├── User Portfolio Management
    ├── Collateralization Monitoring
    └── P&L Calculation
```

### Data Models

**Swap Structure**
```clarity
{
    payer: principal,              // Long position holder
    receiver: principal,           // Short position holder
    notional-amount: uint,         // Contract size
    asset-identifier: string,      // Underlying asset
    initial-price: uint,           // Starting price
    fixed-rate-bps: uint,          // Annual fixed rate
    collateral-payer: uint,        // Payer's collateral
    collateral-receiver: uint,     // Receiver's collateral
    start-block: uint,             // Inception timestamp
    maturity-block: uint,          // Expiration timestamp
    settled: bool,                 // Settlement status
    cumulative-pnl-payer: int,     // Payer's net P&L
    cumulative-pnl-receiver: int   // Receiver's net P&L
}
```

## Usage Guide

### For Liquidity Providers (Receivers)

**Why Provide TRS?**
- Earn fixed yield on capital
- Short synthetic exposure to assets
- Diversify yield strategies

**Steps to Provide**
1. Monitor available swap requests
2. Assess risk/reward of fixed rate vs. asset outlook
3. Post collateral to activate swap
4. Collect fixed payments while monitoring position

### For Traders (Payers)

**Why Use TRS?**
- Gain asset exposure without custody
- Leverage positions with collateral
- Hedge existing positions
- Speculation on price movements

**Steps to Trade**
1. Identify desired asset and duration
2. Determine acceptable fixed rate
3. Create swap with sufficient collateral
4. Monitor mark-to-market and liquidation risk
5. Settle at maturity or close early

### Integration Examples

#### Creating a Swap

```clarity
;; Alice creates a BTC-based TRS
(contract-call? .sylvan create-swap
    'SP2RECEIVER... ;; Bob's address
    u1000000       ;; 1M STX notional
    "BTC"          ;; Bitcoin exposure
    u300           ;; 3% annual fixed rate (300 bps)
    u26280         ;; 6 months (~6 months in blocks)
    u1500000       ;; 1.5M STX collateral (150%)
)
```

#### Posting Receiver Collateral

```clarity
;; Bob activates the swap
(contract-call? .sylvan post-receiver-collateral
    u1            ;; swap-id
    u1500000      ;; 1.5M STX collateral
)
```

#### Mark-to-Market Update

```clarity
;; Anyone can trigger MTM update
(contract-call? .sylvan mark-to-market
    u1            ;; swap-id
)
```

#### Settlement at Maturity

```clarity
;; Either party can settle after maturity
(contract-call? .sylvan settle-swap
    u1            ;; swap-id
)
```

#### Liquidation

```clarity
;; Anyone can liquidate undercollateralized positions
(contract-call? .sylvan liquidate-swap
    u1            ;; swap-id
)
```

## Security Features

### Collateralization System
- **Minimum Ratio**: 150% of notional value
- **Liquidation Threshold**: 120% of exposure
- **Liquidation Incentive**: 5% bonus to liquidator
- **Dynamic Monitoring**: Real-time collateral ratio tracking

### Oracle Security
- **Multi-Oracle Support**: Reduces single point of failure
- **Staleness Detection**: Prevents manipulation via old prices
- **Authorization System**: Only whitelisted oracles can update
- **Price Validation**: Sanity checks on extreme price movements

### Access Controls
- **Role-Based Permissions**: Owner, oracle operators, users
- **Emergency Pause**: Circuit breaker for critical situations
- **Parameter Validation**: Comprehensive input checking
- **Reentrancy Protection**: Proper state updates before external calls

### Risk Management
- **Duration Limits**: Min/max swap periods prevent extreme scenarios
- **Notional Limits**: Per-asset exposure caps
- **Protocol Fees**: Sustainable revenue for maintenance
- **Liquidation Mechanism**: Automated risk reduction

## Economic Model

### Fee Structure
- **Protocol Fee**: 0.30% of notional on settlement
- **Liquidation Bonus**: 5% to incentivize timely liquidations
- **No Ongoing Fees**: Encourages longer-term positions

### Capital Efficiency
- **150% Collateral**: Balance of safety and leverage (~1.5x effective)
- **Bilateral Collateral**: Both parties post, reducing counterparty risk
- **Collateral Release**: Full return on successful settlement

### Yield Opportunities

**For Receivers** (estimating returns)
- Base fixed rate: 3-8% APR typical
- Duration premiums: Longer = higher rates
- Asset volatility premiums: Volatile assets = higher rates
- Competition dynamics: Market-driven rate discovery

**For Payers** (cost vs. benefit)
- Fixed cost known upfront
- Unlimited upside on asset appreciation
- Limited downside to collateral
- No custody or management fees

## Use Cases

### 1. Synthetic Asset Exposure
**Problem**: User wants BTC exposure but can't custody it
**Solution**: Create TRS on BTC, pay small fixed rate, gain price exposure

### 2. Yield Generation
**Problem**: Passive STX holder wants yield
**Solution**: Become TRS receiver, collect fixed payments on posted collateral

### 3. Hedging
**Problem**: Miner has natural long BTC exposure, wants to hedge
**Solution**: Act as TRS receiver to earn fixed while offsetting spot exposure

### 4. Leveraged Trading
**Problem**: Trader bullish on STX but has limited capital
**Solution**: Use TRS to gain leveraged exposure with 150% collateral vs. 100% spot

### 5. Basis Trading
**Problem**: Spot-derivatives spread opportunities
**Solution**: Long spot, short via TRS receiver position

### 6. Portfolio Diversification
**Problem**: All assets on one chain, want exposure to others
**Solution**: TRS enables synthetic multi-chain exposure

## Governance & Upgrades

### Protocol Parameters (Owner Controlled)
- Minimum/maximum swap durations
- Protocol fee rates
- Collateralization ratios
- Liquidation thresholds and bonuses
- Asset activation/deactivation

### Oracle Management
- Oracle authorization/revocation
- Price feed registration
- Staleness parameters
- Emergency oracle override

### Emergency Procedures
- Circuit breaker activation
- Asset suspension
- Fee adjustment for risk mitigation
- Graceful shutdown procedures

## Integration Guide

### For Developers

**Prerequisites**
```bash
# Clarity development environment
clarinet install

# Test framework
clarinet test
```

**Key Integration Points**
1. **Price Oracle**: Implement reliable price feeds
2. **Frontend**: Build UI for swap creation/management
3. **Monitoring**: Track positions and liquidation opportunities
4. **Analytics**: Display protocol metrics and user portfolios

**Testing Strategy**
- Unit tests for calculations
- Integration tests for full swap lifecycle
- Stress tests for liquidation scenarios
- Oracle failure simulations

### For Protocols

**Composability**
- TRS positions can be tokenized (future enhancement)
- Protocol-to-protocol integrations
- Batch operations for market makers
- Integration with lending protocols for collateral

## Risk Warnings

### For Users
⚠️ **Smart Contract Risk**: Code audits recommended, use at own risk
⚠️ **Liquidation Risk**: Monitor collateral ratios actively
⚠️ **Oracle Risk**: Price feed manipulation or failure possible
⚠️ **Counterparty Risk**: Mitigation via over-collateralization
⚠️ **Market Risk**: Asset volatility can cause rapid losses

### For Protocol
⚠️ **Systemic Risk**: Correlated liquidations in market crashes
⚠️ **Oracle Failure**: Backup oracle mechanisms needed
⚠️ **Liquidity Risk**: Settlement execution depends on collateral availability
⚠️ **Regulatory Risk**: Derivatives may face legal scrutiny

## Roadmap

### Phase 1: Core Protocol ✅
- Basic TRS functionality
- Oracle integration
- Collateral management
- Settlement and liquidation

### Phase 2: Enhanced Features 🚧
- Multiple asset support (STX, BTC, ETH, etc.)
- Early termination with mutual consent
- Partial position closing
- Position transfer mechanism

### Phase 3: Advanced Capabilities 🔮
- Tokenized TRS positions (ERC-721 style)
- Automated market making pools
- Cross-chain synthetic exposure
- Options on TRS positions
- Interest rate swaps variant

### Phase 4: Ecosystem Growth 🌱
- Integration with major DeFi protocols
- Professional market maker onboarding
- Institutional custody solutions
- Regulatory compliance framework

## Performance & Gas Optimization

### Optimized Operations
- Efficient data structures (maps over lists)
- Minimal storage reads/writes
- Batch update capabilities
- Optimized calculation methods

### Gas Estimates (approximate)
- Create Swap: ~5,000 gas
- Post Collateral: ~3,000 gas
- Mark-to-Market: ~2,500 gas
- Settlement: ~6,000 gas
- Liquidation: ~5,500 gas
