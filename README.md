# 🔗 Chainlink Oracle Integration for Stacks

A comprehensive smart contract demonstrating off-chain data feeds integration with oracle services on the Stacks blockchain.

## 📋 Overview

This project showcases how to integrate external data feeds (like Chainlink oracles) into Stacks smart contracts. It provides a complete oracle management system with price feeds, alerts, and subscription services.

## ✨ Features

- 🏛️ **Oracle Management**: Authorize and manage multiple oracle providers
- 📊 **Price Feeds**: Create and update real-time price data feeds
- 🚨 **Price Alerts**: Set custom price alerts with notifications
- 💰 **Fee Management**: Built-in fee system for oracle services
- 🔒 **Access Control**: Role-based permissions for oracles and users
- ⏰ **Data Freshness**: Check data age and validity
- 📈 **Price Analytics**: Calculate price changes and percentages

## 🚀 Quick Start

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) installed
- Basic understanding of Clarity smart contracts

### Installation

```bash
git clone <your-repo>
cd chainlink-oracle-integration
clarinet check
```

### Testing

```bash
clarinet test
```

## 📖 Usage Guide

### 🔧 For Contract Owners

#### Initialize an Oracle
```clarity
(contract-call? .chainlink-oracle-integration initialize-oracle 'SP1234...ORACLE)
```

#### Set Oracle Fee
```clarity
(contract-call? .chainlink-oracle-integration set-oracle-fee u2000000) ;; 2 STX
```

#### Withdraw Collected Fees
```clarity
(contract-call? .chainlink-oracle-integration withdraw-fees u10000000)
```

### 🏛️ For Oracle Providers

#### Create a Price Feed
```clarity
(contract-call? .chainlink-oracle-integration create-price-feed "BTC-USD" u8)
```

#### Update Price Data
```clarity
(contract-call? .chainlink-oracle-integration update-price-feed "BTC-USD" u4500000000000)
```

#### Deactivate a Feed
```clarity
(contract-call? .chainlink-oracle-integration deactivate-feed "BTC-USD")
```

### 👥 For Users

#### Create Price Alert
```clarity
(contract-call? .chainlink-oracle-integration create-price-alert "BTC-USD" u5000000000000 true)
```

#### Cancel Price Alert
```clarity
(contract-call? .chainlink-oracle-integration cancel-price-alert "BTC-USD")
```

#### Get Latest Price
```clarity
(contract-call? .chainlink-oracle-integration get-latest-price "BTC-USD")
```

#### Check Data Freshness
```clarity
(contract-call? .chainlink-oracle-integration is-price-fresh "BTC-USD" u10) ;; 10 blocks
```

## 📊 Data Structures

### Oracle Feeds
```clarity
{
  price: uint,           ;; Current price
  decimals: uint,        ;; Decimal places
  updated-at: uint,      ;; Block height of last update
  oracle-address: principal, ;; Oracle provider
  is-active: bool        ;; Feed status
}
```

### Price Alerts
```clarity
{
  target-price: uint,    ;; Alert trigger price
  is-above: bool,        ;; Alert direction
  is-triggered: bool,    ;; Alert status
  created-at: uint       ;; Creation block height
}
```

## 🔍 Read-Only Functions

| Function | Description |
|----------|-------------|
| `get-price-feed` | Get complete feed information |
| `get-latest-price` | Get current price only |
| `is-price-fresh` | Check if data is within age limit |
| `get-price-with-freshness` | Get price with freshness validation |
| `is-oracle-authorized` | Check oracle authorization status |
| `get-user-alert` | Get user's price alert |
| `get-user-subscription` | Get user's subscription info |
| `calculate-price-change` | Calculate price change percentage |

## ⚠️ Error Codes

