;; Flash Loan - Decentralized Flash Lending Protocol

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-unauthorized (err u100))
(define-constant err-invalid-pool (err u101))
(define-constant err-insufficient-liquidity (err u102))
(define-constant err-loan-active (err u103))
(define-constant err-repayment-failed (err u104))
(define-constant err-invalid-amount (err u105))
(define-constant err-pool-exists (err u106))
(define-constant err-pool-not-found (err u107))
(define-constant err-invalid-fee (err u108))
(define-constant err-reentrancy (err u109))
(define-constant err-max-utilization (err u110))
(define-constant err-callback-failed (err u111))
(define-constant err-insufficient-collateral (err u112))
(define-constant err-paused (err u113))

;; Data Variables
(define-data-var pool-counter uint u0)
(define-data-var loan-counter uint u0)
(define-data-var base-fee uint u9) ;; 0.09% = 9 basis points
(define-data-var utilization-multiplier uint u2)
(define-data-var total-fees-earned uint u0)
(define-data-var protocol-fee-share uint u1000) ;; 10% of fees to protocol
(define-data-var emergency-pause bool false)
(define-data-var reentrancy-guard bool false)

;; Data Maps
(define-map liquidity-pools
    uint
    {
        asset: principal,
        total-liquidity: uint,
        available-liquidity: uint,
        total-borrowed: uint,
        total-fees: uint,
        utilization-rate: uint,
        dynamic-fee: uint,
        max-loan-size: uint,
        active: bool
    }
)

(define-map active-loans
    uint
    {
        borrower: principal,
        pool-id: uint,
        amount: uint,
        fee: uint,
        block-height: uint,
        repaid: bool
    }
)

(define-map provider-positions
    {pool-id: uint, provider: principal}
    {
        provided: uint,
        shares: uint,
        earned-fees: uint,
        last-update: uint
    }
)

(define-map borrower-stats
    principal
    {
        total-borrowed: uint,
        total-repaid: uint,
        fees-paid: uint,
        loan-count: uint,
        default-count: uint
    }
)

(define-map pool-shares
    uint
    {
        total-shares: uint,
        share-price: uint,
        last-update: uint
    }
)

(define-map whitelist
    principal
    bool
)

;; Private Functions
(define-private (calculate-dynamic-fee (pool-id uint) (amount uint))
    (let ((pool (unwrap! (map-get? liquidity-pools pool-id) u0)))
        (let ((utilization (/ (* (get total-borrowed pool) u10000) 
                             (+ (get available-liquidity pool) (get total-borrowed pool))))
              (base (var-get base-fee))
              (multiplier (var-get utilization-multiplier)))
            (+ base (/ (* utilization multiplier) u100))
        )
    )
)

(define-private (calculate-shares (amount uint) (pool-id uint))
    (let ((pool-share-data (default-to {total-shares: u0, share-price: u1000000, last-update: u0}
                                       (map-get? pool-shares pool-id))))
        (if (is-eq (get total-shares pool-share-data) u0)
            amount
            (/ (* amount u1000000) (get share-price pool-share-data))
        )
    )
)

(define-private (update-share-price (pool-id uint) (fees-earned uint))
    (let ((pool-share-data (default-to {total-shares: u0, share-price: u1000000, last-update: u0}
                                       (map-get? pool-shares pool-id))))
        (if (> (get total-shares pool-share-data) u0)
            (let ((new-price (+ (get share-price pool-share-data) 
                               (/ (* fees-earned u1000000) (get total-shares pool-share-data)))))
                (map-set pool-shares pool-id 
                    (merge pool-share-data {
                        share-price: new-price,
                        last-update: stacks-block-height
                    }))
                true
            )
            false
        )
    )
)

(define-private (check-reentrancy)
    (if (var-get reentrancy-guard)
        false
        (begin
            (var-set reentrancy-guard true)
            true
        )
    )
)

(define-private (clear-reentrancy)
    (begin
        (var-set reentrancy-guard false)
        true
    )
)

(define-private (update-borrower-stats (borrower principal) (amount uint) (fee uint) (success bool))
    (let ((stats (default-to {total-borrowed: u0, total-repaid: u0, fees-paid: u0, 
                             loan-count: u0, default-count: u0}
                            (map-get? borrower-stats borrower))))
        (map-set borrower-stats borrower
            (if success
                (merge stats {
                    total-borrowed: (+ (get total-borrowed stats) amount),
                    total-repaid: (+ (get total-repaid stats) amount),
                    fees-paid: (+ (get fees-paid stats) fee),
                    loan-count: (+ (get loan-count stats) u1)
                })
                (merge stats {
                    total-borrowed: (+ (get total-borrowed stats) amount),
                    loan-count: (+ (get loan-count stats) u1),
                    default-count: (+ (get default-count stats) u1)
                })
            )
        )
    )
)

