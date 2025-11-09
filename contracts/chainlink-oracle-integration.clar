(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_INVALID_PRICE (err u101))
(define-constant ERR_ORACLE_NOT_FOUND (err u102))
(define-constant ERR_STALE_DATA (err u103))
(define-constant ERR_INSUFFICIENT_FUNDS (err u104))
(define-constant ERR_INVALID_THRESHOLD (err u105))
(define-constant ERR_INSUFFICIENT_ORACLES (err u106))
(define-constant ERR_DEVIATION_TOO_HIGH (err u107))
(define-constant ERR_INVALID_PERIOD (err u108))
(define-constant ERR_ORACLE_NOT_ACTIVE (err u109))
(define-constant ERR_CIRCUIT_BREAKER_ACTIVE (err u110))
(define-constant ERR_VOLATILITY_TOO_HIGH (err u111))

(define-constant ERR_NO_PENDING_OWNER (err u112))
(define-constant ERR_NOT_PENDING_OWNER (err u113))

(define-data-var contract-owner principal CONTRACT_OWNER)
(define-data-var pending-owner (optional principal) none)
(define-data-var price-threshold uint u100000000)
(define-data-var oracle-fee uint u1000000)
(define-data-var min-oracles-required uint u3)
(define-data-var max-price-deviation uint u500)
(define-data-var twap-window uint u100)
(define-data-var reputation-decay-rate uint u10)
(define-data-var volatility-threshold uint u2000)
(define-data-var circuit-breaker-cooldown uint u50)
(define-data-var emergency-pause bool false)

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

(define-map twap-data
  { feed-id: (string-ascii 32) }
  {
    cumulative-price: uint,
    last-price: uint,
    last-updated: uint,
    total-weight: uint,
    twap-price: uint
  }
)

(define-map price-snapshots
  { feed-id: (string-ascii 32), timestamp: uint }
  {
    price: uint,
    block-height: uint
  }
)

(define-map oracle-reputation
  principal
  {
    total-submissions: uint,
    accurate-submissions: uint,
    response-time-sum: uint,
    last-active: uint,
    reputation-score: uint,
    consecutive-failures: uint
  }
)

(define-map feed-oracle-performance
  { feed-id: (string-ascii 32), oracle: principal }
  {
    submissions: uint,
    accuracy-rating: uint,
    average-response-time: uint,
    last-submission: uint
  }
)

(define-map circuit-breaker-status
  { feed-id: (string-ascii 32) }
  {
    is-active: bool,
    triggered-at: uint,
    trigger-price: uint,
    previous-price: uint,
    volatility-percentage: uint,
    cooldown-until: uint
  }
)

(define-map volatility-history
  { feed-id: (string-ascii 32), block: uint }
  {
    price-change: uint,
    percentage: uint,
    was-triggered: bool
  }
)

(define-public (initialize-oracle (oracle principal))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_UNAUTHORIZED)
    
    (map-set authorized-oracles oracle true)
    
    (map-set oracle-reputation
      oracle
      {
        total-submissions: u0,
        accurate-submissions: u0,
        response-time-sum: u0,
        last-active: stacks-block-height,
        reputation-score: u5000,
        consecutive-failures: u0
      }
    )
    
    (ok true)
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
    
    (asserts! (is-ok (check-circuit-breaker feed-id new-price)) (unwrap-err-panic (check-circuit-breaker feed-id new-price)))
    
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
      
      (unwrap-panic (update-twap feed-id new-price))
      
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
    
    (let ((is-accurate (evaluate-price-accuracy tx-sender feed-id price)))
      (unwrap-panic (update-oracle-reputation tx-sender feed-id is-accurate))
    )
    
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

(define-public (initialize-twap (feed-id (string-ascii 32)) (initial-price uint))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_UNAUTHORIZED)
    (asserts! (> initial-price u0) ERR_INVALID_PRICE)
    
    (map-set twap-data
      { feed-id: feed-id }
      {
        cumulative-price: u0,
        last-price: initial-price,
        last-updated: stacks-block-height,
        total-weight: u0,
        twap-price: initial-price
      }
    )
    
    (map-set price-snapshots
      { feed-id: feed-id, timestamp: stacks-block-height }
      {
        price: initial-price,
        block-height: stacks-block-height
      }
    )
    
    (ok true)
  )
)

(define-public (set-twap-window (new-window uint))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_UNAUTHORIZED)
    (asserts! (> new-window u0) ERR_INVALID_PERIOD)
    (ok (var-set twap-window new-window))
  )
)

