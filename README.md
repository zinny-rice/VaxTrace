# VaxTrace

VaxTrace is a Clarity smart contract deployed on the Stacks blockchain that tokenizes individual vaccine units and enforces cold chain integrity through decentralized oracle consensus. Each vaccine dose is represented as an on-chain token with a full provenance record, from manufacture through administration, providing a verifiable pharmaceutical supply primitive for public health infrastructure.

---

## Features

- **Vaccine unit tokenization** — Each dose in a batch is minted as an individual on-chain token with a unique unit ID, batch reference, and lifecycle status.
- **Batch management** — Manufacturers register batches with metadata including lot number, expiry block, cold chain type (standard or ultra-cold), and an IPFS certificate reference.
- **Dual cold chain support** — Standard cold chain (2°C to 8°C) and ultra-cold chain (-80°C to -60°C) are both enforced at the protocol level.
- **Decentralized oracle consensus** — Registered oracles submit temperature readings per shipment round. A configurable minimum consensus threshold (default: 3 oracles) must be reached before a reading is finalized.
- **Automatic breach propagation** — When a shipment is completed with a confirmed cold chain breach, all units in the associated batch are automatically quarantined on-chain.
- **Full unit lifecycle** — Units progress through defined statuses: Manufactured → In Transit → At Facility → Administered (or Quarantined → Destroyed).
- **Provenance query** — A single read-only call returns the complete lineage of any unit, combining batch metadata and unit state.
- **Role-based access control** — The contract owner manages manufacturers, oracles, and facilities. Only registered custodians may transfer units; only registered facilities may administer doses.

---

## Contract Architecture

### Roles

| Role | Description |
|---|---|
| Contract Owner | Deploys the contract and manages all registries |
| Manufacturer | Creates batches and mints unit tokens |
| Oracle | Submits temperature readings for shipments in transit |
| Facility | Receives units, administers doses, quarantines or destroys units |

### Unit Status Codes

| Code | Constant | Meaning |
|---|---|---|
| 1 | STATUS-MANUFACTURED | Freshly minted, held by manufacturer |
| 2 | STATUS-IN-TRANSIT | Transferred to a new custodian, not yet received |
| 3 | STATUS-AT-FACILITY | Received and confirmed at a registered facility |
| 4 | STATUS-ADMINISTERED | Dose given; terminal state |
| 5 | STATUS-QUARANTINED | Cold chain breach or manual quarantine |
| 6 | STATUS-DESTROYED | Formally destroyed from quarantine; terminal state |

### Temperature Encoding

Temperatures are stored as integers in units of 0.1°C to avoid floating-point representation.

| Chain Type | Min | Max | Encoded Min | Encoded Max |
|---|---|---|---|---|
| Standard | 2.0°C | 8.0°C | 20 | 80 |
| Ultra-cold | -80.0°C | -60.0°C | -800 | -600 |

---

## Contract Functions

### Admin — Manufacturer Management

#### `register-manufacturer`
```
(register-manufacturer addr name country license)
```
Registers a new manufacturer. Only the contract owner may call this.

| Parameter | Type | Description |
|---|---|---|
| addr | principal | Stacks address of the manufacturer |
| name | string-ascii 64 | Organization name |
| country | string-ascii 32 | Country of registration |
| license | string-ascii 32 | Regulatory license identifier |

Returns `(ok addr)` on success.

---

#### `deactivate-manufacturer`
```
(deactivate-manufacturer addr)
```
Marks a manufacturer as inactive. Only the contract owner may call this. Returns `(ok true)`.

---

### Admin — Oracle Management

#### `register-oracle`
```
(register-oracle addr name endpoint)
```
Registers a trusted temperature oracle. Only the contract owner may call this.

| Parameter | Type | Description |
|---|---|---|
| addr | principal | Stacks address of the oracle |
| name | string-ascii 64 | Oracle operator name |
| endpoint | string-ascii 128 | Off-chain data endpoint reference |

Returns `(ok addr)` on success.

---

#### `deactivate-oracle`
```
(deactivate-oracle addr)
```
Deactivates an oracle and decrements the global oracle count. Only the contract owner may call this. Returns `(ok true)`.

---

### Admin — Facility Management

#### `register-facility`
```
(register-facility addr name facility-type location)
```
Registers a distribution or administration facility. Only the contract owner may call this.

| Parameter | Type | Description |
|---|---|---|
| addr | principal | Stacks address of the facility |
| name | string-ascii 64 | Facility name |
| facility-type | string-ascii 32 | One of: distributor, hospital, clinic, warehouse |
| location | string-ascii 128 | Physical location description |

Returns `(ok addr)` on success.

---

#### `deactivate-facility`
```
(deactivate-facility addr)
```
Deactivates a facility. Only the contract owner may call this. Returns `(ok true)`.

---

### Manufacturer — Batch Creation

#### `create-batch`
```
(create-batch vaccine-name lot-number dose-count expiry-block ultra-cold ipfs-cid)
```
Creates a vaccine batch and mints one on-chain unit token per dose. The caller must be a registered manufacturer. Maximum 200 units per batch.

