;; title: herb-wilt-insurance
;; version: 1.0.0
;; summary: Payouts when cilantro becomes philosophical
;; description: A parametric insurance system providing automated payouts when herbs reach
;;              critical wilt states. Users purchase policies and receive claims when
;;              predetermined wilt thresholds are exceeded.

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-insufficient-balance (err u201))
(define-constant err-policy-exists (err u202))
(define-constant err-no-policy (err u203))
(define-constant err-policy-expired (err u204))
(define-constant err-claim-already-filed (err u205))
(define-constant err-wilt-threshold-not-met (err u206))
(define-constant err-insufficient-reserve (err u207))
(define-constant err-invalid-premium (err u208))
(define-constant err-invalid-coverage (err u209))
(define-constant err-policy-active (err u210))

;; Policy duration in blocks (roughly 30 days at 10 min/block)
(define-constant policy-duration u4320)

;; Wilt threshold levels (0-100 scale)
(define-constant critical-wilt-threshold u75)
(define-constant severe-wilt-threshold u60)
(define-constant moderate-wilt-threshold u40)

;; Payout multipliers (percentage of coverage)
(define-constant critical-payout-rate u100) ;; 100% payout
(define-constant severe-payout-rate u75)    ;; 75% payout
(define-constant moderate-payout-rate u50)  ;; 50% payout

;; Minimum premium and coverage amounts
(define-constant min-premium u10)
(define-constant min-coverage u100)

;; Data Variables
(define-data-var total-premiums-collected uint u0)
(define-data-var total-claims-paid uint u0)
(define-data-var insurance-reserve uint u0)
(define-data-var total-active-policies uint u0)
(define-data-var policy-counter uint u0)

;; Data Maps
(define-map policies
  principal
  {
    coverage-amount: uint,
    premium-paid: uint,
    start-block: uint,
    expiry-block: uint,
    active: bool,
    claim-filed: bool
  }
)

(define-map wilt-measurements
  { user: principal, measurement-id: uint }
  { wilt-level: uint, measured-at: uint, herb-type: (string-ascii 50) }
)

(define-map claim-history
  { user: principal, claim-id: uint }
  { payout-amount: uint, wilt-level: uint, processed-at: uint }
)

(define-data-var measurement-counter uint u0)
(define-data-var claim-counter uint u0)

;; Private Functions

(define-private (calculate-payout (coverage uint) (wilt-level uint))
  (if (>= wilt-level critical-wilt-threshold)
    (/ (* coverage critical-payout-rate) u100)
    (if (>= wilt-level severe-wilt-threshold)
      (/ (* coverage severe-payout-rate) u100)
      (if (>= wilt-level moderate-wilt-threshold)
        (/ (* coverage moderate-payout-rate) u100)
        u0
      )
    )
  )
)

(define-private (is-policy-active (policy-data (optional {
    coverage-amount: uint,
    premium-paid: uint,
    start-block: uint,
    expiry-block: uint,
    active: bool,
    claim-filed: bool
  })))
  (match policy-data
    policy-info
      (and 
        (get active policy-info)
        (< stacks-block-height (get expiry-block policy-info))
      )
    false
  )
)

;; Public Functions

(define-public (purchase-policy (coverage-amount uint) (premium uint))
  (let
    (
      (existing-policy (map-get? policies tx-sender))
      (expiry-block (+ stacks-block-height policy-duration))
    )
    (asserts! (is-none existing-policy) err-policy-exists)
    (asserts! (>= premium min-premium) err-invalid-premium)
    (asserts! (>= coverage-amount min-coverage) err-invalid-coverage)
    
    ;; Create policy
    (map-set policies tx-sender {
      coverage-amount: coverage-amount,
      premium-paid: premium,
      start-block: stacks-block-height,
      expiry-block: expiry-block,
      active: true,
      claim-filed: false
    })
    
    ;; Update contract state
    (var-set total-premiums-collected (+ (var-get total-premiums-collected) premium))
    (var-set insurance-reserve (+ (var-get insurance-reserve) premium))
    (var-set total-active-policies (+ (var-get total-active-policies) u1))
    (var-set policy-counter (+ (var-get policy-counter) u1))
    
    (ok true)
  )
)

