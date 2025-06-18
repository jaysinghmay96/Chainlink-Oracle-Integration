(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_INVALID_PRICE (err u101))
(define-constant ERR_ORACLE_NOT_FOUND (err u102))
(define-constant ERR_STALE_DATA (err u103))
(define-constant ERR_INSUFFICIENT_FUNDS (err u104))
(define-constant ERR_INVALID_THRESHOLD (err u105))

(define-data-var contract-owner principal CONTRACT_OWNER)
(define-data-var price-threshold uint u100000000)
(define-data-var oracle-fee uint u1000000)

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
    oracle-fee: (var-get oracle-fee)
  }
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