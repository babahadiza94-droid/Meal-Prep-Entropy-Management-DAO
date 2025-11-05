;; title: leftover-liquidity-pool
;; version: 1.0.0
;; summary: Swaps stir-fry fragments for edible outcomes
;; description: A decentralized liquidity protocol that enables users to swap meal fragments.
;;              Users can provide liquidity, swap tokens, and earn fees from trading activity.

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-insufficient-balance (err u101))
(define-constant err-insufficient-liquidity (err u102))
(define-constant err-invalid-amount (err u103))
(define-constant err-slippage-too-high (err u104))
(define-constant err-already-initialized (err u105))
(define-constant err-not-initialized (err u106))
(define-constant err-zero-amount (err u107))

;; Fee is 0.3% (30 basis points)
(define-constant fee-basis-points u30)
(define-constant basis-points-divisor u10000)

;; Minimum liquidity to prevent division by zero
(define-constant minimum-liquidity u1000)

;; Data Variables
(define-data-var pool-initialized bool false)
(define-data-var total-liquidity uint u0)
(define-data-var reserve-fragment uint u0)
(define-data-var reserve-outcome uint u0)
(define-data-var total-fee-collected uint u0)

;; Data Maps
(define-map liquidity-providers principal uint)
(define-map provider-fragment-share principal uint)
(define-map provider-outcome-share principal uint)
(define-map swap-history 
  { user: principal, swap-id: uint }
  { amount-in: uint, amount-out: uint, timestamp: uint }
)

(define-data-var swap-counter uint u0)

;; Private Functions

(define-private (calculate-fee (amount uint))
  (/ (* amount fee-basis-points) basis-points-divisor)
)

(define-private (calculate-output-amount (input-amount uint) (input-reserve uint) (output-reserve uint))
  (let
    (
      (input-with-fee (- input-amount (calculate-fee input-amount)))
      (numerator (* input-with-fee output-reserve))
      (denominator (+ input-reserve input-with-fee))
    )
    (if (is-eq denominator u0)
      u0
      (/ numerator denominator)
    )
  )
)

(define-private (update-liquidity-share (provider principal) (fragment-amount uint) (outcome-amount uint))
  (begin
    (map-set provider-fragment-share provider 
      (+ (default-to u0 (map-get? provider-fragment-share provider)) fragment-amount))
    (map-set provider-outcome-share provider 
      (+ (default-to u0 (map-get? provider-outcome-share provider)) outcome-amount))
    true
  )
)

;; Public Functions

(define-public (initialize-pool (initial-fragment uint) (initial-outcome uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (not (var-get pool-initialized)) err-already-initialized)
    (asserts! (> initial-fragment u0) err-zero-amount)
    (asserts! (> initial-outcome u0) err-zero-amount)
    
    (var-set pool-initialized true)
    (var-set reserve-fragment initial-fragment)
    (var-set reserve-outcome initial-outcome)
    (var-set total-liquidity (+ initial-fragment initial-outcome))
    
    (map-set liquidity-providers contract-owner (+ initial-fragment initial-outcome))
    (update-liquidity-share contract-owner initial-fragment initial-outcome)
    
    (ok true)
  )
)

(define-public (add-liquidity (fragment-amount uint) (outcome-amount uint))
  (let
    (
      (current-liquidity (default-to u0 (map-get? liquidity-providers tx-sender)))
      (new-liquidity (+ fragment-amount outcome-amount))
    )
    (asserts! (var-get pool-initialized) err-not-initialized)
    (asserts! (> fragment-amount u0) err-zero-amount)
    (asserts! (> outcome-amount u0) err-zero-amount)
    
    ;; Update reserves
    (var-set reserve-fragment (+ (var-get reserve-fragment) fragment-amount))
    (var-set reserve-outcome (+ (var-get reserve-outcome) outcome-amount))
    (var-set total-liquidity (+ (var-get total-liquidity) new-liquidity))
    
    ;; Update provider's liquidity
    (map-set liquidity-providers tx-sender (+ current-liquidity new-liquidity))
    (update-liquidity-share tx-sender fragment-amount outcome-amount)
    
    (ok new-liquidity)
  )
)

