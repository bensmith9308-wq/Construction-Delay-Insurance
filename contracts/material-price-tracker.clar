;; Material Price Tracker
;; Commodity price feeds for steel, lumber, and other construction materials
;; Monitors price volatility and triggers compensation events

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-invalid-price-data (err u201))
(define-constant err-unauthorized-oracle (err u202))
(define-constant err-material-not-found (err u203))
(define-constant err-price-threshold-exceeded (err u204))

;; Material types and volatility thresholds
(define-constant steel-volatility-threshold u15) ;; 15% price change
(define-constant lumber-volatility-threshold u20) ;; 20% price change
(define-constant concrete-volatility-threshold u10) ;; 10% price change
(define-constant copper-volatility-threshold u25) ;; 25% price change
(define-constant aluminum-volatility-threshold u18) ;; 18% price change

;; Data Variables
(define-data-var price-oracles (list 10 principal) (list))
(define-data-var price-update-counter uint u0)
(define-data-var total-price-alerts uint u0)

;; Data Maps
(define-map material-prices
  { material-type: (string-ascii 20), timestamp: uint }
  {
    price-per-unit: uint, ;; Price in cents per unit
    currency: (string-ascii 3),
    unit: (string-ascii 10),
    oracle: principal,
    market-source: (string-ascii 50),
    confidence-score: uint
  }
)

(define-map material-price-history
  { material-type: (string-ascii 20), date: uint }
  {
    opening-price: uint,
    closing-price: uint,
    high-price: uint,
    low-price: uint,
    average-price: uint,
    volume: uint,
    volatility: uint
  }
)

(define-map price-alerts
  { alert-id: uint }
  {
    material-type: (string-ascii 20),
    trigger-type: (string-ascii 20), ;; "spike" or "drop"
    old-price: uint,
    new-price: uint,
    change-percentage: uint,
    timestamp: uint,
    oracle: principal
  }
)

(define-map oracle-authorizations
  { oracle: principal }
  { authorized: bool, updates-count: uint, reliability-score: uint }
)

(define-map material-baselines
  { material-type: (string-ascii 20) }
  { baseline-price: uint, baseline-date: uint, volatility-threshold: uint }
)

;; Public Functions

;; Add authorized price oracle
(define-public (add-price-oracle (oracle principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set oracle-authorizations { oracle: oracle } { authorized: true, updates-count: u0, reliability-score: u100 })
    (var-set price-oracles (unwrap! (as-max-len? (append (var-get price-oracles) oracle) u10) err-owner-only))
    (ok true)
  )
)

;; Remove price oracle authorization
(define-public (remove-price-oracle (oracle principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set oracle-authorizations { oracle: oracle } { authorized: false, updates-count: u0, reliability-score: u0 })
    (ok true)
  )
)

;; Update material price
(define-public (update-material-price
  (material-type (string-ascii 20))
  (price-per-unit uint)
  (currency (string-ascii 3))
  (unit (string-ascii 10))
  (market-source (string-ascii 50))
  (confidence-score uint)
)
  (let (
    (oracle-data (default-to { authorized: false, updates-count: u0, reliability-score: u0 }
                   (map-get? oracle-authorizations { oracle: tx-sender })))
    (current-time stacks-block-height)
    (baseline-data (map-get? material-baselines { material-type: material-type }))
  )
    (asserts! (get authorized oracle-data) err-unauthorized-oracle)
    (asserts! (and (> price-per-unit u0) (> confidence-score u0)) err-invalid-price-data)
    
    ;; Store current price data
    (map-set material-prices
      { material-type: material-type, timestamp: current-time }
      {
        price-per-unit: price-per-unit,
        currency: currency,
        unit: unit,
        oracle: tx-sender,
        market-source: market-source,
        confidence-score: confidence-score
      }
    )
    
    ;; Check for price volatility and create alerts
    (match baseline-data
      baseline
        (let (
          (baseline-price (get baseline-price baseline))
          (threshold (get volatility-threshold baseline))
          (change-percentage (if (> price-per-unit baseline-price)
            (/ (* (- price-per-unit baseline-price) u100) baseline-price)
            (/ (* (- baseline-price price-per-unit) u100) baseline-price)
          ))
        )
          (if (>= change-percentage threshold)
            (let (
              (alert-id (+ (var-get total-price-alerts) u1))
              (trigger-type (if (> price-per-unit baseline-price) "spike" "drop"))
            )
              (map-set price-alerts
                { alert-id: alert-id }
                {
                  material-type: material-type,
                  trigger-type: trigger-type,
                  old-price: baseline-price,
                  new-price: price-per-unit,
                  change-percentage: change-percentage,
                  timestamp: current-time,
                  oracle: tx-sender
                }
              )
              (var-set total-price-alerts alert-id)
              true
            )
            true
          )
        )
      true
    )
    
    ;; Update oracle statistics
    (map-set oracle-authorizations
      { oracle: tx-sender }
      {
        authorized: true,
        updates-count: (+ (get updates-count oracle-data) u1),
        reliability-score: (get reliability-score oracle-data)
      }
    )
    
    (var-set price-update-counter (+ (var-get price-update-counter) u1))
    (ok current-time)
  )
)

