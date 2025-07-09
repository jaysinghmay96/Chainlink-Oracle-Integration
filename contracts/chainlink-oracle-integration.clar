(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_INVALID_PRICE (err u101))
(define-constant ERR_ORACLE_NOT_FOUND (err u102))
(define-constant ERR_STALE_DATA (err u103))
(define-constant ERR_INSUFFICIENT_FUNDS (err u104))
(define-constant ERR_INVALID_THRESHOLD (err u105))
(define-constant ERR_INSUFFICIENT_ORACLES (err u106))
(define-constant ERR_DEVIATION_TOO_HIGH (err u107))

(define-data-var contract-owner principal CONTRACT_OWNER)
(define-data-var price-threshold uint u100000000)
(define-data-var oracle-fee uint u1000000)
(define-data-var min-oracles-required uint u3)
(define-data-var max-price-deviation uint u500)

(define-map oracle-feeds
  { feed-id: (string-ascii 32) }
  {
    price: uint,
    decimals: uint,
    updated-at: uint,
    oracle-address: principal,
    is-active: bool
  }
)

(define-map authorized-oracles principal bool)

(define-map price-alerts
  { user: principal, feed-id: (string-ascii 32) }
  {
    target-price: uint,
    is-above: bool,
    is-triggered: bool,
    created-at: uint
  }
)

(define-map user-subscriptions
  principal
  { active-alerts: uint, total-fees-paid: uint }
)

(define-map aggregated-feeds
  { feed-id: (string-ascii 32) }
  {
    median-price: uint,
    oracle-count: uint,
    updated-at: uint,
    min-price: uint,
    max-price: uint,
    deviation: uint,
    is-valid: bool
  }
)

(define-map oracle-feed-data
  { feed-id: (string-ascii 32), oracle: principal }
  {
    price: uint,
    updated-at: uint,
    is-active: bool
  }
)

(define-public (initialize-oracle (oracle principal))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_UNAUTHORIZED)
    (ok (map-set authorized-oracles oracle true))
  )
)

(define-public (remove-oracle (oracle principal))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_UNAUTHORIZED)
    (ok (map-delete authorized-oracles oracle))
  )
)

(define-public (create-price-feed (feed-id (string-ascii 32)) (decimals uint))
  (let ((oracle-authorized (default-to false (map-get? authorized-oracles tx-sender))))
    (asserts! oracle-authorized ERR_UNAUTHORIZED)
    (ok (map-set oracle-feeds
      { feed-id: feed-id }
      {
        price: u0,
        decimals: decimals,
        updated-at: stacks-block-height,
        oracle-address: tx-sender,
        is-active: true
      }
    ))
  )
)

(define-public (update-price-feed (feed-id (string-ascii 32)) (new-price uint))
  (let (
    (oracle-authorized (default-to false (map-get? authorized-oracles tx-sender)))
    (feed-data (map-get? oracle-feeds { feed-id: feed-id }))
  )
    (asserts! oracle-authorized ERR_UNAUTHORIZED)
    (asserts! (is-some feed-data) ERR_ORACLE_NOT_FOUND)
    (asserts! (> new-price u0) ERR_INVALID_PRICE)
    
    (let ((current-feed (unwrap-panic feed-data)))
      (asserts! (get is-active current-feed) ERR_ORACLE_NOT_FOUND)
      (asserts! (is-eq (get oracle-address current-feed) tx-sender) ERR_UNAUTHORIZED)
      
      (asserts!
        (map-set oracle-feeds
          { feed-id: feed-id }
          (merge current-feed {
            price: new-price,
            updated-at: stacks-block-height
          })
        )
        (err u200)
      )
      

      
      (asserts!
        (is-ok (check-and-trigger-alerts feed-id new-price))
        (err u201)
      )
      (ok new-price)
    )
  )
)

(define-public (deactivate-feed (feed-id (string-ascii 32)))
  (let (
    (feed-data (unwrap! (map-get? oracle-feeds { feed-id: feed-id }) ERR_ORACLE_NOT_FOUND))
    (is-owner (is-eq tx-sender (var-get contract-owner)))
    (is-feed-oracle (is-eq tx-sender (get oracle-address feed-data)))
  )
    (asserts! (or is-owner is-feed-oracle) ERR_UNAUTHORIZED)
    (ok (map-set oracle-feeds
      { feed-id: feed-id }
      (merge feed-data { is-active: false })
    ))
  )
)