(define-public (remove-liquidity (liquidity-amount uint))
  (let
    (
      (provider-liquidity (default-to u0 (map-get? liquidity-providers tx-sender)))
      (total-liq (var-get total-liquidity))
      (fragment-share (/ (* liquidity-amount (var-get reserve-fragment)) total-liq))
      (outcome-share (/ (* liquidity-amount (var-get reserve-outcome)) total-liq))
    )
    (asserts! (var-get pool-initialized) err-not-initialized)
    (asserts! (> liquidity-amount u0) err-zero-amount)
    (asserts! (>= provider-liquidity liquidity-amount) err-insufficient-balance)
    (asserts! (> total-liq u0) err-insufficient-liquidity)
    
    ;; Update reserves
    (var-set reserve-fragment (- (var-get reserve-fragment) fragment-share))
    (var-set reserve-outcome (- (var-get reserve-outcome) outcome-share))
    (var-set total-liquidity (- total-liq liquidity-amount))
    
    ;; Update provider's liquidity
    (map-set liquidity-providers tx-sender (- provider-liquidity liquidity-amount))
    
    (ok { fragment: fragment-share, outcome: outcome-share })
  )
)

(define-public (swap-fragment-for-outcome (fragment-in uint) (min-outcome-out uint))
  (let
    (
      (outcome-out (calculate-output-amount fragment-in (var-get reserve-fragment) (var-get reserve-outcome)))
      (fee (calculate-fee fragment-in))
      (swap-id (var-get swap-counter))
    )
    (asserts! (var-get pool-initialized) err-not-initialized)
    (asserts! (> fragment-in u0) err-zero-amount)
    (asserts! (>= outcome-out min-outcome-out) err-slippage-too-high)
    (asserts! (<= outcome-out (var-get reserve-outcome)) err-insufficient-liquidity)
    
    ;; Update reserves
    (var-set reserve-fragment (+ (var-get reserve-fragment) fragment-in))
    (var-set reserve-outcome (- (var-get reserve-outcome) outcome-out))
    (var-set total-fee-collected (+ (var-get total-fee-collected) fee))
    
    ;; Record swap
    (map-set swap-history { user: tx-sender, swap-id: swap-id }
      { amount-in: fragment-in, amount-out: outcome-out, timestamp: stacks-block-height })
    (var-set swap-counter (+ swap-id u1))
    
    (ok outcome-out)
  )
)

(define-public (swap-outcome-for-fragment (outcome-in uint) (min-fragment-out uint))
  (let
    (
      (fragment-out (calculate-output-amount outcome-in (var-get reserve-outcome) (var-get reserve-fragment)))
      (fee (calculate-fee outcome-in))
      (swap-id (var-get swap-counter))
    )
    (asserts! (var-get pool-initialized) err-not-initialized)
    (asserts! (> outcome-in u0) err-zero-amount)
    (asserts! (>= fragment-out min-fragment-out) err-slippage-too-high)
    (asserts! (<= fragment-out (var-get reserve-fragment)) err-insufficient-liquidity)
    
    ;; Update reserves
    (var-set reserve-outcome (+ (var-get reserve-outcome) outcome-in))
    (var-set reserve-fragment (- (var-get reserve-fragment) fragment-out))
    (var-set total-fee-collected (+ (var-get total-fee-collected) fee))
    
    ;; Record swap
    (map-set swap-history { user: tx-sender, swap-id: swap-id }
      { amount-in: outcome-in, amount-out: fragment-out, timestamp: stacks-block-height })
    (var-set swap-counter (+ swap-id u1))
    
    (ok fragment-out)
  )
)

;; Read-only Functions

(define-read-only (get-pool-info)
  (ok {
    initialized: (var-get pool-initialized),
    total-liquidity: (var-get total-liquidity),
    reserve-fragment: (var-get reserve-fragment),
    reserve-outcome: (var-get reserve-outcome),
    total-fees: (var-get total-fee-collected)
  })
)

(define-read-only (get-liquidity-provider (provider principal))
  (ok {
    liquidity: (default-to u0 (map-get? liquidity-providers provider)),
    fragment-share: (default-to u0 (map-get? provider-fragment-share provider)),
    outcome-share: (default-to u0 (map-get? provider-outcome-share provider))
  })
)

(define-read-only (get-swap-history (user principal) (swap-id uint))
  (ok (map-get? swap-history { user: user, swap-id: swap-id }))
)

(define-read-only (estimate-swap-fragment-to-outcome (fragment-in uint))
  (ok (calculate-output-amount fragment-in (var-get reserve-fragment) (var-get reserve-outcome)))
)

(define-read-only (estimate-swap-outcome-to-fragment (outcome-in uint))
  (ok (calculate-output-amount outcome-in (var-get reserve-outcome) (var-get reserve-fragment)))
)

(define-read-only (get-contract-owner)
  (ok contract-owner)
)

