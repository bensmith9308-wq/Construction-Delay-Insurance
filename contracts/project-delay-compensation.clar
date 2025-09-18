;; Project Delay Compensation
;; Smart contracts for automatic delay compensation based on parametric triggers
;; Manages insurance policies and automated payouts for construction delays

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u300))
(define-constant err-unauthorized-caller (err u301))
(define-constant err-invalid-policy (err u302))
(define-constant err-insufficient-funds (err u303))
(define-constant err-claim-already-processed (err u304))
(define-constant err-policy-expired (err u305))
(define-constant err-conditions-not-met (err u306))

;; Compensation rates (in micro-STX per day)
(define-constant weather-delay-rate u1000000) ;; 1 STX per day for weather delays
(define-constant material-price-multiplier u500000) ;; 0.5 STX per percentage point increase
(define-constant max-daily-compensation u5000000) ;; Maximum 5 STX per day total
(define-constant min-trigger-threshold u3) ;; Minimum 3 days to trigger compensation

;; Data Variables
(define-data-var policy-counter uint u0)
(define-data-var claim-counter uint u0)
(define-data-var total-payouts uint u0)
(define-data-var contract-balance uint u0)

;; Data Maps
(define-map insurance-policies
  { policy-id: uint }
  {
    contractor: principal,
    project-location: (string-ascii 50),
    project-value: uint,
    coverage-start: uint,
    coverage-end: uint,
    premium-paid: uint,
    weather-coverage: bool,
    material-coverage: bool,
    max-payout: uint,
    is-active: bool
  }
)

(define-map compensation-claims
  { claim-id: uint }
  {
    policy-id: uint,
    claimant: principal,
    claim-type: (string-ascii 20), ;; "weather" or "material-price"
    trigger-date: uint,
    days-affected: uint,
    compensation-amount: uint,
    is-approved: bool,
    is-paid: bool,
    processed-date: uint
  }
)

(define-map weather-delay-records
  { policy-id: uint, date: uint }
  {
    unsuitable-conditions: bool,
    temperature: uint,
    precipitation: uint,
    wind-speed: uint,
    humidity: uint,
    verified: bool
  }
)

(define-map material-price-impacts
  { policy-id: uint, material-type: (string-ascii 20), date: uint }
  {
    baseline-price: uint,
    current-price: uint,
    price-change-percentage: uint,
    impact-amount: uint,
    verified: bool
  }
)

(define-map policy-balances
  { policy-id: uint }
  { available-balance: uint, total-claims: uint, remaining-coverage: uint }
)

;; Public Functions

;; Create new insurance policy
(define-public (create-insurance-policy
  (contractor principal)
  (project-location (string-ascii 50))
  (project-value uint)
  (coverage-duration uint)
  (weather-coverage bool)
  (material-coverage bool)
  (premium-amount uint)
)
  (let (
    (policy-id (+ (var-get policy-counter) u1))
    (coverage-start stacks-block-height)
    (coverage-end (+ stacks-block-height coverage-duration))
    (max-payout (* project-value u10)) ;; 10% of project value as max payout
  )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (and (> project-value u0) (> premium-amount u0)) err-invalid-policy)
    
    ;; Store policy data
    (map-set insurance-policies
      { policy-id: policy-id }
      {
        contractor: contractor,
        project-location: project-location,
        project-value: project-value,
        coverage-start: coverage-start,
        coverage-end: coverage-end,
        premium-paid: premium-amount,
        weather-coverage: weather-coverage,
        material-coverage: material-coverage,
        max-payout: max-payout,
        is-active: true
      }
    )
    
    ;; Initialize policy balance
    (map-set policy-balances
      { policy-id: policy-id }
      { available-balance: max-payout, total-claims: u0, remaining-coverage: max-payout }
    )
    
    (var-set policy-counter policy-id)
    (var-set contract-balance (+ (var-get contract-balance) premium-amount))
    
    (ok policy-id)
  )
)