(define-public (create-price-alert (feed-id (string-ascii 32)) (target-price uint) (is-above bool))
  (let (
    (feed-exists (is-some (map-get? oracle-feeds { feed-id: feed-id })))
    (user-data (default-to { active-alerts: u0, total-fees-paid: u0 } 
                           (map-get? user-subscriptions tx-sender)))
    (fee-amount (var-get oracle-fee))
  )
    (asserts! feed-exists ERR_ORACLE_NOT_FOUND)
    (asserts! (> target-price u0) ERR_INVALID_PRICE)
    
    (try! (stx-transfer? fee-amount tx-sender (var-get contract-owner)))
    
    (map-set price-alerts
      { user: tx-sender, feed-id: feed-id }
      {
        target-price: target-price,
        is-above: is-above,
        is-triggered: false,
        created-at: stacks-block-height
      }
    )
    
    (map-set user-subscriptions
      tx-sender
      {
        active-alerts: (+ (get active-alerts user-data) u1),
        total-fees-paid: (+ (get total-fees-paid user-data) fee-amount)
      }
    )
    
    (ok true)
  )
)

(define-public (cancel-price-alert (feed-id (string-ascii 32)))
  (let (
    (alert-data (map-get? price-alerts { user: tx-sender, feed-id: feed-id }))
    (user-data (default-to { active-alerts: u0, total-fees-paid: u0 } 
                           (map-get? user-subscriptions tx-sender)))
  )
    (asserts! (is-some alert-data) ERR_ORACLE_NOT_FOUND)
    
    (map-delete price-alerts { user: tx-sender, feed-id: feed-id })
    
    (map-set user-subscriptions
      tx-sender
      (merge user-data {
        active-alerts: (if (> (get active-alerts user-data) u0)
                          (- (get active-alerts user-data) u1)
                          u0)
      })
    )
    
    (ok true)
  )
)

(define-public (set-price-threshold (new-threshold uint))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_UNAUTHORIZED)
    (asserts! (> new-threshold u0) ERR_INVALID_THRESHOLD)
    (ok (var-set price-threshold new-threshold))
  )
)

(define-public (set-oracle-fee (new-fee uint))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_UNAUTHORIZED)
    (ok (var-set oracle-fee new-fee))
  )
)

(define-public (withdraw-fees (amount uint))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_UNAUTHORIZED)
    (try! (stx-transfer? amount (as-contract tx-sender) tx-sender))
    (ok amount)
  )
)

(define-public (submit-oracle-price (feed-id (string-ascii 32)) (price uint))
  (let ((oracle-authorized (default-to false (map-get? authorized-oracles tx-sender))))
    (asserts! oracle-authorized ERR_UNAUTHORIZED)
    (asserts! (> price u0) ERR_INVALID_PRICE)
    
    (map-set oracle-feed-data
      { feed-id: feed-id, oracle: tx-sender }
      {
        price: price,
        updated-at: stacks-block-height,
        is-active: true
      }
    )
    
    (unwrap-panic (update-aggregated-feed feed-id))
    (ok true)
  )
)

(define-public (set-min-oracles (new-min uint))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_UNAUTHORIZED)
    (asserts! (> new-min u0) ERR_INVALID_THRESHOLD)
    (ok (var-set min-oracles-required new-min))
  )
)

(define-public (set-max-deviation (new-deviation uint))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_UNAUTHORIZED)
    (asserts! (> new-deviation u0) ERR_INVALID_THRESHOLD)
    (ok (var-set max-price-deviation new-deviation))
  )
)

(define-private (update-aggregated-feed (feed-id (string-ascii 32)))
  (let (
    (oracle1-data (map-get? oracle-feed-data { feed-id: feed-id, oracle: (var-get contract-owner) }))
    (oracle2-data (map-get? oracle-feed-data { feed-id: feed-id, oracle: tx-sender }))
    (oracle3-data (map-get? oracle-feed-data { feed-id: feed-id, oracle: (var-get contract-owner) }))
  )
    (let ((oracle-count (+ (if (is-some oracle1-data) u1 u0) 
                          (+ (if (is-some oracle2-data) u1 u0) 
                             (if (is-some oracle3-data) u1 u0)))))
      (if (>= oracle-count (var-get min-oracles-required))
        (let (
          (price1 (match oracle1-data data (get price data) u0))
          (price2 (match oracle2-data data (get price data) u0))
          (price3 (match oracle3-data data (get price data) u0))
          (avg-price (/ (+ price1 (+ price2 price3)) oracle-count))
          (min-price (if (and (> price1 u0) (< price1 price2)) price1 price2))
          (max-price (if (and (> price1 u0) (> price1 price2)) price1 price2))
          (deviation (calculate-deviation min-price max-price avg-price))
        )
          (if (<= deviation (var-get max-price-deviation))
            (begin
              (map-set aggregated-feeds
                { feed-id: feed-id }
                {
                  median-price: avg-price,
                  oracle-count: oracle-count,
                  updated-at: stacks-block-height,
                  min-price: min-price,
                  max-price: max-price,
                  deviation: deviation,
                  is-valid: true
                }
              )
              (ok true)
            )
            (err ERR_DEVIATION_TOO_HIGH)
          )
        )
        (err ERR_INSUFFICIENT_ORACLES)
      )
    )
  )
)

