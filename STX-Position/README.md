# STX Collateral Vault Protocol

A decentralized lending protocol built on the Stacks blockchain that enables users to lock STX as collateral and mint debt positions with automated liquidation protection.

## Overview

The STX Collateral Vault Protocol is a DeFi lending system that allows users to create collateralized debt positions (CDPs) using STX tokens. The protocol maintains system stability through health ratio monitoring, accrued interest calculations, and automated liquidation mechanisms for undercollateralized positions.

## Key Features

- **Collateralized Debt Positions**: Lock STX tokens as collateral to mint debt
- **Health Ratio Monitoring**: Real-time position health tracking with configurable thresholds
- **Automated Liquidation**: Liquidation system with incentives for liquidators
- **Interest Accrual**: Automatic stability fee calculation based on time elapsed
- **Oracle Price Feeds**: Updatable STX price oracle for accurate collateral valuation
- **Emergency Controls**: Protocol pause mechanism and emergency withdrawal functions
- **Multi-Position Support**: Users can maintain up to 100 positions simultaneously

## Protocol Parameters

### Health Ratios
- **Minimum Health Ratio**: 150% (15000 basis points)
- **Critical Liquidation Threshold**: 130% (13000 basis points)

### Fees and Penalties
- **Liquidation Penalty**: 10% (1000 basis points)
- **Default Stability Fee**: 5% annual (500 basis points)
- **Maximum Stability Fee**: 50% annual (5000 basis points)

### System Constants
- **Basis Point Multiplier**: 10000
- **STX Price Decimals**: 100 (prices in cents)
- **Blocks Per Year**: 52560
- **Maximum Positions Per User**: 100

## Contract Architecture

### Data Structures

#### Debt Positions Map
Stores individual position data with the following structure:
- `locked-collateral-amount`: Amount of STX locked as collateral
- `outstanding-debt-balance`: Current debt owed by the position
- `position-creation-height`: Block height when position was created
- `last-update-block-height`: Last block height when position was updated
- `position-active-status`: Whether the position is currently active

#### User Position Registry
Maps each user's principal to a list of their position identifiers (max 100).

#### Liquidator Reward Balances
Tracks cumulative liquidation rewards earned by each liquidator.

### Protocol State Variables
- `current-stx-price-cents`: Current STX price in cents
- `oracle-last-update-height`: Block height of last oracle update
- `protocol-paused-status`: Emergency pause state
- `vault-total-collateral-locked`: Total STX locked across all positions
- `vault-total-debt-outstanding`: Total debt across all positions
- `annual-stability-fee-rate`: Current annual interest rate in basis points
- `next-position-identifier`: Counter for position IDs

## Core Functions

### Position Management

#### create-collateral-position
Creates a new collateralized debt position.

Parameters:
- `initial-collateral-deposit`: Amount of STX to lock as collateral
- `debt-to-mint`: Amount of debt to generate

Returns: Position identifier (uint)

Requirements:
- Protocol must not be paused
- Collateral and debt amounts must be greater than zero
- Initial health ratio must meet minimum threshold (150%)

#### deposit-additional-collateral
Adds more STX collateral to an existing position.

Parameters:
- `position-identifier`: ID of the position to update
- `collateral-amount`: Amount of STX to deposit

Returns: Success boolean

#### extract-collateral
Withdraws collateral from a position while maintaining minimum health ratio.

Parameters:
- `position-identifier`: ID of the position
- `withdrawal-amount`: Amount of STX to withdraw

Returns: Success boolean

Requirements:
- Remaining collateral must maintain minimum health ratio
- Position must have sufficient collateral

#### generate-additional-debt
Mints additional debt against existing collateral.

Parameters:
- `position-identifier`: ID of the position
- `debt-increase-amount`: Amount of additional debt to mint

Returns: Success boolean

Requirements:
- Health ratio after minting must meet minimum threshold

#### reduce-debt-balance
Repays a portion of the outstanding debt.

Parameters:
- `position-identifier`: ID of the position
- `repayment-amount`: Amount of debt to repay

Returns: Success boolean

Requirements:
- Repayment amount cannot exceed total debt (including accrued interest)

#### terminate-position
Closes a position and returns all collateral to the owner.

Parameters:
- `position-identifier`: ID of the position to close

Returns: Success boolean

Requirements:
- All debt (including accrued interest) must be fully repaid

### Liquidation System

#### execute-liquidation
Liquidates an undercollateralized position.

Parameters:
- `position-owner`: Principal address of the position owner
- `position-identifier`: ID of the position to liquidate

Returns: Object containing liquidation details