| Parameter | Type | Description |
|---|---|---|
| vaccine-name | string-ascii 64 | Name of the vaccine product |
| lot-number | string-ascii 32 | Manufacturer lot identifier |
| dose-count | uint | Number of individual dose units to mint (1–200) |
| expiry-block | uint | Stacks block height at which the batch expires |
| ultra-cold | bool | true if ultra-cold chain (-80°C to -60°C) is required |
| ipfs-cid | string-ascii 64 | IPFS CID of the off-chain batch certificate |

Returns `(ok batch-id)` on success.

---

### Shipment — Transit Management

#### `initiate-shipment`
```
(initiate-shipment batch-id unit-count to-location)
```
Opens a shipment record for units being transferred. The caller and destination must both be registered custodians (manufacturer or facility). The batch must not be expired.

| Parameter | Type | Description |
|---|---|---|
| batch-id | uint | Batch being shipped |
| unit-count | uint | Number of units included in this shipment |
| to-location | principal | Receiving custodian address |

Returns `(ok shipment-id)` on success.

---

#### `complete-shipment`
```
(complete-shipment shipment-id)
```
Called by the receiving facility to close a shipment. If the cold chain was breached during transit, all units in the batch are automatically quarantined. Only the `to-location` principal of the shipment may call this.

Returns `(ok { shipment-id, status })` where status is `"delivered"` or `"breached"`.

---

### Oracles — Temperature Reporting

#### `submit-temperature-reading`
```
(submit-temperature-reading shipment-id temperature)
```
Submits a temperature reading for an in-transit shipment. Each oracle may vote once per consensus round. A breach is flagged if the reading falls outside the batch's required cold chain range.

| Parameter | Type | Description |
|---|---|---|
| shipment-id | uint | Target shipment |
| temperature | int | Temperature in 0.1°C units (e.g., 25 = 2.5°C) |

Returns `(ok { shipment-id, round, is-breach })` on success.

---

#### `finalize-temperature-round`
```
(finalize-temperature-round shipment-id round)
```
Finalizes a consensus round once the minimum number of oracle votes (`MIN-ORACLE-CONSENSUS`, default 3) has been reached. Computes the average temperature, determines whether a breach consensus was reached, updates the shipment's cold chain status, and stores the finalized reading. Anyone may call this once the threshold is met.