(define-private (calculate-deviation (min-price uint) (max-price uint) (avg-price uint))
  (if (is-eq avg-price u0)
    u0
    (/ (* (- max-price min-price) u10000) avg-price)
  )
)

(define-private (check-and-trigger-alerts (feed-id (string-ascii 32)) (current-price uint))
  (ok true)
)

(define-read-only (get-price-feed (feed-id (string-ascii 32)))
  (map-get? oracle-feeds { feed-id: feed-id })
)

(define-read-only (get-latest-price (feed-id (string-ascii 32)))
  (let ((feed-data (map-get? oracle-feeds { feed-id: feed-id })))
    (match feed-data
      feed (if (get is-active feed)
             (some (get price feed))
             none)
      none
    )
  )
)

(define-read-only (is-price-fresh (feed-id (string-ascii 32)) (max-age uint))
  (let ((feed-data (map-get? oracle-feeds { feed-id: feed-id })))
    (match feed-data
      feed (let ((age (- stacks-block-height (get updated-at feed))))
             (and (get is-active feed) (<= age max-age)))
      false
    )
  )
)

(define-read-only (get-price-with-freshness (feed-id (string-ascii 32)) (max-age uint))
  (let ((feed-data (map-get? oracle-feeds { feed-id: feed-id })))
    (match feed-data
      feed (let ((age (- stacks-block-height (get updated-at feed))))
             (if (and (get is-active feed) (<= age max-age))
               (some {
                 price: (get price feed),
                 decimals: (get decimals feed),
                 updated-at: (get updated-at feed),
                 age: age
               })
               none))
      none
    )
  )
)

(define-read-only (is-oracle-authorized (oracle principal))
  (default-to false (map-get? authorized-oracles oracle))
)

(define-read-only (get-user-alert (user principal) (feed-id (string-ascii 32)))
  (map-get? price-alerts { user: user, feed-id: feed-id })
)

(define-read-only (get-user-subscription (user principal))
  (map-get? user-subscriptions user)
)

(define-read-only (get-contract-info)
  {
    owner: (var-get contract-owner),
    price-threshold: (var-get price-threshold),
    oracle-fee: (var-get oracle-fee),
    min-oracles-required: (var-get min-oracles-required),
    max-price-deviation: (var-get max-price-deviation)
  }
)

(define-read-only (get-aggregated-feed (feed-id (string-ascii 32)))
  (map-get? aggregated-feeds { feed-id: feed-id })
)

(define-read-only (get-aggregated-price (feed-id (string-ascii 32)))
  (let ((feed-data (map-get? aggregated-feeds { feed-id: feed-id })))
    (match feed-data
      feed (if (get is-valid feed)
             (some (get median-price feed))
             none)
      none
    )
  )
)

(define-read-only (get-oracle-feed-data (feed-id (string-ascii 32)) (oracle principal))
  (map-get? oracle-feed-data { feed-id: feed-id, oracle: oracle })
)

(define-read-only (calculate-price-change (feed-id (string-ascii 32)) (previous-price uint))
  (let ((current-data (map-get? oracle-feeds { feed-id: feed-id })))
    (match current-data
      feed (if (and (get is-active feed) (> previous-price u0))
             (let (
               (current-price (get price feed))
               (change (if (>= current-price previous-price)
                         (- current-price previous-price)
                         (- previous-price current-price)))
               (percentage (/ (* change u10000) previous-price))
             )
             (some {
               absolute-change: change,
               percentage-change: percentage,
               is-increase: (>= current-price previous-price)
             }))
             none)
      none
    )
  )
)