Requirements:
- Position health ratio must be below critical threshold (130%)
- Position must be active

Liquidation Process:
1. Calculates total debt including accrued interest
2. Computes liquidation penalty (10% of collateral)
3. Awards 50% of penalty to liquidator
4. Transfers remaining collateral to protocol
5. Marks position as inactive

### Read-Only Functions

#### retrieve-position-details
Fetches complete details of a specific position.

Parameters:
- `position-owner`: Principal address of position owner
- `position-identifier`: Position ID

Returns: Position data object or none

#### fetch-user-position-list
Returns list of all position IDs owned by a user.

Parameters:
- `position-owner`: Principal address

Returns: List of position identifiers

#### get-current-stx-price-feed
Returns the current STX price used by the oracle.

Returns: Price in cents (uint)

#### query-vault-statistics
Returns protocol-wide statistics.

Returns: Object containing:
- `total-collateral`: Total STX locked in protocol
- `total-debt`: Total outstanding debt
- `stx-price`: Current STX price
- `is-paused`: Protocol pause status

#### compute-health-ratio
Calculates health ratio for given collateral and debt amounts.

Parameters:
- `collateral-in-vault`: Amount of collateral
- `debt-balance`: Amount of debt

Returns: Health ratio in basis points

Formula: `(collateral_value_usd / debt_balance) * 10000`

#### verify-position-safety
Checks if a position meets minimum health ratio requirements.

Parameters:
- `position-owner`: Principal address
- `position-identifier`: Position ID

Returns: Boolean indicating if position is safe

#### check-liquidation-eligibility
Determines if a position can be liquidated.

Parameters:
- `position-owner`: Principal address
- `position-identifier`: Position ID

Returns: Boolean indicating liquidation eligibility

#### calculate-accrued-interest
Computes interest accrued over a given number of blocks.

Parameters:
- `principal-debt`: Base debt amount
- `blocks-elapsed`: Number of blocks since last update

Returns: Accrued interest amount

Formula: `(principal_debt * stability_fee * blocks_elapsed) / (10000 * blocks_per_year)`

#### query-liquidator-earnings
Returns total liquidation rewards earned by an address.

Parameters:
- `liquidator-address`: Principal address

Returns: Total rewards earned (uint)

### Administrative Functions

#### update-oracle-price
Updates the STX price feed.

Parameters:
- `updated-price-cents`: New price in cents

Returns: Success boolean

Authorization: Contract deployer only

#### adjust-stability-fee
Modifies the annual stability fee rate.

Parameters:
- `new-annual-rate`: New rate in basis points (max 5000)

Returns: Success boolean

Authorization: Contract deployer only

#### toggle-emergency-pause
Enables or disables the protocol emergency pause.

Returns: New pause status

Authorization: Contract deployer only

#### execute-emergency-withdrawal
Withdraws funds from the protocol during emergency pause.

Parameters:
- `recipient-address`: Destination address
- `withdrawal-amount`: Amount to withdraw

Returns: Transfer result

Authorization: Contract deployer only

Requirements:
- Protocol must be paused
- Recipient cannot be the contract itself
- Vault must have sufficient balance

## Error Codes

| Code | Error | Description |
|------|-------|-------------|
| u100 | ERR-UNAUTHORIZED-ACCESS | Caller lacks required permissions |
| u101 | ERR-COLLATERAL-BELOW-THRESHOLD | Insufficient collateral for operation |
| u102 | ERR-POSITION-DOES-NOT-EXIST | Position not found or inactive |
| u103 | ERR-DEBT-BALANCE-TOO-LOW | Repayment exceeds debt balance |
| u104 | ERR-POSITION-HEALTH-CRITICAL | Operation would violate health ratio |
| u105 | ERR-INVALID-INPUT-VALUE | Invalid parameter value |
| u106 | ERR-PROTOCOL-EMERGENCY-PAUSE | Protocol is paused |
| u107 | ERR-POSITION-ALREADY-ACTIVE | Position already exists |
| u108 | ERR-LIQUIDATION-CRITERIA-NOT-MET | Position not eligible for liquidation |
| u109 | ERR-AMOUNT-CANNOT-BE-ZERO | Zero amount not allowed |
| u110 | ERR-CALCULATION-OVERFLOW | Arithmetic overflow detected |
| u111 | ERR-PRICE-FEED-UNAVAILABLE | Oracle price unavailable |
| u112 | ERR-RECIPIENT-ADDRESS-INVALID | Invalid recipient address |
| u113 | ERR-VAULT-BALANCE-INSUFFICIENT | Insufficient vault balance |