| Code | Constant | Description |
|------|----------|-------------|
| u100 | `ERR_UNAUTHORIZED` | Caller not authorized |
| u101 | `ERR_INVALID_PRICE` | Invalid price value |
| u102 | `ERR_ORACLE_NOT_FOUND` | Oracle or feed not found |
| u103 | `ERR_STALE_DATA` | Data too old |
| u104 | `ERR_INSUFFICIENT_FUNDS` | Not enough STX for fees |
| u105 | `ERR_INVALID_THRESHOLD` | Invalid threshold value |

## 🏗️ Architecture

```
┌─────────────────┐    ┌─────────────────┐    ┌─────────────────┐
│   Oracle APIs   │    │  Price Feeds    │    │     Users       │
│   (Off-chain)   │───▶│   (On-chain)    │◀───│  (Consumers)    │
└─────────────────┘    └─────────────────┘    └─────────────────┘
                              │
                              ▼
                       ┌─────────────────┐
                       │  Alert System   │
                       │   & Analytics   │
                       └─────────────────┘
```

## 🧪 Testing Scenarios

1. **Oracle Authorization**: Test oracle registration and removal
2. **Price Feed Management**: Create, update, and deactivate feeds
3. **Alert System**: Set up and trigger price alerts
4. **Fee Collection**: Test fee payments and withdrawals
5. **Data Freshness**: Validate timestamp-based data validation
6. **Access Control**: Verify permission-based operations

## 🤝 Contributing

1. Fork the repository
2. Create a feature branch
3. Add tests for new functionality
4. Ensure all tests pass
5. Submit a pull request

## 📄 License

MIT License - see LICENSE file for details

## 🔗 Resources

- [Stacks Documentation](https://docs.stacks.co/)
- [Clarity Language Reference](https://docs.stacks.co/clarity/)
- [Clarinet Documentation](https://github.com/hirosystems/clarinet)
- [Chainlink Documentation](https://docs.chain.link/)

---

**Built with ❤️ for the Stacks ecosystem**
```

## Git Commit Message

```
feat: implement chainlink oracle integration with price feeds and alerts system
```

## GitHub Pull Request Title

```
🔗 Add Chainlink Oracle Integration with Price Feeds & Alert System
```

## GitHub Pull Request Description

```markdown:pr-description.md
## 🔗 Chainlink Oracle Integration Implementation

### 📋 Summary
This PR introduces a comprehensive oracle integration system for Stacks, demonstrating how to work with off-chain data feeds similar to Chainlink oracles.

### ✨ Features Added
- **Oracle Management System**: Authorization and management of multiple oracle providers
- **Price Feed Infrastructure**: Create, update, and manage real-time price data feeds
- **Alert & Notification System**: User-configurable price alerts with trigger mechanisms  
- **Fee Management**: Built-in subscription and fee collection system
- **Data Validation**: Freshness checks and data integrity validation
- **Access Control**: Role-based permissions for different user types
- **Analytics Functions**: Price change calculations and trend analysis

### 🏗️ Technical Implementation
- **Smart Contract**: Complete Clarity contract with 15+ public functions
- **Data Structures**: Optimized maps for feeds, alerts, and user subscriptions
- **Error Handling**: Comprehensive error codes and validation
- **Read-Only Functions**: 8 query functions for data access
- **Security**: Multi-level authorization and input validation

### 🧪 Contract Capabilities
- Oracle provider registration and management
- Real-time price feed updates with timestamp tracking
- User subscription system with STX fee payments
- Automated alert triggering (framework ready)
- Data freshness validation with configurable age limits
- Price change analytics and percentage calculations

### 📚 Educational Value
Perfect for developers learning:
- Off-chain data integration patterns
- Oracle design principles
- Fee collection mechanisms
- Event-driven alert systems
- Data validation strategies

### 🔍 Files Changed
- `contracts/chainlink-oracle-integration.clar` - Main contract implementation
- `README.md` - Comprehensive documentation with usage examples

### ✅ Ready for
- Integration with external oracle providers
- Extension with additional data feed types
- Integration into DeFi applications
- Educational workshops and tutorials

This implementation provides a solid foundation for any Stacks application requiring external data feeds and demonstrates best practices for oracle integration.