(define-private (update-twap (feed-id (string-ascii 32)) (new-price uint))
  (let (
    (current-twap (default-to 
      { cumulative-price: u0, last-price: new-price, last-updated: stacks-block-height, total-weight: u0, twap-price: new-price }
      (map-get? twap-data { feed-id: feed-id })))
    (time-elapsed (- stacks-block-height (get last-updated current-twap)))
    (window-size (var-get twap-window))
  )
    (if (> time-elapsed u0)
      (let (
        (weight (if (> time-elapsed window-size) window-size time-elapsed))
        (weighted-price (* (get last-price current-twap) weight))
        (new-cumulative (+ (get cumulative-price current-twap) weighted-price))
        (new-total-weight (+ (get total-weight current-twap) weight))
        (calculated-twap (if (> new-total-weight u0) (/ new-cumulative new-total-weight) new-price))
      )
        (begin
          (map-set twap-data
            { feed-id: feed-id }
            {
              cumulative-price: new-cumulative,
              last-price: new-price,
              last-updated: stacks-block-height,
              total-weight: new-total-weight,
              twap-price: calculated-twap
            }
          )
          
          (map-set price-snapshots
            { feed-id: feed-id, timestamp: stacks-block-height }
            {
              price: new-price,
              block-height: stacks-block-height
            }
          )
          
          (ok calculated-twap)
        )
      )
      (begin
        (map-set twap-data
          { feed-id: feed-id }
          (merge current-twap { last-price: new-price })
        )
        (ok (get twap-price current-twap))
      )
    )
  )
)

(define-public (set-volatility-threshold (new-threshold uint))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_UNAUTHORIZED)
    (asserts! (> new-threshold u0) ERR_INVALID_THRESHOLD)
    (ok (var-set volatility-threshold new-threshold))
  )
)

(define-public (set-circuit-breaker-cooldown (new-cooldown uint))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_UNAUTHORIZED)
    (asserts! (> new-cooldown u0) ERR_INVALID_PERIOD)
    (ok (var-set circuit-breaker-cooldown new-cooldown))
  )
)

(define-public (emergency-pause-toggle)
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_UNAUTHORIZED)
    (ok (var-set emergency-pause (not (var-get emergency-pause))))
  )
)

(define-public (reset-circuit-breaker (feed-id (string-ascii 32)))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_UNAUTHORIZED)
    
    (map-set circuit-breaker-status
      { feed-id: feed-id }
      {
        is-active: false,
        triggered-at: u0,
        trigger-price: u0,
        previous-price: u0,
        volatility-percentage: u0,
        cooldown-until: u0
      }
    )
    
    (ok true)
  )
)

(define-private (check-circuit-breaker (feed-id (string-ascii 32)) (new-price uint))
  (let (
    (current-feed (map-get? oracle-feeds { feed-id: feed-id }))
    (breaker-status (default-to 
      { is-active: false, triggered-at: u0, trigger-price: u0, previous-price: u0, volatility-percentage: u0, cooldown-until: u0 }
      (map-get? circuit-breaker-status { feed-id: feed-id })))
    (is-paused (var-get emergency-pause))
  )
    (if is-paused
      (err ERR_CIRCUIT_BREAKER_ACTIVE)
      (match current-feed
        feed (let (
          (current-price (get price feed))
          (is-breaker-active (get is-active breaker-status))
          (cooldown-end (get cooldown-until breaker-status))
        )
          (if (and is-breaker-active (< stacks-block-height cooldown-end))
            (err ERR_CIRCUIT_BREAKER_ACTIVE)
            (let (
              (price-diff (if (>= new-price current-price)
                            (- new-price current-price)
                            (- current-price new-price)))
              (volatility-pct (if (> current-price u0) (/ (* price-diff u10000) current-price) u0))
              (threshold (var-get volatility-threshold))
            )
              (if (> volatility-pct threshold)
                (begin
                  (map-set circuit-breaker-status
                    { feed-id: feed-id }
                    {
                      is-active: true,
                      triggered-at: stacks-block-height,
                      trigger-price: new-price,
                      previous-price: current-price,
                      volatility-percentage: volatility-pct,
                      cooldown-until: (+ stacks-block-height (var-get circuit-breaker-cooldown))
                    }
                  )
                  
                  (map-set volatility-history
                    { feed-id: feed-id, block: stacks-block-height }
                    {
                      price-change: price-diff,
                      percentage: volatility-pct,
                      was-triggered: true
                    }
                  )
                  
                  (err ERR_VOLATILITY_TOO_HIGH)
                )
                (begin
                  (map-set volatility-history
                    { feed-id: feed-id, block: stacks-block-height }
                    {
                      price-change: price-diff,
                      percentage: volatility-pct,
                      was-triggered: false
                    }
                  )
                  (ok true)
                )
              )
            )
          )
        )
        (ok true)
      )
    )
  )
)

(define-public (set-reputation-decay-rate (new-rate uint))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_UNAUTHORIZED)
    (asserts! (> new-rate u0) ERR_INVALID_THRESHOLD)
    (ok (var-set reputation-decay-rate new-rate))
  )
)