;; Set material baseline price
(define-public (set-material-baseline
  (material-type (string-ascii 20))
  (baseline-price uint)
  (volatility-threshold uint)
)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> baseline-price u0) err-invalid-price-data)
    
    (map-set material-baselines
      { material-type: material-type }
      {
        baseline-price: baseline-price,
        baseline-date: stacks-block-height,
        volatility-threshold: volatility-threshold
      }
    )
    
    (ok true)
  )
)

;; Update daily price history
(define-public (update-price-history
  (material-type (string-ascii 20))
  (date uint)
  (opening-price uint)
  (closing-price uint)
  (high-price uint)
  (low-price uint)
  (volume uint)
)
  (let (
    (oracle-data (default-to { authorized: false, updates-count: u0, reliability-score: u0 }
                   (map-get? oracle-authorizations { oracle: tx-sender })))
    (average-price (/ (+ opening-price closing-price) u2))
    (volatility (if (> high-price low-price)
      (/ (* (- high-price low-price) u100) average-price)
      u0
    ))
  )
    (asserts! (get authorized oracle-data) err-unauthorized-oracle)
    (asserts! (and (> opening-price u0) (> closing-price u0)) err-invalid-price-data)
    
    (map-set material-price-history
      { material-type: material-type, date: date }
      {
        opening-price: opening-price,
        closing-price: closing-price,
        high-price: high-price,
        low-price: low-price,
        average-price: average-price,
        volume: volume,
        volatility: volatility
      }
    )
    
    (ok volatility)
  )
)

;; Read Only Functions

;; Get current material price
(define-read-only (get-current-price (material-type (string-ascii 20)))
  (let (
    (latest-timestamp (var-get price-update-counter))
  )
    (map-get? material-prices { material-type: material-type, timestamp: latest-timestamp })
  )
)

;; Get material price at specific timestamp
(define-read-only (get-price-at-time (material-type (string-ascii 20)) (timestamp uint))
  (map-get? material-prices { material-type: material-type, timestamp: timestamp })
)

;; Get price history for a material on specific date
(define-read-only (get-price-history (material-type (string-ascii 20)) (date uint))
  (map-get? material-price-history { material-type: material-type, date: date })
)

;; Get price alert details
(define-read-only (get-price-alert (alert-id uint))
  (map-get? price-alerts { alert-id: alert-id })
)

;; Get material baseline information
(define-read-only (get-material-baseline (material-type (string-ascii 20)))
  (map-get? material-baselines { material-type: material-type })
)

;; Check if price volatility exceeds threshold
(define-read-only (check-price-volatility (material-type (string-ascii 20)) (current-price uint))
  (match (map-get? material-baselines { material-type: material-type })
    baseline
      (let (
        (baseline-price (get baseline-price baseline))
        (threshold (get volatility-threshold baseline))
        (change-percentage (if (> current-price baseline-price)
          (/ (* (- current-price baseline-price) u100) baseline-price)
          (/ (* (- baseline-price current-price) u100) baseline-price)
        ))
      )
        (>= change-percentage threshold)
      )
    false
  )
)

;; Get oracle authorization status
(define-read-only (is-oracle-authorized (oracle principal))
  (default-to false (get authorized (map-get? oracle-authorizations { oracle: oracle })))
)

;; Get total price updates count
(define-read-only (get-total-price-updates)
  (var-get price-update-counter)
)

;; Get total price alerts count
(define-read-only (get-total-price-alerts)
  (var-get total-price-alerts)
)

;; Get volatility thresholds for materials
(define-read-only (get-volatility-thresholds)
  {
    steel: steel-volatility-threshold,
    lumber: lumber-volatility-threshold,
    concrete: concrete-volatility-threshold,
    copper: copper-volatility-threshold,
    aluminum: aluminum-volatility-threshold
  }
)

;; Get authorized price oracles
(define-read-only (get-price-oracles)
  (var-get price-oracles)
)

;; Get contract owner
(define-read-only (get-contract-owner)
  contract-owner
)