;; Public Functions
(define-public (create-pool (asset principal) (max-loan-size uint))
    (let ((pool-id (+ (var-get pool-counter) u1)))
        (asserts! (is-eq tx-sender contract-owner) err-unauthorized)
        (asserts! (> max-loan-size u0) err-invalid-amount)
        
        (map-set liquidity-pools pool-id {
            asset: asset,
            total-liquidity: u0,
            available-liquidity: u0,
            total-borrowed: u0,
            total-fees: u0,
            utilization-rate: u0,
            dynamic-fee: (var-get base-fee),
            max-loan-size: max-loan-size,
            active: true
        })
        
        (map-set pool-shares pool-id {
            total-shares: u0,
            share-price: u1000000,
            last-update: stacks-block-height
        })
        
        (var-set pool-counter pool-id)
        (ok pool-id)
    )
)

(define-public (provide-liquidity (pool-id uint) (amount uint))
    (let ((pool (unwrap! (map-get? liquidity-pools pool-id) err-pool-not-found))
          (shares (calculate-shares amount pool-id)))
        
        (asserts! (not (var-get emergency-pause)) err-paused)
        (asserts! (get active pool) err-invalid-pool)
        (asserts! (> amount u0) err-invalid-amount)
        (asserts! (>= (stx-get-balance tx-sender) amount) err-insufficient-liquidity)
        
        (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
        
        (map-set liquidity-pools pool-id
            (merge pool {
                total-liquidity: (+ (get total-liquidity pool) amount),
                available-liquidity: (+ (get available-liquidity pool) amount)
            }))
        
        (match (map-get? provider-positions {pool-id: pool-id, provider: tx-sender})
            existing
            (map-set provider-positions {pool-id: pool-id, provider: tx-sender}
                (merge existing {
                    provided: (+ (get provided existing) amount),
                    shares: (+ (get shares existing) shares),
                    last-update: stacks-block-height
                }))
            (map-set provider-positions {pool-id: pool-id, provider: tx-sender} {
                provided: amount,
                shares: shares,
                earned-fees: u0,
                last-update: stacks-block-height
            })
        )
        
        (let ((pool-share-data (unwrap! (map-get? pool-shares pool-id) err-pool-not-found)))
            (map-set pool-shares pool-id
                (merge pool-share-data {
                    total-shares: (+ (get total-shares pool-share-data) shares)
                }))
        )
        
        (ok shares)
    )
)

(define-public (borrow (pool-id uint) (amount uint))
    (let ((pool (unwrap! (map-get? liquidity-pools pool-id) err-pool-not-found))
          (loan-id (+ (var-get loan-counter) u1))
          (fee (calculate-dynamic-fee pool-id amount)))
        
        (asserts! (check-reentrancy) err-reentrancy)
        (asserts! (not (var-get emergency-pause)) err-paused)
        (asserts! (get active pool) err-invalid-pool)
        (asserts! (> amount u0) err-invalid-amount)
        (asserts! (<= amount (get max-loan-size pool)) err-invalid-amount)
        (asserts! (<= amount (get available-liquidity pool)) err-insufficient-liquidity)
        
        (try! (as-contract (stx-transfer? amount tx-sender tx-sender)))
        
        (map-set liquidity-pools pool-id
            (merge pool {
                available-liquidity: (- (get available-liquidity pool) amount),
                total-borrowed: (+ (get total-borrowed pool) amount),
                utilization-rate: (/ (* (+ (get total-borrowed pool) amount) u10000)
                                    (get total-liquidity pool)),
                dynamic-fee: fee
            }))
        
        (map-set active-loans loan-id {
            borrower: tx-sender,
            pool-id: pool-id,
            amount: amount,
            fee: fee,
            block-height: stacks-block-height,
            repaid: false
        })
        
        (var-set loan-counter loan-id)
        
        (ok loan-id)
    )
)

(define-public (repay (loan-id uint))
    (let ((loan (unwrap! (map-get? active-loans loan-id) err-invalid-pool))
          (pool (unwrap! (map-get? liquidity-pools (get pool-id loan)) err-pool-not-found)))
        
        (asserts! (is-eq tx-sender (get borrower loan)) err-unauthorized)
        (asserts! (not (get repaid loan)) err-loan-active)
        (asserts! (is-eq stacks-block-height (get block-height loan)) err-repayment-failed)
        
        (let ((fee-amount (/ (* (get amount loan) (get fee loan)) u10000))
              (total-repay (+ (get amount loan) fee-amount))
              (protocol-fee (/ (* fee-amount (var-get protocol-fee-share)) u10000))
              (pool-fee (- fee-amount protocol-fee)))
            
            (asserts! (>= (stx-get-balance tx-sender) total-repay) err-insufficient-liquidity)
            
            (try! (stx-transfer? total-repay tx-sender (as-contract tx-sender)))
            
            (map-set liquidity-pools (get pool-id loan)
                (merge pool {
                    available-liquidity: (+ (get available-liquidity pool) (get amount loan) pool-fee),
                    total-borrowed: (- (get total-borrowed pool) (get amount loan)),
                    total-fees: (+ (get total-fees pool) pool-fee),
                    utilization-rate: (if (> (get total-borrowed pool) (get amount loan))
                                         (/ (* (- (get total-borrowed pool) (get amount loan)) u10000)
                                            (get total-liquidity pool))
                                         u0)
                }))
            
            (map-set active-loans loan-id
                (merge loan {repaid: true}))
            
            (update-share-price (get pool-id loan) pool-fee)
            (update-borrower-stats tx-sender (get amount loan) fee-amount true)
            (var-set total-fees-earned (+ (var-get total-fees-earned) protocol-fee))
            (clear-reentrancy)
            
            (ok true)
        )
    )
)

(define-public (withdraw-liquidity (pool-id uint) (shares uint))
    (let ((pool (unwrap! (map-get? liquidity-pools pool-id) err-pool-not-found))
          (position (unwrap! (map-get? provider-positions {pool-id: pool-id, provider: tx-sender}) err-invalid-pool))
          (pool-share-data (unwrap! (map-get? pool-shares pool-id) err-pool-not-found)))
        
        (asserts! (>= (get shares position) shares) err-invalid-amount)
        
        (let ((withdraw-amount (/ (* shares (get share-price pool-share-data)) u1000000)))
            (asserts! (<= withdraw-amount (get available-liquidity pool)) err-insufficient-liquidity)
            
            (try! (as-contract (stx-transfer? withdraw-amount tx-sender tx-sender)))
            
            (map-set liquidity-pools pool-id
                (merge pool {
                    total-liquidity: (- (get total-liquidity pool) withdraw-amount),
                    available-liquidity: (- (get available-liquidity pool) withdraw-amount)
                }))
            
            (if (is-eq shares (get shares position))
                (map-delete provider-positions {pool-id: pool-id, provider: tx-sender})
                (map-set provider-positions {pool-id: pool-id, provider: tx-sender}
                    (merge position {
                        shares: (- (get shares position) shares),
                        last-update: stacks-block-height
                    }))
            )
            
            (map-set pool-shares pool-id
                (merge pool-share-data {
                    total-shares: (- (get total-shares pool-share-data) shares)
                }))
            
            (ok withdraw-amount)
        )
    )
)

(define-public (liquidate-expired-loan (loan-id uint))
    (let ((loan (unwrap! (map-get? active-loans loan-id) err-invalid-pool)))
        
        (asserts! (not (get repaid loan)) err-loan-active)
        (asserts! (> stacks-block-height (get block-height loan)) err-invalid-pool)
        
        (update-borrower-stats (get borrower loan) (get amount loan) u0 false)
        
        (map-set active-loans loan-id
            (merge loan {repaid: true}))
        
        (ok true)
    )
)

(define-public (toggle-emergency-pause)
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-unauthorized)
        (var-set emergency-pause (not (var-get emergency-pause)))
        (ok (var-get emergency-pause))
    )
)

