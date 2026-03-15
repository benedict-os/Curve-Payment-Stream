;; Precision Payment Stream Protocol
;; A continuous on-chain payment distribution engine that releases funds to recipients
;; over configurable block-based time intervals using selectable mathematical distribution
;; curves - linear, exponential, logarithmic, and sigmoid - with micro-precision payout
;; calculations, stream lifecycle management, and creator-controlled cancellation.

(define-constant stream-contract-owner tx-sender)
(define-constant ERR-UNAUTHORIZED-ACCESS (err u100))
(define-constant ERR-STREAM-NOT-FOUND (err u101))
(define-constant ERR-INSUFFICIENT-WITHDRAWABLE-BALANCE (err u102))
(define-constant ERR-INVALID-STREAM-PARAMETERS (err u103))
(define-constant ERR-STREAM-ALREADY-EXISTS (err u104))
(define-constant ERR-STREAM-ALREADY-ENDED (err u105))
(define-constant ERR-INVALID-DISTRIBUTION-CURVE (err u106))
(define-constant ERR-INVALID-PAYMENT-RECIPIENT (err u107))
(define-constant ERR-INVALID-TIME-INTERVAL-UNIT (err u108))
(define-constant ERR-INVALID-STREAM-IDENTIFIER (err u109))

(define-constant micro-precision-factor u1000000)
(define-constant time-unit-per-second u1)
(define-constant time-unit-per-minute u60)
(define-constant time-unit-per-hour u3600)
(define-constant time-unit-per-day u86400)
(define-constant distribution-curve-linear u1)
(define-constant distribution-curve-exponential u2)
(define-constant distribution-curve-logarithmic u3)
(define-constant distribution-curve-sigmoid u4)

(define-map active-payment-streams
  { stream-id: uint }
  {
    stream-creator-address: principal,
    stream-recipient-address: principal,
    total-payment-amount: uint,
    payment-rate-per-interval: uint,
    interval-duration-in-blocks: uint,
    stream-start-block: uint,
    stream-end-block: uint,
    selected-distribution-curve: uint,
    curve-shape-parameter: uint,
    cumulative-withdrawn-amount: uint,
    is-stream-active: bool,
    stream-created-at-block: uint
  }
)

(define-data-var next-stream-id uint u1)

(define-private (fetch-current-block-height)
  stacks-block-height
)

(define-private (compute-blocks-elapsed-since-stream-start (stream-start-block uint))
  (let ((current-block (fetch-current-block-height)))
    (if (> current-block stream-start-block)
      (- current-block stream-start-block)
      u0
    )
  )
)

(define-private (apply-micro-precision (raw-amount uint))
  (* raw-amount micro-precision-factor)
)

(define-private (remove-micro-precision (precise-amount uint))
  (/ precise-amount micro-precision-factor)
)

(define-private (calculate-linear-payout (elapsed-intervals uint) (interval-rate uint))
  (* elapsed-intervals interval-rate)
)

(define-private (calculate-exponential-payout (elapsed-intervals uint) (interval-rate uint) (growth-factor uint))
  (let (
    (base-payout (* elapsed-intervals interval-rate))
    (compounded-growth (pow growth-factor elapsed-intervals))
  )
    (/ (* base-payout compounded-growth) (pow growth-factor u10))
  )
)

(define-private (calculate-logarithmic-payout (elapsed-intervals uint) (interval-rate uint) (log-dampening-factor uint))
  (let (
    (base-payout (* elapsed-intervals interval-rate))
    (log-scale-multiplier (+ u1 (/ elapsed-intervals log-dampening-factor)))
  )
    (* base-payout log-scale-multiplier)
  )
)

(define-private (calculate-sigmoid-payout (elapsed-intervals uint) (interval-rate uint) (sigmoid-midpoint-shift uint))
  (let (
    (base-payout (* elapsed-intervals interval-rate))
    (sigmoid-compression-ratio (/ elapsed-intervals (+ elapsed-intervals sigmoid-midpoint-shift)))
  )
    (* base-payout sigmoid-compression-ratio)
  )
)

(define-private (compute-curve-distributed-amount
  (elapsed-time uint)
  (interval-duration uint)
  (rate-per-interval uint)
  (curve-type uint)
  (curve-parameter uint)
  (stream-total-cap uint)
)
  (let (
    (completed-intervals (/ elapsed-time interval-duration))
    (precision-adjusted-rate (apply-micro-precision rate-per-interval))
    (raw-curve-payout
      (if (is-eq curve-type distribution-curve-linear)
        (calculate-linear-payout completed-intervals precision-adjusted-rate)
        (if (is-eq curve-type distribution-curve-exponential)
          (calculate-exponential-payout completed-intervals precision-adjusted-rate curve-parameter)
          (if (is-eq curve-type distribution-curve-logarithmic)
            (calculate-logarithmic-payout completed-intervals precision-adjusted-rate curve-parameter)
            (if (is-eq curve-type distribution-curve-sigmoid)
              (calculate-sigmoid-payout completed-intervals precision-adjusted-rate curve-parameter)
              u0
            )
          )
        )
      )
    )
    (normalized-payout (remove-micro-precision raw-curve-payout))
  )
    (if (> normalized-payout stream-total-cap)
      stream-total-cap
      normalized-payout
    )
  )
)