;; Record weather delay event
(define-public (record-weather-delay
  (policy-id uint)
  (date uint)
  (temperature uint)
  (precipitation uint)
  (wind-speed uint)
  (humidity uint)
  (is-unsuitable bool)
)
  (let (
    (policy (unwrap! (map-get? insurance-policies { policy-id: policy-id }) err-invalid-policy))
  )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (get is-active policy) err-invalid-policy)
    (asserts! (and (>= date (get coverage-start policy)) (<= date (get coverage-end policy))) err-policy-expired)
    
    (map-set weather-delay-records
      { policy-id: policy-id, date: date }
      {
        unsuitable-conditions: is-unsuitable,
        temperature: temperature,
        precipitation: precipitation,
        wind-speed: wind-speed,
        humidity: humidity,
        verified: true
      }
    )
    
    (ok true)
  )
)

;; Record material price impact
(define-public (record-material-price-impact
  (policy-id uint)
  (material-type (string-ascii 20))
  (date uint)
  (baseline-price uint)
  (current-price uint)
  (impact-amount uint)
)
  (let (
    (policy (unwrap! (map-get? insurance-policies { policy-id: policy-id }) err-invalid-policy))
    (price-change (if (> current-price baseline-price)
      (/ (* (- current-price baseline-price) u100) baseline-price)
      u0
    ))
  )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (get is-active policy) err-invalid-policy)
    (asserts! (and (>= date (get coverage-start policy)) (<= date (get coverage-end policy))) err-policy-expired)
    
    (map-set material-price-impacts
      { policy-id: policy-id, material-type: material-type, date: date }
      {
        baseline-price: baseline-price,
        current-price: current-price,
        price-change-percentage: price-change,
        impact-amount: impact-amount,
        verified: true
      }
    )
    
    (ok price-change)
  )
)

;; Submit compensation claim
(define-public (submit-compensation-claim
  (policy-id uint)
  (claim-type (string-ascii 20))
  (trigger-date uint)
  (days-affected uint)
)
  (let (
    (policy (unwrap! (map-get? insurance-policies { policy-id: policy-id }) err-invalid-policy))
    (claim-id (+ (var-get claim-counter) u1))
    (policy-balance (unwrap! (map-get? policy-balances { policy-id: policy-id }) err-invalid-policy))
    (compensation-amount (calculate-compensation claim-type days-affected (get project-value policy)))
  )
    (asserts! (is-eq tx-sender (get contractor policy)) err-unauthorized-caller)
    (asserts! (get is-active policy) err-invalid-policy)
    (asserts! (> days-affected u0) err-conditions-not-met)
    (asserts! (>= (get available-balance policy-balance) compensation-amount) err-insufficient-funds)
    
    ;; Create compensation claim
    (map-set compensation-claims
      { claim-id: claim-id }
      {
        policy-id: policy-id,
        claimant: tx-sender,
        claim-type: claim-type,
        trigger-date: trigger-date,
        days-affected: days-affected,
        compensation-amount: compensation-amount,
        is-approved: false,
        is-paid: false,
        processed-date: u0
      }
    )
    
    (var-set claim-counter claim-id)
    (ok claim-id)
  )
)

;; Process and approve compensation claim
(define-public (process-compensation-claim (claim-id uint))
  (let (
    (claim (unwrap! (map-get? compensation-claims { claim-id: claim-id }) err-invalid-policy))
    (policy-id (get policy-id claim))
    (policy-balance (unwrap! (map-get? policy-balances { policy-id: policy-id }) err-invalid-policy))
    (compensation-amount (get compensation-amount claim))
  )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (not (get is-paid claim)) err-claim-already-processed)
    (asserts! (>= (get available-balance policy-balance) compensation-amount) err-insufficient-funds)
    
    ;; Verify conditions are met based on claim type
    (asserts! (verify-claim-conditions claim-id) err-conditions-not-met)
    
    ;; Update claim status
    (map-set compensation-claims
      { claim-id: claim-id }
      {
        policy-id: policy-id,
        claimant: (get claimant claim),
        claim-type: (get claim-type claim),
        trigger-date: (get trigger-date claim),
        days-affected: (get days-affected claim),
        compensation-amount: compensation-amount,
        is-approved: true,
        is-paid: true,
        processed-date: stacks-block-height
      }
    )
    
    ;; Update policy balance
    (map-set policy-balances
      { policy-id: policy-id }
      {
        available-balance: (- (get available-balance policy-balance) compensation-amount),
        total-claims: (+ (get total-claims policy-balance) u1),
        remaining-coverage: (- (get remaining-coverage policy-balance) compensation-amount)
      }
    )
    
    ;; Update contract totals
    (var-set total-payouts (+ (var-get total-payouts) compensation-amount))
    
    (ok compensation-amount)
  )
)