(define-public (update-pool-status (pool-id uint) (active bool))
    (let ((pool (unwrap! (map-get? liquidity-pools pool-id) err-pool-not-found)))
        (asserts! (is-eq tx-sender contract-owner) err-unauthorized)
        
        (map-set liquidity-pools pool-id
            (merge pool {active: active}))
        
        (ok true)
    )
)

(define-public (update-fees (new-base-fee uint) (new-multiplier uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-unauthorized)
        (asserts! (<= new-base-fee u100) err-invalid-fee) ;; Max 1%
        (asserts! (<= new-multiplier u10) err-invalid-fee)
        
        (var-set base-fee new-base-fee)
        (var-set utilization-multiplier new-multiplier)
        (ok true)
    )
)

(define-public (withdraw-protocol-fees)
    (let ((fees (var-get total-fees-earned)))
        (asserts! (is-eq tx-sender contract-owner) err-unauthorized)
        (asserts! (> fees u0) err-invalid-amount)
        
        (try! (as-contract (stx-transfer? fees tx-sender contract-owner)))
        (var-set total-fees-earned u0)
        (ok fees)
    )
)

;; Read-only Functions
(define-read-only (get-pool (pool-id uint))
    (map-get? liquidity-pools pool-id)
)

(define-read-only (get-loan (loan-id uint))
    (map-get? active-loans loan-id)
)

(define-read-only (get-provider-position (pool-id uint) (provider principal))
    (map-get? provider-positions {pool-id: pool-id, provider: provider})
)

(define-read-only (get-borrower-stats (borrower principal))
    (default-to {total-borrowed: u0, total-repaid: u0, fees-paid: u0, 
                loan-count: u0, default-count: u0}
        (map-get? borrower-stats borrower))
)

(define-read-only (get-pool-shares (pool-id uint))
    (map-get? pool-shares pool-id)
)

(define-read-only (calculate-withdrawal-amount (pool-id uint) (shares uint))
    (match (map-get? pool-shares pool-id)
        pool-share-data (/ (* shares (get share-price pool-share-data)) u1000000)
        u0
    )
)

(define-read-only (get-current-fee (pool-id uint) (amount uint))
    (calculate-dynamic-fee pool-id amount)
)

(define-read-only (get-protocol-stats)
    {
        total-pools: (var-get pool-counter),
        total-loans: (var-get loan-counter),
        total-fees: (var-get total-fees-earned),
        base-fee: (var-get base-fee),
        emergency-pause: (var-get emergency-pause),
        reentrancy-guard: (var-get reentrancy-guard)
    }
)