(define-public (renew-policy (additional-premium uint))
  (let
    (
      (policy (unwrap! (map-get? policies tx-sender) err-no-policy))
      (new-expiry (+ stacks-block-height policy-duration))
    )
    (asserts! (>= additional-premium min-premium) err-invalid-premium)
    
    ;; Update policy
    (map-set policies tx-sender (merge policy {
      premium-paid: (+ (get premium-paid policy) additional-premium),
      expiry-block: new-expiry,
      active: true,
      claim-filed: false
    }))
    
    ;; Update reserves
    (var-set total-premiums-collected (+ (var-get total-premiums-collected) additional-premium))
    (var-set insurance-reserve (+ (var-get insurance-reserve) additional-premium))
    
    (ok new-expiry)
  )
)

(define-public (cancel-policy)
  (let
    (
      (policy (unwrap! (map-get? policies tx-sender) err-no-policy))
    )
    (asserts! (get active policy) err-no-policy)
    (asserts! (not (get claim-filed policy)) err-claim-already-filed)
    
    ;; Deactivate policy
    (map-set policies tx-sender (merge policy { active: false }))
    (var-set total-active-policies (- (var-get total-active-policies) u1))
    
    (ok true)
  )
)

(define-public (record-wilt-measurement (wilt-level uint) (herb-type (string-ascii 50)))
  (let
    (
      (measurement-id (var-get measurement-counter))
    )
    (asserts! (<= wilt-level u100) err-invalid-coverage)
    
    (map-set wilt-measurements { user: tx-sender, measurement-id: measurement-id }
      { wilt-level: wilt-level, measured-at: stacks-block-height, herb-type: herb-type })
    
    (var-set measurement-counter (+ measurement-id u1))
    
    (ok measurement-id)
  )
)

(define-public (file-claim (wilt-level uint))
  (let
    (
      (policy (unwrap! (map-get? policies tx-sender) err-no-policy))
      (payout (calculate-payout (get coverage-amount policy) wilt-level))
      (claim-id (var-get claim-counter))
    )
    (asserts! (get active policy) err-policy-expired)
    (asserts! (< stacks-block-height (get expiry-block policy)) err-policy-expired)
    (asserts! (not (get claim-filed policy)) err-claim-already-filed)
    (asserts! (>= wilt-level moderate-wilt-threshold) err-wilt-threshold-not-met)
    (asserts! (>= (var-get insurance-reserve) payout) err-insufficient-reserve)
    
    ;; Update policy
    (map-set policies tx-sender (merge policy { claim-filed: true, active: false }))
    
    ;; Process payout
    (var-set insurance-reserve (- (var-get insurance-reserve) payout))
    (var-set total-claims-paid (+ (var-get total-claims-paid) payout))
    (var-set total-active-policies (- (var-get total-active-policies) u1))
    
    ;; Record claim
    (map-set claim-history { user: tx-sender, claim-id: claim-id }
      { payout-amount: payout, wilt-level: wilt-level, processed-at: stacks-block-height })
    (var-set claim-counter (+ claim-id u1))
    
    (ok payout)
  )
)

(define-public (add-to-reserve (amount uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set insurance-reserve (+ (var-get insurance-reserve) amount))
    (ok true)
  )
)

;; Read-only Functions

(define-read-only (get-policy (user principal))
  (ok (map-get? policies user))
)

(define-read-only (get-insurance-stats)
  (ok {
    total-premiums: (var-get total-premiums-collected),
    total-claims: (var-get total-claims-paid),
    reserve: (var-get insurance-reserve),
    active-policies: (var-get total-active-policies),
    total-policies: (var-get policy-counter)
  })
)

(define-read-only (get-wilt-measurement (user principal) (measurement-id uint))
  (ok (map-get? wilt-measurements { user: user, measurement-id: measurement-id }))
)

(define-read-only (get-claim-history (user principal) (claim-id uint))
  (ok (map-get? claim-history { user: user, claim-id: claim-id }))
)

(define-read-only (estimate-payout (coverage uint) (wilt-level uint))
  (ok (calculate-payout coverage wilt-level))
)

(define-read-only (check-policy-status (user principal))
  (let
    (
      (policy (map-get? policies user))
    )
    (ok {
      has-policy: (is-some policy),
      is-active: (is-policy-active policy),
      current-block: stacks-block-height
    })
  )
)

(define-read-only (get-wilt-thresholds)
  (ok {
    moderate: moderate-wilt-threshold,
    severe: severe-wilt-threshold,
    critical: critical-wilt-threshold
  })
)

(define-read-only (get-contract-owner)
  (ok contract-owner)
)