(define-private (is-valid-recipient-address (recipient principal))
  (and (not (is-eq recipient tx-sender))
       (not (is-eq recipient (as-contract tx-sender))))
)

(define-private (is-valid-time-interval-unit (interval uint))
  (or (is-eq interval time-unit-per-second)
      (is-eq interval time-unit-per-minute)
      (is-eq interval time-unit-per-hour)
      (is-eq interval time-unit-per-day))
)

(define-private (is-valid-curve-shape-parameter (curve-type uint) (parameter uint))
  (if (is-eq curve-type distribution-curve-linear)
    true
    (> parameter u0))
)

(define-private (does-stream-exist (stream-id uint))
  (is-some (map-get? active-payment-streams { stream-id: stream-id }))
)

(define-public (create-payment-stream
  (recipient-address principal)
  (total-stream-amount uint)
  (rate-per-payment-interval uint)
  (interval-time-unit uint)
  (total-stream-intervals uint)
  (curve-type uint)
  (curve-shape-param uint)
)
  (let (
    (assigned-stream-id (var-get next-stream-id))
    (current-block (fetch-current-block-height))
    (calculated-stream-end-block (+ current-block (* total-stream-intervals interval-time-unit)))
  )
    (asserts! (is-valid-recipient-address recipient-address) ERR-INVALID-PAYMENT-RECIPIENT)
    (asserts! (is-valid-time-interval-unit interval-time-unit) ERR-INVALID-TIME-INTERVAL-UNIT)
    (asserts! (> total-stream-amount u0) ERR-INVALID-STREAM-PARAMETERS)
    (asserts! (> rate-per-payment-interval u0) ERR-INVALID-STREAM-PARAMETERS)
    (asserts! (> total-stream-intervals u0) ERR-INVALID-STREAM-PARAMETERS)
    (asserts! (or (is-eq curve-type distribution-curve-linear)
                  (is-eq curve-type distribution-curve-exponential)
                  (is-eq curve-type distribution-curve-logarithmic)
                  (is-eq curve-type distribution-curve-sigmoid)) ERR-INVALID-DISTRIBUTION-CURVE)
    (asserts! (is-valid-curve-shape-parameter curve-type curve-shape-param) ERR-INVALID-STREAM-PARAMETERS)
    (asserts! (is-none (map-get? active-payment-streams { stream-id: assigned-stream-id })) ERR-STREAM-ALREADY-EXISTS)
    (map-set active-payment-streams
      { stream-id: assigned-stream-id }
      {
        stream-creator-address: tx-sender,
        stream-recipient-address: recipient-address,
        total-payment-amount: total-stream-amount,
        payment-rate-per-interval: rate-per-payment-interval,
        interval-duration-in-blocks: interval-time-unit,
        stream-start-block: current-block,
        stream-end-block: calculated-stream-end-block,
        selected-distribution-curve: curve-type,
        curve-shape-parameter: curve-shape-param,
        cumulative-withdrawn-amount: u0,
        is-stream-active: true,
        stream-created-at-block: current-block
      }
    )
    (var-set next-stream-id (+ assigned-stream-id u1))
    (ok assigned-stream-id)
  )
)

(define-read-only (get-available-withdrawal-amount (stream-id uint))
  (match (map-get? active-payment-streams { stream-id: stream-id })
    stream-record
    (let (
      (current-block (fetch-current-block-height))
      (blocks-elapsed-since-start (compute-blocks-elapsed-since-stream-start (get stream-start-block stream-record)))
      (total-unlocked-amount
        (if (>= current-block (get stream-end-block stream-record))
          (get total-payment-amount stream-record)
          (compute-curve-distributed-amount
            blocks-elapsed-since-start
            (get interval-duration-in-blocks stream-record)
            (get payment-rate-per-interval stream-record)
            (get selected-distribution-curve stream-record)
            (get curve-shape-parameter stream-record)
            (get total-payment-amount stream-record)
          )
        )
      )
      (net-withdrawable-amount (- total-unlocked-amount (get cumulative-withdrawn-amount stream-record)))
    )
      (ok net-withdrawable-amount)
    )
    ERR-STREAM-NOT-FOUND
  )
)