| Parameter | Type | Description |
|---|---|---|
| shipment-id | uint | Target shipment |
| round | uint | Consensus round index (equals the shipment's reading-count at submission time) |

Returns `(ok { avg-temp, breach, round })` on success.

---

### Unit Custody

#### `transfer-unit`
```
(transfer-unit unit-id to-location)
```
Transfers ownership and location of a single unit to another authorized custodian. The unit must not be administered, destroyed, or cold-chain-breached, and the batch must not be expired. The caller must be the current owner.

| Parameter | Type | Description |
|---|---|---|
| unit-id | uint | Unit to transfer |
| to-location | principal | Destination custodian address |

Returns `(ok unit-id)` on success.

---

#### `receive-unit`
```
(receive-unit unit-id)
```
Called by a registered facility that has taken custody of a unit in transit. Advances the unit status from `STATUS-IN-TRANSIT` to `STATUS-AT-FACILITY`. The caller must be the current owner of the unit.

Returns `(ok unit-id)` on success.

---

### Administration

#### `administer-unit`
```
(administer-unit unit-id patient-ref)
```
Records that a dose has been administered. The unit must be at a facility, cold-chain-intact, not expired, and not quarantined. The patient reference is stored as an anonymized hash string. This is a terminal status transition.

| Parameter | Type | Description |
|---|---|---|
| unit-id | uint | Unit being administered |
| patient-ref | string-ascii 64 | Anonymized patient reference or hash |

Returns `(ok unit-id)` on success.

---

### Quarantine and Destruction

#### `quarantine-unit`
```
(quarantine-unit unit-id)
```
Manually quarantines a unit. The caller must be the current owner and a registered custodian. Cannot quarantine an already-administered unit.

Returns `(ok unit-id)` on success.

---

#### `destroy-unit`
```
(destroy-unit unit-id)
```
Formally destroys a quarantined unit. The unit must be in `STATUS-QUARANTINED`. The caller must be the current owner. This is a terminal status transition.

Returns `(ok unit-id)` on success.

---

### Read-Only Queries

| Function | Parameters | Returns |
|---|---|---|
| `get-batch` | batch-id | Full batch record or none |
| `get-unit` | unit-id | Full unit record or none |
| `get-shipment` | shipment-id | Full shipment record or none |
| `get-temperature-reading` | shipment-id, reading-index | Temperature reading record or none |
| `get-oracle-consensus` | shipment-id, round | Consensus record for a round or none |
| `get-manufacturer` | addr | Manufacturer record or none |
| `get-oracle` | addr | Oracle record or none |
| `get-facility` | addr | Facility record or none |
| `get-batch-unit-count` | batch-id | Number of minted units in batch |
| `get-batch-unit-at-index` | batch-id, offset | Unit ID at a given batch index or none |
| `get-total-oracle-count` | — | Number of active oracles |
| `get-next-ids` | — | Next batch, unit, and shipment IDs |
| `is-batch-expired` | batch-id | true if current block height >= expiry-block |
| `is-unit-safe-to-administer` | unit-id | true if cold-chain-ok, at facility, and batch not expired |
| `get-unit-provenance` | unit-id | Combined unit and batch record for full lineage |

---

## Error Codes

| Code | Constant | Meaning |
|---|---|---|
| u100 | ERR-NOT-AUTHORIZED | Caller lacks the required role or ownership |
| u101 | ERR-NOT-FOUND | Referenced record does not exist |
| u102 | ERR-ALREADY-EXISTS | Duplicate registration or double oracle vote |
| u103 | ERR-INVALID-PARAMS | Parameter validation failed |
| u104 | ERR-BATCH-EXPIRED | Batch expiry block has been reached |
| u105 | ERR-COLD-CHAIN-BREACH | Unit has a recorded cold chain breach |
| u106 | ERR-ALREADY-ADMINISTERED | Unit has already been administered |
| u107 | ERR-NOT-ORACLE | Caller is not a registered active oracle |
| u108 | ERR-ORACLE-ALREADY-EXISTS | Oracle address already registered |
| u109 | ERR-TRANSFER-FAILED | Transfer operation failed |
| u110 | ERR-QUARANTINED | Unit is quarantined |
| u111 | ERR-INSUFFICIENT-CONSENSUS | Not enough oracle votes to finalize a round |
| u112 | ERR-INVALID-TEMP | Temperature value out of acceptable range |

---

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) v2.x or later
- [Node.js](https://nodejs.org/) 18+ (optional, for off-chain tooling)
- A Stacks wallet for deployment (mainnet or testnet)

### Install Clarinet

**macOS (Homebrew)**
```bash
brew install clarinet
```

**Linux / Windows (via installer script)**
```bash
curl -L https://github.com/hirosystems/clarinet/releases/latest/download/clarinet-linux-x64.tar.gz | tar -xz
sudo mv clarinet /usr/local/bin
```

Verify the installation:
```bash
clarinet --version
```

### Clone and Initialize

```bash
git clone https://github.com/your-org/vaxtrace.git
cd vaxtrace
```

If starting from scratch, initialize a new Clarinet project and place the contract file:

```bash
clarinet new vaxtrace
cd vaxtrace
```

Copy `vaxtrace.clar` into the `contracts/` directory, then register it in `Clarinet.toml`:

```toml
[contracts.vaxtrace]
path = "contracts/vaxtrace.clar"
clarity_version = 3
epoch = "3.0"
```

### Check and Test

```bash
clarinet check
clarinet test
```

---

## Deployment

### Local Development (Devnet)

Start a local Stacks devnet:

```bash
clarinet devnet start
```

Open the Clarinet console to interact with the contract:

```bash
clarinet console
```

Deploy and call functions interactively:

```clarity
(contract-call? .vaxtrace register-manufacturer
  'ST1PQHQKV0RJXZFY1DGX8MNSNYVE3VGZJSRTPGZGM
  "Acme Pharma"
  "US"
  "LIC-2026-001")
```

### Testnet Deployment

1. Configure your testnet account in `settings/Testnet.toml` with a funded Stacks address.

2. Deploy using the Stacks CLI or Clarinet:

```bash
clarinet deployments generate --testnet
clarinet deployments apply --testnet
```

3. Alternatively, deploy via the [Hiro Platform](https://platform.hiro.so) by uploading the contract source.

4. Verify deployment on the [Stacks Testnet Explorer](https://explorer.hiro.so/?chain=testnet).

### Mainnet Deployment

1. Ensure the deploying wallet holds sufficient STX to cover transaction fees.

2. Generate and review the deployment plan:

```bash
clarinet deployments generate --mainnet
```

3. Apply the deployment:

```bash
clarinet deployments apply --mainnet
```

4. After deployment, the `tx-sender` of the deploy transaction becomes `CONTRACT-OWNER` and must perform all initial registry setup (manufacturers, oracles, facilities) before any batches can be created.

---

## Configuration Constants

These constants are defined at the top of the contract and must be changed before deployment if different thresholds are required. They cannot be updated after deployment.

| Constant | Default Value | Description |
|---|---|---|
| COLD-CHAIN-MIN-TEMP | 20 (2.0°C) | Lower bound of standard cold chain |
| COLD-CHAIN-MAX-TEMP | 80 (8.0°C) | Upper bound of standard cold chain |
| ULTRA-COLD-MIN-TEMP | -800 (-80.0°C) | Lower bound of ultra-cold chain |
| ULTRA-COLD-MAX-TEMP | -600 (-60.0°C) | Upper bound of ultra-cold chain |
| MIN-ORACLE-CONSENSUS | 3 | Minimum oracle votes required to finalize a round |
| MAX-READINGS-PER-SHIPMENT | 100 | Maximum finalized temperature readings per shipment |
| MAX-BATCH-UNITS | 200 | Maximum dose units mintable in a single batch |

---

## License

MIT