;; Deactivate policy
(define-public (deactivate-policy (policy-id uint))
  (let (
    (policy (unwrap! (map-get? insurance-policies { policy-id: policy-id }) err-invalid-policy))
  )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set insurance-policies
      { policy-id: policy-id }
      {
        contractor: (get contractor policy),
        project-location: (get project-location policy),
        project-value: (get project-value policy),
        coverage-start: (get coverage-start policy),
        coverage-end: (get coverage-end policy),
        premium-paid: (get premium-paid policy),
        weather-coverage: (get weather-coverage policy),
        material-coverage: (get material-coverage policy),
        max-payout: (get max-payout policy),
        is-active: false
      }
    )
    
    (ok true)
  )
)

;; Read Only Functions

;; Get insurance policy details
(define-read-only (get-policy-details (policy-id uint))
  (map-get? insurance-policies { policy-id: policy-id })
)

;; Get compensation claim details
(define-read-only (get-claim-details (claim-id uint))
  (map-get? compensation-claims { claim-id: claim-id })
)

;; Get policy balance information
(define-read-only (get-policy-balance (policy-id uint))
  (map-get? policy-balances { policy-id: policy-id })
)

;; Get weather delay record
(define-read-only (get-weather-delay-record (policy-id uint) (date uint))
  (map-get? weather-delay-records { policy-id: policy-id, date: date })
)

;; Get material price impact record
(define-read-only (get-material-price-impact (policy-id uint) (material-type (string-ascii 20)) (date uint))
  (map-get? material-price-impacts { policy-id: policy-id, material-type: material-type, date: date })
)

;; Calculate compensation amount
(define-read-only (calculate-compensation (claim-type (string-ascii 20)) (days-affected uint) (project-value uint))
  (if (is-eq claim-type "weather")
    (let (
      (daily-compensation (* days-affected weather-delay-rate))
    )
      (if (<= daily-compensation max-daily-compensation)
        daily-compensation
        max-daily-compensation
      )
    )
    (if (is-eq claim-type "material-price")
      (let (
        (price-compensation (* days-affected material-price-multiplier))
      )
        (if (<= price-compensation max-daily-compensation)
          price-compensation
          max-daily-compensation
        )
      )
      u0
    )
  )
)

;; Verify claim conditions are met
(define-read-only (verify-claim-conditions (claim-id uint))
  (let (
    (claim (unwrap! (map-get? compensation-claims { claim-id: claim-id }) false))
    (days-affected (get days-affected claim))
  )
    (and
      (>= days-affected min-trigger-threshold)
      (> (get compensation-amount claim) u0)
    )
  )
)

;; Get total policies count
(define-read-only (get-total-policies)
  (var-get policy-counter)
)

;; Get total claims count
(define-read-only (get-total-claims)
  (var-get claim-counter)
)

;; Get total payouts amount
(define-read-only (get-total-payouts)
  (var-get total-payouts)
)

;; Get contract balance
(define-read-only (get-contract-balance)
  (var-get contract-balance)
)

;; Get compensation rates
(define-read-only (get-compensation-rates)
  {
    weather-delay-rate: weather-delay-rate,
    material-price-multiplier: material-price-multiplier,
    max-daily-compensation: max-daily-compensation,
    min-trigger-threshold: min-trigger-threshold
  }
)

;; Get contract owner
(define-read-only (get-contract-owner)
  contract-owner
)

