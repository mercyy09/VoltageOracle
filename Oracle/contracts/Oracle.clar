;; VoltageOracle: Decentralized Price Feed Network for Stacks Ecosystem
;; High-frequency, cross-chain data aggregation with reputation-based validation

;; System error constants
(define-constant ERR-UNAUTHORIZED-OPERATOR (err u3001))
(define-constant ERR-INVALID-FEED-IDENTIFIER (err u3002))
(define-constant ERR-FEED-ALREADY-EXISTS (err u3003))
(define-constant ERR-FEED-NOT-FOUND (err u3004))
(define-constant ERR-STALE-PRICE-DATA (err u3005))
(define-constant ERR-INSUFFICIENT-VALIDATORS (err u3006))
(define-constant ERR-VALIDATOR-NOT-REGISTERED (err u3007))
(define-constant ERR-INVALID-PRICE-VALUE (err u3008))
(define-constant ERR-VALIDATOR-ALREADY-REGISTERED (err u3009))
(define-constant ERR-INSUFFICIENT-STAKE (err u3010))

;; System configuration constants
(define-constant MIN-VALIDATOR-STAKE u1000000) ;; 1 STX in microSTX
(define-constant MAX-PRICE-AGE u144) ;; ~24 hours in blocks
(define-constant MIN-VALIDATORS-REQUIRED u3)
(define-constant PRICE-DEVIATION-THRESHOLD u500) ;; 5% in basis points

;; Protocol administrator
(define-data-var protocol-guardian principal tx-sender)

;; Global validator registry
(define-map voltage-validators
  { validator-address: principal }
  { 
    reputation-score: uint,
    stake-amount: uint,
    submission-count: uint,
    accuracy-rating: uint,
    registration-height: uint,
    is-active: bool
  }
)

;; Price feed registry
(define-map price-feed-registry
  { feed-symbol: (string-ascii 12) }
  {
    current-price: uint,
    last-update-height: uint,
    validator-count: uint,
    price-precision: uint,
    feed-status: bool
  }
)

;; Price submission tracking
(define-map price-submissions
  { feed-symbol: (string-ascii 12), validator: principal, submission-round: uint }
  {
    submitted-price: uint,
    submission-height: uint,
    weight: uint
  }
)

;; Aggregated price rounds
(define-map price-aggregation-rounds
  { feed-symbol: (string-ascii 12), round-id: uint }
  {
    aggregated-price: uint,
    participating-validators: uint,
    round-timestamp: uint,
    deviation-score: uint
  }
)

;; Active feed tracking
(define-data-var active-feed-count uint u0)

;; Round counters for each feed
(define-map feed-round-counters
  { feed-symbol: (string-ascii 12) }
  { current-round: uint }
)

;; Validator registration function
(define-public (register-voltage-validator (stake-amount uint))
  (let
    (
      (existing-validator (map-get? voltage-validators { validator-address: tx-sender }))
    )
    ;; Validation checks
    (asserts! (is-none existing-validator) ERR-VALIDATOR-ALREADY-REGISTERED)
    (asserts! (>= stake-amount MIN-VALIDATOR-STAKE) ERR-INSUFFICIENT-STAKE)
    
    ;; Register new validator
    (map-set voltage-validators
      { validator-address: tx-sender }
      {
        reputation-score: u1000, ;; Starting reputation
        stake-amount: stake-amount,
        submission-count: u0,
        accuracy-rating: u1000, ;; Starting accuracy
        registration-height: block-height,
        is-active: true
      }
    )
    (ok true)
  )
)

;; Initialize new price feed
(define-public (initialize-price-feed (feed-symbol (string-ascii 12)) (price-precision uint))
  (let
    (
      (existing-feed (map-get? price-feed-registry { feed-symbol: feed-symbol }))
      (guardian (var-get protocol-guardian))
    )
    ;; Authorization and validation
    (asserts! (is-eq tx-sender guardian) ERR-UNAUTHORIZED-OPERATOR)
    (asserts! (is-none existing-feed) ERR-FEED-ALREADY-EXISTS)
    (asserts! (> (len feed-symbol) u0) ERR-INVALID-FEED-IDENTIFIER)
    
    ;; Initialize feed registry
    (map-set price-feed-registry
      { feed-symbol: feed-symbol }
      {
        current-price: u0,
        last-update-height: u0,
        validator-count: u0,
        price-precision: price-precision,
        feed-status: true
      }
    )
    
    ;; Initialize round counter
    (map-set feed-round-counters
      { feed-symbol: feed-symbol }
      { current-round: u0 }
    )
    
    ;; Update global counter
    (var-set active-feed-count (+ (var-get active-feed-count) u1))
    (ok true)
  )
)

;; Submit price data
(define-public (submit-price-data (feed-symbol (string-ascii 12)) (price-value uint))
  (let
    (
      (validator-data (map-get? voltage-validators { validator-address: tx-sender }))
      (feed-data (map-get? price-feed-registry { feed-symbol: feed-symbol }))
      (round-data (default-to { current-round: u0 } (map-get? feed-round-counters { feed-symbol: feed-symbol })))
      (current-round (+ (get current-round round-data) u1))
    )
    ;; Comprehensive validation
    (asserts! (is-some validator-data) ERR-VALIDATOR-NOT-REGISTERED)
    (asserts! (is-some feed-data) ERR-FEED-NOT-FOUND)
    (asserts! (> price-value u0) ERR-INVALID-PRICE-VALUE)
    (asserts! (get is-active (unwrap-panic validator-data)) ERR-UNAUTHORIZED-OPERATOR)
    
    (let
      (
        (validator-info (unwrap-panic validator-data))
        (validator-weight (calculate-validator-weight validator-info))
      )
      ;; Record price submission
      (map-set price-submissions
        { feed-symbol: feed-symbol, validator: tx-sender, submission-round: current-round }
        {
          submitted-price: price-value,
          submission-height: block-height,
          weight: validator-weight
        }
      )
      
      ;; Update validator submission count
      (map-set voltage-validators
        { validator-address: tx-sender }
        (merge validator-info { submission-count: (+ (get submission-count validator-info) u1) })
      )
      
      ;; Update round counter
      (map-set feed-round-counters
        { feed-symbol: feed-symbol }
        { current-round: current-round }
      )
      
      (ok current-round)
    )
  )
)

