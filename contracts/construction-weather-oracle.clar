;; Construction Weather Oracle
;; Weather API integration for tracking construction-unsuitable conditions
;; Provides reliable weather data for parametric insurance triggers

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-invalid-weather-data (err u101))
(define-constant err-threshold-not-met (err u102))
(define-constant err-already-reported (err u103))

;; Weather condition thresholds for construction delays
(define-constant min-temp u32) ;; Minimum temperature in Fahrenheit
(define-constant max-temp u100) ;; Maximum temperature in Fahrenheit  
(define-constant max-precipitation u50) ;; Maximum precipitation in mm per day
(define-constant max-wind-speed u25) ;; Maximum wind speed in mph
(define-constant max-humidity u90) ;; Maximum humidity percentage

;; Data Variables
(define-data-var oracle-operators (list 10 principal) (list))
(define-data-var weather-report-counter uint u0)
(define-data-var total-unsuitable-days uint u0)

;; Data Maps
(define-map weather-reports
  { report-id: uint }
  { 
    operator: principal,
    timestamp: uint,
    location: (string-ascii 50),
    temperature: uint,
    precipitation: uint,
    wind-speed: uint,
    humidity: uint,
    is-construction-suitable: bool
  }
)

(define-map daily-weather-summary
  { date: uint, location: (string-ascii 50) }
  {
    total-reports: uint,
    avg-temperature: uint,
    total-precipitation: uint,
    max-wind-speed: uint,
    avg-humidity: uint,
    construction-suitable: bool
  }
)

(define-map operator-permissions
  { operator: principal }
  { authorized: bool, reports-count: uint }
)

;; Public Functions

;; Add authorized weather oracle operator
(define-public (add-oracle-operator (operator principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set operator-permissions { operator: operator } { authorized: true, reports-count: u0 })
    (var-set oracle-operators (unwrap! (as-max-len? (append (var-get oracle-operators) operator) u10) err-owner-only))
    (ok true)
  )
)

;; Remove oracle operator authorization
(define-public (remove-oracle-operator (operator principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set operator-permissions { operator: operator } { authorized: false, reports-count: u0 })
    (ok true)
  )
)

;; Submit weather report
(define-public (submit-weather-report 
  (location (string-ascii 50))
  (temperature uint)
  (precipitation uint)
  (wind-speed uint)
  (humidity uint)
)
  (let (
    (report-id (+ (var-get weather-report-counter) u1))
    (operator-data (default-to { authorized: false, reports-count: u0 } 
                   (map-get? operator-permissions { operator: tx-sender })))
    (is-suitable (and 
      (and (>= temperature min-temp) (<= temperature max-temp))
      (and (<= precipitation max-precipitation) (<= wind-speed max-wind-speed))
      (<= humidity max-humidity)
    ))
  )
    (asserts! (get authorized operator-data) err-owner-only)
    (asserts! (and (> temperature u0) (>= precipitation u0)) err-invalid-weather-data)
    
    ;; Store weather report
    (map-set weather-reports
      { report-id: report-id }
      {
        operator: tx-sender,
        timestamp: stacks-block-height,
        location: location,
        temperature: temperature,
        precipitation: precipitation,
        wind-speed: wind-speed,
        humidity: humidity,
        is-construction-suitable: is-suitable
      }
    )
    
    ;; Update counters
    (var-set weather-report-counter report-id)
    (if (not is-suitable)
      (var-set total-unsuitable-days (+ (var-get total-unsuitable-days) u1))
      true
    )
    
    ;; Update operator report count
    (map-set operator-permissions 
      { operator: tx-sender } 
      { authorized: true, reports-count: (+ (get reports-count operator-data) u1) }
    )
    
    (ok report-id)
  )
)

;; Update daily weather summary
(define-public (update-daily-summary 
  (date uint)
  (location (string-ascii 50))
  (total-reports uint)
  (avg-temperature uint)
  (total-precipitation uint)
  (max-wind-speed-value uint)
  (avg-humidity uint)
)
  (let (
    (operator-data (default-to { authorized: false, reports-count: u0 } 
                   (map-get? operator-permissions { operator: tx-sender })))
    (is-suitable (and 
      (and (>= avg-temperature min-temp) (<= avg-temperature max-temp))
      (and (<= total-precipitation max-precipitation) (<= max-wind-speed-value max-wind-speed))
      (<= avg-humidity max-humidity)
    ))
  )
    (asserts! (get authorized operator-data) err-owner-only)
    
    (map-set daily-weather-summary
      { date: date, location: location }
      {
        total-reports: total-reports,
        avg-temperature: avg-temperature,
        total-precipitation: total-precipitation,
        max-wind-speed: max-wind-speed-value,
        avg-humidity: avg-humidity,
        construction-suitable: is-suitable
      }
    )
    
    (ok is-suitable)
  )
)

;; Read Only Functions

;; Get weather report by ID
(define-read-only (get-weather-report (report-id uint))
  (map-get? weather-reports { report-id: report-id })
)

;; Get daily weather summary
(define-read-only (get-daily-summary (date uint) (location (string-ascii 50)))
  (map-get? daily-weather-summary { date: date, location: location })
)

;; Check if weather conditions are suitable for construction
(define-read-only (is-construction-suitable 
  (temperature uint)
  (precipitation uint)
  (wind-speed uint)
  (humidity uint)
)
  (and 
    (and (>= temperature min-temp) (<= temperature max-temp))
    (and (<= precipitation max-precipitation) (<= wind-speed max-wind-speed))
    (<= humidity max-humidity)
  )
)

;; Get operator authorization status
(define-read-only (is-operator-authorized (operator principal))
  (default-to false (get authorized (map-get? operator-permissions { operator: operator })))
)

;; Get total weather reports count
(define-read-only (get-total-reports)
  (var-get weather-report-counter)
)

;; Get total unsuitable construction days
(define-read-only (get-total-unsuitable-days)
  (var-get total-unsuitable-days)
)

;; Get weather thresholds
(define-read-only (get-weather-thresholds)
  {
    min-temp: min-temp,
    max-temp: max-temp,
    max-precipitation: max-precipitation,
    max-wind-speed: max-wind-speed,
    max-humidity: max-humidity
  }
)

;; Get all authorized operators
(define-read-only (get-oracle-operators)
  (var-get oracle-operators)
)

;; Get contract owner
(define-read-only (get-contract-owner)
  contract-owner
)

