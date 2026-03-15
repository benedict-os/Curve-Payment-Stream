# Precision Payment Stream Protocol

A continuous on-chain payment distribution engine built in Clarity for the Stacks blockchain. The protocol releases funds to recipients over configurable block-based time intervals using selectable mathematical distribution curves, with micro-precision payout calculations, stream lifecycle management, and creator-controlled cancellation.

---

## Table of Contents

- [Overview](#overview)
- [Constants](#constants)
- [Error Codes](#error-codes)
- [Distribution Curves](#distribution-curves)
- [Data Structures](#data-structures)
- [Public Functions](#public-functions)
- [Read-Only Functions](#read-only-functions)
- [Private Functions](#private-functions)
- [Usage Guide](#usage-guide)
- [Security Considerations](#security-considerations)

---

## Overview

The Precision Payment Stream Protocol allows a stream creator to lock a total STX amount and release it gradually to a recipient over a defined block range. The release schedule follows one of four mathematical distribution curves: linear, exponential, logarithmic, or sigmoid. A micro-precision factor of 1,000,000 is applied internally during calculations to preserve accuracy in integer arithmetic.

---

## Constants

| Constant | Value | Description |
|---|---|---|
| `micro-precision-factor` | 1000000 | Scaling factor used in payout calculations |
| `time-unit-per-second` | 1 | Interval unit: second |
| `time-unit-per-minute` | 60 | Interval unit: minute |
| `time-unit-per-hour` | 3600 | Interval unit: hour |
| `time-unit-per-day` | 86400 | Interval unit: day |
| `distribution-curve-linear` | 1 | Linear release curve identifier |
| `distribution-curve-exponential` | 2 | Exponential release curve identifier |
| `distribution-curve-logarithmic` | 3 | Logarithmic release curve identifier |
| `distribution-curve-sigmoid` | 4 | Sigmoid release curve identifier |

---

## Error Codes

| Constant | Code | Description |
|---|---|---|
| `ERR-UNAUTHORIZED-ACCESS` | u100 | Caller is not authorized to perform this action |
| `ERR-STREAM-NOT-FOUND` | u101 | No stream exists for the given stream ID |
| `ERR-INSUFFICIENT-WITHDRAWABLE-BALANCE` | u102 | Requested withdrawal exceeds available unlocked balance |
| `ERR-INVALID-STREAM-PARAMETERS` | u103 | One or more stream creation parameters are invalid |
| `ERR-STREAM-ALREADY-EXISTS` | u104 | A stream with the generated ID already exists |
| `ERR-STREAM-ALREADY-ENDED` | u105 | The stream has already been cancelled or concluded |
| `ERR-INVALID-DISTRIBUTION-CURVE` | u106 | Provided curve type is not one of the four supported values |
| `ERR-INVALID-PAYMENT-RECIPIENT` | u107 | Recipient address is invalid or equals the caller/contract |
| `ERR-INVALID-TIME-INTERVAL-UNIT` | u108 | Interval unit is not one of the four accepted values |
| `ERR-INVALID-STREAM-IDENTIFIER` | u109 | The provided stream ID does not map to any stream |

---

## Distribution Curves

### Linear (type 1)
Releases funds at a constant rate per completed interval. The total payout grows proportionally with elapsed intervals. No curve shape parameter is required for this type.

### Exponential (type 2)
Applies compounding growth to the base payout using a caller-supplied growth factor. The payout accelerates over time, favouring recipients who wait longer before withdrawing. A non-zero curve shape parameter is required.

### Logarithmic (type 3)
Scales the base payout by a logarithmic multiplier derived from a caller-supplied dampening factor. Growth slows over time, front-loading a larger proportion of the total amount. A non-zero curve shape parameter is required.

### Sigmoid (type 4)
Compresses the payout using a sigmoid-style ratio based on a caller-supplied midpoint shift. Payouts are slow at first, accelerate through the midpoint, and then slow again. A non-zero curve shape parameter is required.

All curves are capped at the stream's `total-payment-amount` to prevent over-distribution.

---

## Data Structures

### active-payment-streams

The primary storage map, keyed by `{ stream-id: uint }`.

| Field | Type | Description |
|---|---|---|
| `stream-creator-address` | principal | Address that created and funded the stream |
| `stream-recipient-address` | principal | Address authorized to withdraw from the stream |
| `total-payment-amount` | uint | Total STX available in the stream |
| `payment-rate-per-interval` | uint | STX released per completed interval |
| `interval-duration-in-blocks` | uint | Duration of each interval in blocks |
| `stream-start-block` | uint | Block at which the stream began |
| `stream-end-block` | uint | Block at which the stream fully concludes |
| `selected-distribution-curve` | uint | Curve type identifier (1-4) |
| `curve-shape-parameter` | uint | Shape tuning parameter for the selected curve |
| `cumulative-withdrawn-amount` | uint | Total STX already withdrawn by the recipient |
| `is-stream-active` | bool | Whether the stream is still active |
| `stream-created-at-block` | uint | Block at which the stream record was written |

### next-stream-id

A data variable of type `uint` initialized to `u1`. Auto-incremented after each successful stream creation.

---

## Public Functions

### create-payment-stream

```clarity
(create-payment-stream
  (recipient-address principal)
  (total-stream-amount uint)
  (rate-per-payment-interval uint)
  (interval-time-unit uint)
  (total-stream-intervals uint)
  (curve-type uint)
  (curve-shape-param uint)
)
```

Creates a new payment stream from the caller to `recipient-address`.

**Parameters**

- `recipient-address` - The principal that will receive payments. Cannot be `tx-sender` or the contract itself.
- `total-stream-amount` - Total STX to be distributed. Must be greater than zero.
- `rate-per-payment-interval` - STX released per completed interval. Must be greater than zero.
- `interval-time-unit` - One of the four accepted interval constants (1, 60, 3600, 86400).
- `total-stream-intervals` - Number of intervals before the stream concludes. Must be greater than zero.
- `curve-type` - One of the four distribution curve identifiers (1-4).
- `curve-shape-param` - Shape parameter for the curve. Must be greater than zero for exponential, logarithmic, and sigmoid curves.

**Returns** `(ok uint)` containing the assigned stream ID on success, or the relevant error constant on failure.

---

### withdraw-from-payment-stream

```clarity
(withdraw-from-payment-stream (stream-id uint) (requested-withdrawal-amount uint))
```

Allows the stream recipient to withdraw a specified amount of unlocked STX from the stream. The caller must be the `stream-recipient-address` on record. The stream must be active, and the requested amount must not exceed the current net withdrawable balance.

**Returns** `(ok uint)` containing the withdrawn amount on success.

---

### cancel-payment-stream

```clarity
(cancel-payment-stream (stream-id uint))
```

Allows the stream creator to cancel an active stream. Sets `is-stream-active` to `false`, preventing any further withdrawals. The caller must be the `stream-creator-address` on record.

**Returns** `(ok true)` on success.

---

### force-terminate-stream-as-owner

```clarity
(force-terminate-stream-as-owner (stream-id uint))
```

Allows the contract owner (the principal that deployed the contract) to forcibly terminate any stream regardless of who created it. This is an administrative override function. The caller must be `stream-contract-owner`.

**Returns** `(ok true)` on success.

---

## Read-Only Functions

### get-available-withdrawal-amount

```clarity
(get-available-withdrawal-amount (stream-id uint))
```

Computes and returns the current net withdrawable balance for a given stream. If the current block is at or beyond the `stream-end-block`, the full `total-payment-amount` minus already-withdrawn amounts is returned. Otherwise the selected distribution curve is applied to calculate the unlocked portion.

**Returns** `(ok uint)` with the net withdrawable amount, or `ERR-STREAM-NOT-FOUND`.

---

### get-full-stream-details

```clarity
(get-full-stream-details (stream-id uint))
```

Returns a composite response including the full stream record, the current net withdrawable amount, a boolean indicating whether the stream has concluded, and the block height at which the query was made.

**Returns**

```clarity
(ok {
  stream-record: { ... },
  net-available-to-withdraw: uint,
  has-stream-concluded: bool,
  queried-at-block: uint
})
```

---

### get-rate-breakdown-across-intervals

```clarity
(get-rate-breakdown-across-intervals (stream-id uint))
```

Derives and returns the effective payment rate normalized to per-second, per-minute, per-hour, and per-day values, calculated from the stream's configured `payment-rate-per-interval` and `interval-duration-in-blocks`.

**Returns**

```clarity
(ok {
  effective-rate-per-second: uint,
  effective-rate-per-minute: uint,
  effective-rate-per-hour: uint,
  effective-rate-per-day: uint
})
```

---

### get-streams-by-recipient

```clarity
(get-streams-by-recipient)
```

Placeholder function. Currently returns `(ok u0)`. Intended for future implementation of recipient-indexed stream lookup.

---

## Private Functions

| Function | Description |
|---|---|
| `fetch-current-block-height` | Returns `stacks-block-height` |
| `compute-blocks-elapsed-since-stream-start` | Calculates blocks elapsed since stream start, floored at zero |
| `apply-micro-precision` | Multiplies a value by `micro-precision-factor` |
| `remove-micro-precision` | Divides a value by `micro-precision-factor` |
| `calculate-linear-payout` | Computes linear distribution payout |
| `calculate-exponential-payout` | Computes exponential distribution payout |
| `calculate-logarithmic-payout` | Computes logarithmic distribution payout |
| `calculate-sigmoid-payout` | Computes sigmoid distribution payout |
| `compute-curve-distributed-amount` | Dispatches to the correct curve function and caps output at the stream total |
| `is-valid-recipient-address` | Validates that the recipient is not the caller or the contract |
| `is-valid-time-interval-unit` | Validates the interval unit against the four accepted constants |
| `is-valid-curve-shape-parameter` | Validates that non-linear curves have a non-zero shape parameter |
| `does-stream-exist` | Returns true if a stream record exists for the given ID |

---