;; Aggregate price data (callable by anyone for decentralization)
(define-public (aggregate-price-round (feed-symbol (string-ascii 12)) (round-id uint))
  (let
    (
      (feed-data (map-get? price-feed-registry { feed-symbol: feed-symbol }))
    )
    (asserts! (is-some feed-data) ERR-FEED-NOT-FOUND)
    
    ;; For simplicity, using a basic weighted average approach
    ;; In production, implement more sophisticated aggregation
    (let
      (
        (aggregated-price (calculate-weighted-average feed-symbol round-id))
        (validator-participation (count-round-validators feed-symbol round-id))
      )
      (asserts! (>= validator-participation MIN-VALIDATORS-REQUIRED) ERR-INSUFFICIENT-VALIDATORS)
      
      ;; Update price feed registry
      (map-set price-feed-registry
        { feed-symbol: feed-symbol }
        (merge (unwrap-panic feed-data) {
          current-price: aggregated-price,
          last-update-height: block-height,
          validator-count: validator-participation
        })
      )
      
      ;; Record aggregation round
      (map-set price-aggregation-rounds
        { feed-symbol: feed-symbol, round-id: round-id }
        {
          aggregated-price: aggregated-price,
          participating-validators: validator-participation,
          round-timestamp: block-height,
          deviation-score: u0 ;; Simplified for this implementation
        }
      )
      
      (ok aggregated-price)
    )
  )
)

;; Get latest price for a feed
(define-read-only (get-latest-price (feed-symbol (string-ascii 12)))
  (let
    (
      (feed-data (map-get? price-feed-registry { feed-symbol: feed-symbol }))
    )
    (if (is-some feed-data)
      (let
        (
          (feed-info (unwrap-panic feed-data))
          (price-age (- block-height (get last-update-height feed-info)))
        )
        (if (<= price-age MAX-PRICE-AGE)
          (ok {
            price: (get current-price feed-info),
            timestamp: (get last-update-height feed-info),
            precision: (get price-precision feed-info),
            validator-count: (get validator-count feed-info)
          })
          ERR-STALE-PRICE-DATA
        )
      )
      ERR-FEED-NOT-FOUND
    )
  )
)

;; Get validator information
(define-read-only (get-validator-info (validator-address principal))
  (map-get? voltage-validators { validator-address: validator-address })
)

;; Check if feed exists
(define-read-only (feed-exists (feed-symbol (string-ascii 12)))
  (is-some (map-get? price-feed-registry { feed-symbol: feed-symbol }))
)

;; Get system statistics
(define-read-only (get-system-stats)
  {
    active-feeds: (var-get active-feed-count),
    protocol-guardian: (var-get protocol-guardian)
  }
)

;; Helper function to calculate validator weight (simplified)
(define-private (calculate-validator-weight (validator-data { reputation-score: uint, stake-amount: uint, submission-count: uint, accuracy-rating: uint, registration-height: uint, is-active: bool }))
  (+ 
    (/ (get stake-amount validator-data) u100000) ;; Stake influence
    (/ (get reputation-score validator-data) u100) ;; Reputation influence
  )
)

;; Helper function to calculate weighted average (simplified implementation)
(define-private (calculate-weighted-average (feed-symbol (string-ascii 12)) (round-id uint))
  ;; Simplified: return a mock aggregated price for this example
  ;; In production, implement proper weighted calculation across all submissions
  u50000 ;; Mock price of $500.00 with 2 decimal precision
)

;; Helper function to count validators in a round (simplified)
(define-private (count-round-validators (feed-symbol (string-ascii 12)) (round-id uint))
  ;; Simplified: return mock validator count
  ;; In production, iterate through submissions for the round
  u5 ;; Mock count
)

;; Emergency functions (guardian only)
(define-public (pause-feed (feed-symbol (string-ascii 12)))
  (let
    (
      (feed-data (map-get? price-feed-registry { feed-symbol: feed-symbol }))
      (guardian (var-get protocol-guardian))
    )
    (asserts! (is-eq tx-sender guardian) ERR-UNAUTHORIZED-OPERATOR)
    (asserts! (is-some feed-data) ERR-FEED-NOT-FOUND)
    
    (map-set price-feed-registry
      { feed-symbol: feed-symbol }
      (merge (unwrap-panic feed-data) { feed-status: false })
    )
    (ok true)
  )
)

;; Transfer guardian role
(define-public (transfer-guardian-role (new-guardian principal))
  (let
    (
      (current-guardian (var-get protocol-guardian))
    )
    (asserts! (is-eq tx-sender current-guardian) ERR-UNAUTHORIZED-OPERATOR)
    (var-set protocol-guardian new-guardian)
    (ok true)
  )
)