(define-private (update-oracle-reputation (oracle principal) (feed-id (string-ascii 32)) (is-accurate bool))
  (let (
    (current-rep (default-to 
      { total-submissions: u0, accurate-submissions: u0, response-time-sum: u0, last-active: stacks-block-height, reputation-score: u5000, consecutive-failures: u0 }
      (map-get? oracle-reputation oracle)))
    (current-perf (default-to
      { submissions: u0, accuracy-rating: u5000, average-response-time: u50, last-submission: stacks-block-height }
      (map-get? feed-oracle-performance { feed-id: feed-id, oracle: oracle })))
    (new-total (+ (get total-submissions current-rep) u1))
    (new-accurate (if is-accurate (+ (get accurate-submissions current-rep) u1) (get accurate-submissions current-rep)))
    (accuracy-score (if (> new-total u0) (/ (* new-accurate u10000) new-total) u0))
    (new-failures (if is-accurate u0 (+ (get consecutive-failures current-rep) u1)))
    (reputation-adjustment (if is-accurate u100 (- u0 u200)))
    (new-score (+ (get reputation-score current-rep) reputation-adjustment))
    (clamped-score (if (> new-score u10000) u10000 (if (< new-score u0) u0 new-score)))
  )
    (begin
      (map-set oracle-reputation
        oracle
        {
          total-submissions: new-total,
          accurate-submissions: new-accurate,
          response-time-sum: (+ (get response-time-sum current-rep) u50),
          last-active: stacks-block-height,
          reputation-score: clamped-score,
          consecutive-failures: new-failures
        }
      )
      
      (map-set feed-oracle-performance
        { feed-id: feed-id, oracle: oracle }
        {
          submissions: (+ (get submissions current-perf) u1),
          accuracy-rating: accuracy-score,
          average-response-time: u50,
          last-submission: stacks-block-height
        }
      )
      
      (ok clamped-score)
    )
  )
)

(define-private (evaluate-price-accuracy (oracle principal) (feed-id (string-ascii 32)) (submitted-price uint))
  (let (
    (aggregated (map-get? aggregated-feeds { feed-id: feed-id }))
    (deviation-threshold (var-get max-price-deviation))
  )
    (match aggregated
      agg-data (let (
        (median-price (get median-price agg-data))
        (price-diff (if (>= submitted-price median-price) 
                      (- submitted-price median-price)
                      (- median-price submitted-price)))
        (deviation-pct (if (> median-price u0) (/ (* price-diff u10000) median-price) u0))
      )
        (<= deviation-pct deviation-threshold)
      )
      true
    )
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

(define-public (transfer-ownership (new-owner principal))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_UNAUTHORIZED)
    (var-set pending-owner (some new-owner))
    (ok true)
  )
)

(define-public (accept-ownership)
  (let ((p (var-get pending-owner)))
    (match p
      new-owner (begin
        (asserts! (is-eq tx-sender new-owner) ERR_NOT_PENDING_OWNER)
        (var-set contract-owner new-owner)
        (var-set pending-owner none)
        (ok true))
      ERR_NO_PENDING_OWNER
    )
  )
)

(define-read-only (get-owner)
  (var-get contract-owner)
)

(define-read-only (get-pending-owner)
  (var-get pending-owner)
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

(define-read-only (get-twap-data (feed-id (string-ascii 32)))
  (map-get? twap-data { feed-id: feed-id })
)

(define-read-only (get-twap-price (feed-id (string-ascii 32)))
  (let ((twap-info (map-get? twap-data { feed-id: feed-id })))
    (match twap-info
      data (some (get twap-price data))
      none
    )
  )
)

(define-read-only (get-price-snapshot (feed-id (string-ascii 32)) (timestamp uint))
  (map-get? price-snapshots { feed-id: feed-id, timestamp: timestamp })
)

(define-read-only (get-twap-config)
  {
    twap-window: (var-get twap-window)
  }
)

(define-read-only (get-oracle-reputation (oracle principal))
  (map-get? oracle-reputation oracle)
)

(define-read-only (get-oracle-performance (feed-id (string-ascii 32)) (oracle principal))
  (map-get? feed-oracle-performance { feed-id: feed-id, oracle: oracle })
)

(define-read-only (get-oracle-score (oracle principal))
  (let ((rep-data (map-get? oracle-reputation oracle)))
    (match rep-data
      data (some (get reputation-score data))
      none
    )
  )
)

(define-read-only (get-oracle-accuracy (oracle principal))
  (let ((rep-data (map-get? oracle-reputation oracle)))
    (match rep-data
      data (if (> (get total-submissions data) u0)
             (some (/ (* (get accurate-submissions data) u10000) (get total-submissions data)))
             (some u0))
      none
    )
  )
)

(define-read-only (get-reputation-config)
  {
    reputation-decay-rate: (var-get reputation-decay-rate)
  }
)

(define-read-only (get-circuit-breaker-status (feed-id (string-ascii 32)))
  (map-get? circuit-breaker-status { feed-id: feed-id })
)

(define-read-only (is-circuit-breaker-active (feed-id (string-ascii 32)))
  (let ((breaker (map-get? circuit-breaker-status { feed-id: feed-id })))
    (match breaker
      data (and (get is-active data) (< stacks-block-height (get cooldown-until data)))
      false
    )
  )
)

(define-read-only (get-volatility-history (feed-id (string-ascii 32)) (block uint))
  (map-get? volatility-history { feed-id: feed-id, block: block })
)

(define-read-only (is-emergency-paused)
  (var-get emergency-pause)
)

(define-read-only (get-circuit-breaker-config)
  {
    volatility-threshold: (var-get volatility-threshold),
    cooldown-period: (var-get circuit-breaker-cooldown),
    emergency-pause: (var-get emergency-pause)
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