(define-public (withdraw-from-payment-stream (stream-id uint) (requested-withdrawal-amount uint))
  (let (
    (validated-stream-id stream-id)
  )
    (asserts! (does-stream-exist validated-stream-id) ERR-INVALID-STREAM-IDENTIFIER)
    (match (map-get? active-payment-streams { stream-id: validated-stream-id })
      stream-record
      (let (
        (available-amount-result (get-available-withdrawal-amount validated-stream-id))
      )
        (match available-amount-result
          net-available-amount
          (begin
            (asserts! (is-eq tx-sender (get stream-recipient-address stream-record)) ERR-UNAUTHORIZED-ACCESS)
            (asserts! (get is-stream-active stream-record) ERR-STREAM-ALREADY-ENDED)
            (asserts! (<= requested-withdrawal-amount net-available-amount) ERR-INSUFFICIENT-WITHDRAWABLE-BALANCE)
            (map-set active-payment-streams
              { stream-id: validated-stream-id }
              (merge stream-record { cumulative-withdrawn-amount: (+ (get cumulative-withdrawn-amount stream-record) requested-withdrawal-amount) })
            )
            (try! (stx-transfer? requested-withdrawal-amount (get stream-creator-address stream-record) tx-sender))
            (ok requested-withdrawal-amount)
          )
          transfer-error (err transfer-error)
        )
      )
      ERR-STREAM-NOT-FOUND
    )
  )
)

(define-read-only (get-full-stream-details (stream-id uint))
  (match (map-get? active-payment-streams { stream-id: stream-id })
    stream-record
    (let (
      (available-amount-result (get-available-withdrawal-amount stream-id))
      (current-block (fetch-current-block-height))
      (stream-has-concluded (>= current-block (get stream-end-block stream-record)))
    )
      (match available-amount-result
        net-available-amount
        (ok {
          stream-record: stream-record,
          net-available-to-withdraw: net-available-amount,
          has-stream-concluded: stream-has-concluded,
          queried-at-block: current-block
        })
        query-error (err query-error)
      )
    )
    ERR-STREAM-NOT-FOUND
  )
)

(define-public (cancel-payment-stream (stream-id uint))
  (let (
    (validated-stream-id stream-id)
  )
    (asserts! (does-stream-exist validated-stream-id) ERR-INVALID-STREAM-IDENTIFIER)
    (match (map-get? active-payment-streams { stream-id: validated-stream-id })
      stream-record
      (begin
        (asserts! (is-eq tx-sender (get stream-creator-address stream-record)) ERR-UNAUTHORIZED-ACCESS)
        (asserts! (get is-stream-active stream-record) ERR-STREAM-ALREADY-ENDED)
        (map-set active-payment-streams
          { stream-id: validated-stream-id }
          (merge stream-record { is-stream-active: false })
        )
        (ok true)
      )
      ERR-STREAM-NOT-FOUND
    )
  )
)

(define-read-only (get-rate-breakdown-across-intervals (stream-id uint))
  (match (map-get? active-payment-streams { stream-id: stream-id })
    stream-record
    (ok {
      effective-rate-per-second: (if (is-eq (get interval-duration-in-blocks stream-record) time-unit-per-second)
                                   (get payment-rate-per-interval stream-record)
                                   (/ (get payment-rate-per-interval stream-record) (get interval-duration-in-blocks stream-record))),
      effective-rate-per-minute: (if (is-eq (get interval-duration-in-blocks stream-record) time-unit-per-minute)
                                   (get payment-rate-per-interval stream-record)
                                   (/ (* (get payment-rate-per-interval stream-record) time-unit-per-minute) (get interval-duration-in-blocks stream-record))),
      effective-rate-per-hour: (if (is-eq (get interval-duration-in-blocks stream-record) time-unit-per-hour)
                                 (get payment-rate-per-interval stream-record)
                                 (/ (* (get payment-rate-per-interval stream-record) time-unit-per-hour) (get interval-duration-in-blocks stream-record))),
      effective-rate-per-day: (if (is-eq (get interval-duration-in-blocks stream-record) time-unit-per-day)
                                (get payment-rate-per-interval stream-record)
                                (/ (* (get payment-rate-per-interval stream-record) time-unit-per-day) (get interval-duration-in-blocks stream-record)))
    })
    ERR-STREAM-NOT-FOUND
  )
)

(define-read-only (get-streams-by-recipient)
  (ok u0)
)

(define-public (force-terminate-stream-as-owner (stream-id uint))
  (let (
    (validated-stream-id stream-id)
  )
    (asserts! (is-eq tx-sender stream-contract-owner) ERR-UNAUTHORIZED-ACCESS)
    (asserts! (does-stream-exist validated-stream-id) ERR-INVALID-STREAM-IDENTIFIER)
    (match (map-get? active-payment-streams { stream-id: validated-stream-id })
      stream-record
      (begin
        (map-set active-payment-streams
          { stream-id: validated-stream-id }
          (merge stream-record { is-stream-active: false })
        )
        (ok true)
      )
      ERR-STREAM-NOT-FOUND
    )
  )
)