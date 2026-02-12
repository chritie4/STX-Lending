;; STX Collateral Vault Protocol
;; Decentralized lending protocol enabling users to lock STX as collateral and mint debt positions with automated liquidation protection

(define-constant contract-deployer tx-sender)
(define-constant ERR-UNAUTHORIZED-ACCESS (err u100))
(define-constant ERR-COLLATERAL-BELOW-THRESHOLD (err u101))
(define-constant ERR-POSITION-DOES-NOT-EXIST (err u102))
(define-constant ERR-DEBT-BALANCE-TOO-LOW (err u103))
(define-constant ERR-POSITION-HEALTH-CRITICAL (err u104))
(define-constant ERR-INVALID-INPUT-VALUE (err u105))
(define-constant ERR-PROTOCOL-EMERGENCY-PAUSE (err u106))
(define-constant ERR-POSITION-ALREADY-ACTIVE (err u107))
(define-constant ERR-LIQUIDATION-CRITERIA-NOT-MET (err u108))
(define-constant ERR-AMOUNT-CANNOT-BE-ZERO (err u109))
(define-constant ERR-CALCULATION-OVERFLOW (err u110))
(define-constant ERR-PRICE-FEED-UNAVAILABLE (err u111))
(define-constant ERR-RECIPIENT-ADDRESS-INVALID (err u112))
(define-constant ERR-VAULT-BALANCE-INSUFFICIENT (err u113))
(define-constant minimum-health-ratio u15000)
(define-constant critical-health-threshold u13000)
(define-constant penalty-rate-basis-points u1000)
(define-constant basis-point-multiplier u10000)
(define-constant stx-price-decimals u100)
(define-constant blocks-per-year u52560)
(define-constant maximum-positions-per-user u100)
(define-constant maximum-stability-fee u5000)
(define-data-var current-stx-price-cents uint u100)
(define-data-var oracle-last-update-height uint u0)
(define-data-var protocol-paused-status bool false)
(define-data-var vault-total-collateral-locked uint u0)
(define-data-var vault-total-debt-outstanding uint u0)
(define-data-var annual-stability-fee-rate uint u500)
(define-data-var next-position-identifier uint u0)
(define-map debt-positions
    { position-owner: principal, position-identifier: uint }
    {
        locked-collateral-amount: uint,
        outstanding-debt-balance: uint,
        position-creation-height: uint,
        last-update-block-height: uint,
        position-active-status: bool
    }
)
(define-map user-position-registry principal (list 100 uint))
(define-map liquidator-reward-balances principal uint)
(define-read-only (retrieve-position-details (position-owner principal) (position-identifier uint))
    (map-get? debt-positions { position-owner: position-owner, position-identifier: position-identifier })
)
(define-read-only (fetch-user-position-list (position-owner principal))
    (default-to (list) (map-get? user-position-registry position-owner))
)
(define-read-only (get-current-stx-price-feed)
    (ok (var-get current-stx-price-cents))
)
(define-read-only (query-vault-statistics)
    (ok {
        total-collateral: (var-get vault-total-collateral-locked),
        total-debt: (var-get vault-total-debt-outstanding),
        stx-price: (var-get current-stx-price-cents),
        is-paused: (var-get protocol-paused-status)
    })
)
(define-read-only (compute-health-ratio (collateral-in-vault uint) (debt-balance uint))
    (if (is-eq debt-balance u0)
        (ok u0)
        (let (
            (collateral-value-usd (/ (* collateral-in-vault (var-get current-stx-price-cents)) stx-price-decimals))
            (health-ratio-calculated (/ (* collateral-value-usd basis-point-multiplier) debt-balance))
        )
            (ok health-ratio-calculated)
        )
    )
)
(define-read-only (verify-position-safety (position-owner principal) (position-identifier uint))
    (let (
        (position-data-optional (retrieve-position-details position-owner position-identifier))
    )
        (if (is-none position-data-optional)
            (ok false)
            (let (
                (position-record (unwrap-panic position-data-optional))
            )
                (if (is-eq (get outstanding-debt-balance position-record) u0)
                    (ok true)
                    (let (
                        (current-health-ratio (unwrap! (compute-health-ratio 
                            (get locked-collateral-amount position-record) 
                            (get outstanding-debt-balance position-record))
                            (ok false)))
                    )
                        (ok (>= current-health-ratio minimum-health-ratio))
                    )
                )
            )
        )
    )
)
(define-read-only (check-liquidation-eligibility (position-owner principal) (position-identifier uint))
    (let (
        (position-data-optional (retrieve-position-details position-owner position-identifier))
    )
        (if (is-none position-data-optional)
            (ok false)
            (let (
                (position-record (unwrap-panic position-data-optional))
            )
                (if (and (get position-active-status position-record) (> (get outstanding-debt-balance position-record) u0))
                    (let (
                        (current-health-ratio (unwrap! (compute-health-ratio 
                            (get locked-collateral-amount position-record) 
                            (get outstanding-debt-balance position-record))
                            (ok false)))
                    )
                        (ok (< current-health-ratio critical-health-threshold))
                    )
                    (ok false)
                )
            )
        )
    )
)
(define-read-only (calculate-accrued-interest (principal-debt uint) (blocks-elapsed uint))
    (let (
        (annual-interest (/ (* principal-debt (var-get annual-stability-fee-rate)) basis-point-multiplier))
        (interest-accrued (/ (* annual-interest blocks-elapsed) blocks-per-year))
    )
        (ok interest-accrued)
    )
)
(define-private (register-position-for-user (position-owner principal) (position-identifier uint))
    (let (
        (existing-position-list (default-to (list) (map-get? user-position-registry position-owner)))
    )
        (map-set user-position-registry position-owner (unwrap-panic (as-max-len? (append existing-position-list position-identifier) u100)))
    )
)
(define-private (compute-total-debt-with-interest (position-record {locked-collateral-amount: uint, outstanding-debt-balance: uint, position-creation-height: uint, last-update-block-height: uint, position-active-status: bool}))
    (let (
        (blocks-since-last-update (- stacks-block-height (get last-update-block-height position-record)))
        (interest-accumulated (unwrap-panic (calculate-accrued-interest (get outstanding-debt-balance position-record) blocks-since-last-update)))
    )
        (+ (get outstanding-debt-balance position-record) interest-accumulated)
    )
)
(define-public (create-collateral-position (initial-collateral-deposit uint) (debt-to-mint uint))
    (let (
        (new-position-id (+ (var-get next-position-identifier) u1))
        (collateral-usd-value (/ (* initial-collateral-deposit (var-get current-stx-price-cents)) stx-price-decimals))
    )
        (asserts! (not (var-get protocol-paused-status)) ERR-PROTOCOL-EMERGENCY-PAUSE)
        (asserts! (> initial-collateral-deposit u0) ERR-AMOUNT-CANNOT-BE-ZERO)
        (asserts! (> debt-to-mint u0) ERR-AMOUNT-CANNOT-BE-ZERO)
        (asserts! 
            (>= (/ (* collateral-usd-value basis-point-multiplier) debt-to-mint) minimum-health-ratio)
            ERR-COLLATERAL-BELOW-THRESHOLD
        )
        (try! (stx-transfer? initial-collateral-deposit tx-sender (as-contract tx-sender)))
        (map-set debt-positions
            { position-owner: tx-sender, position-identifier: new-position-id }
            {
                locked-collateral-amount: initial-collateral-deposit,
                outstanding-debt-balance: debt-to-mint,
                position-creation-height: stacks-block-height,
                last-update-block-height: stacks-block-height,
                position-active-status: true
            }
        )
        (var-set vault-total-collateral-locked (+ (var-get vault-total-collateral-locked) initial-collateral-deposit))
        (var-set vault-total-debt-outstanding (+ (var-get vault-total-debt-outstanding) debt-to-mint))
        (var-set next-position-identifier new-position-id)
        (register-position-for-user tx-sender new-position-id)
        (ok new-position-id)
    )
)
(define-public (deposit-additional-collateral (position-identifier uint) (collateral-amount uint))
    (let (
        (position-record (unwrap! (retrieve-position-details tx-sender position-identifier) ERR-POSITION-DOES-NOT-EXIST))
    )
        (asserts! (not (var-get protocol-paused-status)) ERR-PROTOCOL-EMERGENCY-PAUSE)
        (asserts! (> collateral-amount u0) ERR-AMOUNT-CANNOT-BE-ZERO)
        (asserts! (get position-active-status position-record) ERR-POSITION-DOES-NOT-EXIST)
        (try! (stx-transfer? collateral-amount tx-sender (as-contract tx-sender)))
        (let (
            (total-debt-with-fees (compute-total-debt-with-interest position-record))
            (updated-collateral-balance (+ (get locked-collateral-amount position-record) collateral-amount))
        )
            (map-set debt-positions
                { position-owner: tx-sender, position-identifier: position-identifier }
                (merge position-record {
                    locked-collateral-amount: updated-collateral-balance,
                    outstanding-debt-balance: total-debt-with-fees,
                    last-update-block-height: stacks-block-height
                })
            )
            (var-set vault-total-collateral-locked (+ (var-get vault-total-collateral-locked) collateral-amount))
            (var-set vault-total-debt-outstanding (+ (- (var-get vault-total-debt-outstanding) (get outstanding-debt-balance position-record)) total-debt-with-fees))
            (ok true)
        )
    )
)
(define-public (extract-collateral (position-identifier uint) (withdrawal-amount uint))
    (let (
        (position-record (unwrap! (retrieve-position-details tx-sender position-identifier) ERR-POSITION-DOES-NOT-EXIST))
    )
        (asserts! (not (var-get protocol-paused-status)) ERR-PROTOCOL-EMERGENCY-PAUSE)
        (asserts! (> withdrawal-amount u0) ERR-AMOUNT-CANNOT-BE-ZERO)
        (asserts! (get position-active-status position-record) ERR-POSITION-DOES-NOT-EXIST)
        (asserts! (>= (get locked-collateral-amount position-record) withdrawal-amount) ERR-COLLATERAL-BELOW-THRESHOLD)
        (let (
            (total-debt-with-fees (compute-total-debt-with-interest position-record))
            (remaining-collateral-balance (- (get locked-collateral-amount position-record) withdrawal-amount))
        )
            (if (> total-debt-with-fees u0)
                (let (
                    (updated-health-ratio (unwrap! (compute-health-ratio remaining-collateral-balance total-debt-with-fees) ERR-CALCULATION-OVERFLOW))
                )
                    (asserts! (>= updated-health-ratio minimum-health-ratio) ERR-POSITION-HEALTH-CRITICAL)
                    true
                )
                true
            )
            (map-set debt-positions
                { position-owner: tx-sender, position-identifier: position-identifier }
                (merge position-record {
                    locked-collateral-amount: remaining-collateral-balance,
                    outstanding-debt-balance: total-debt-with-fees,
                    last-update-block-height: stacks-block-height
                })
            )
            (try! (as-contract (stx-transfer? withdrawal-amount tx-sender tx-sender)))
            (var-set vault-total-collateral-locked (- (var-get vault-total-collateral-locked) withdrawal-amount))
            (var-set vault-total-debt-outstanding (+ (- (var-get vault-total-debt-outstanding) (get outstanding-debt-balance position-record)) total-debt-with-fees))
            (ok true)
        )
    )
)
(define-public (generate-additional-debt (position-identifier uint) (debt-increase-amount uint))
    (let (
        (position-record (unwrap! (retrieve-position-details tx-sender position-identifier) ERR-POSITION-DOES-NOT-EXIST))
    )
        (asserts! (not (var-get protocol-paused-status)) ERR-PROTOCOL-EMERGENCY-PAUSE)
        (asserts! (> debt-increase-amount u0) ERR-AMOUNT-CANNOT-BE-ZERO)
        (asserts! (get position-active-status position-record) ERR-POSITION-DOES-NOT-EXIST)
        (let (
            (total-debt-with-fees (compute-total-debt-with-interest position-record))
            (updated-total-debt (+ total-debt-with-fees debt-increase-amount))
            (health-ratio-after-mint (unwrap! 
                (compute-health-ratio (get locked-collateral-amount position-record) updated-total-debt) 
                ERR-CALCULATION-OVERFLOW))
        )
            (asserts! (>= health-ratio-after-mint minimum-health-ratio) ERR-COLLATERAL-BELOW-THRESHOLD)
            (map-set debt-positions
                { position-owner: tx-sender, position-identifier: position-identifier }
                (merge position-record {
                    outstanding-debt-balance: updated-total-debt,
                    last-update-block-height: stacks-block-height
                })
            )
            (var-set vault-total-debt-outstanding (+ (- (var-get vault-total-debt-outstanding) (get outstanding-debt-balance position-record)) updated-total-debt))
            (ok true)
        )
    )
)
(define-public (reduce-debt-balance (position-identifier uint) (repayment-amount uint))
    (let (
        (position-record (unwrap! (retrieve-position-details tx-sender position-identifier) ERR-POSITION-DOES-NOT-EXIST))
    )
        (asserts! (not (var-get protocol-paused-status)) ERR-PROTOCOL-EMERGENCY-PAUSE)
        (asserts! (> repayment-amount u0) ERR-AMOUNT-CANNOT-BE-ZERO)
        (asserts! (get position-active-status position-record) ERR-POSITION-DOES-NOT-EXIST)
        (let (
            (total-debt-with-fees (compute-total-debt-with-interest position-record))
        )
            (asserts! (>= total-debt-with-fees repayment-amount) ERR-DEBT-BALANCE-TOO-LOW)
            (let (
                (remaining-debt-balance (- total-debt-with-fees repayment-amount))
            )
                (map-set debt-positions
                    { position-owner: tx-sender, position-identifier: position-identifier }
                    (merge position-record {
                        outstanding-debt-balance: remaining-debt-balance,
                        last-update-block-height: stacks-block-height
                    })
                )
                (var-set vault-total-debt-outstanding (+ (- (var-get vault-total-debt-outstanding) (get outstanding-debt-balance position-record)) remaining-debt-balance))
                (ok true)
            )
        )
    )
)
(define-public (terminate-position (position-identifier uint))
    (let (
        (position-record (unwrap! (retrieve-position-details tx-sender position-identifier) ERR-POSITION-DOES-NOT-EXIST))
    )
        (asserts! (not (var-get protocol-paused-status)) ERR-PROTOCOL-EMERGENCY-PAUSE)
        (asserts! (get position-active-status position-record) ERR-POSITION-DOES-NOT-EXIST)
        (let (
            (total-debt-with-fees (compute-total-debt-with-interest position-record))
        )
            (asserts! (is-eq total-debt-with-fees u0) ERR-DEBT-BALANCE-TOO-LOW)
            (map-set debt-positions
                { position-owner: tx-sender, position-identifier: position-identifier }
                (merge position-record {
                    position-active-status: false,
                    last-update-block-height: stacks-block-height
                })
            )
            (try! (as-contract (stx-transfer? (get locked-collateral-amount position-record) tx-sender tx-sender)))
            (var-set vault-total-collateral-locked (- (var-get vault-total-collateral-locked) (get locked-collateral-amount position-record)))
            (ok true)
        )
    )
)
(define-public (execute-liquidation (position-owner principal) (position-identifier uint))
    (let (
        (position-record (unwrap! (retrieve-position-details position-owner position-identifier) ERR-POSITION-DOES-NOT-EXIST))
    )
        (asserts! (not (var-get protocol-paused-status)) ERR-PROTOCOL-EMERGENCY-PAUSE)
        (asserts! (get position-active-status position-record) ERR-POSITION-DOES-NOT-EXIST)
        (let (
            (total-debt-with-fees (compute-total-debt-with-interest position-record))
            (health-ratio-current (unwrap! 
                (compute-health-ratio (get locked-collateral-amount position-record) total-debt-with-fees) 
                ERR-CALCULATION-OVERFLOW))
        )
            (asserts! (< health-ratio-current critical-health-threshold) ERR-LIQUIDATION-CRITERIA-NOT-MET)
            (let (
                (total-penalty-collateral (/ (* (get locked-collateral-amount position-record) penalty-rate-basis-points) basis-point-multiplier))
                (liquidator-compensation (/ total-penalty-collateral u2))
                (protocol-seized-collateral (- (get locked-collateral-amount position-record) liquidator-compensation))
            )
                (map-set debt-positions
                    { position-owner: position-owner, position-identifier: position-identifier }
                    (merge position-record {
                        locked-collateral-amount: u0,
                        position-active-status: false,
                        last-update-block-height: stacks-block-height
                    })
                )
                (try! (as-contract (stx-transfer? liquidator-compensation tx-sender tx-sender)))
                (map-set liquidator-reward-balances 
                    tx-sender 
                    (+ (default-to u0 (map-get? liquidator-reward-balances tx-sender)) liquidator-compensation)
                )
                (var-set vault-total-collateral-locked (- (var-get vault-total-collateral-locked) (get locked-collateral-amount position-record)))
                (var-set vault-total-debt-outstanding (- (var-get vault-total-debt-outstanding) total-debt-with-fees))
                (ok {
                    liquidated-collateral: (get locked-collateral-amount position-record),
                    debt-covered: total-debt-with-fees,
                    liquidator-reward: liquidator-compensation
                })
            )
        )
    )
)
(define-public (update-oracle-price (updated-price-cents uint))
    (begin
        (asserts! (is-eq tx-sender contract-deployer) ERR-UNAUTHORIZED-ACCESS)
        (asserts! (> updated-price-cents u0) ERR-INVALID-INPUT-VALUE)
        (var-set current-stx-price-cents updated-price-cents)
        (var-set oracle-last-update-height stacks-block-height)
        (ok true)
    )
)
(define-public (adjust-stability-fee (new-annual-rate uint))
    (begin
        (asserts! (is-eq tx-sender contract-deployer) ERR-UNAUTHORIZED-ACCESS)
        (asserts! (<= new-annual-rate maximum-stability-fee) ERR-INVALID-INPUT-VALUE)
        (var-set annual-stability-fee-rate new-annual-rate)
        (ok true)
    )
)
(define-public (toggle-emergency-pause)
    (begin
        (asserts! (is-eq tx-sender contract-deployer) ERR-UNAUTHORIZED-ACCESS)
        (var-set protocol-paused-status (not (var-get protocol-paused-status)))
        (ok (var-get protocol-paused-status))
    )
)
(define-public (execute-emergency-withdrawal (recipient-address principal) (withdrawal-amount uint))
    (begin
        (asserts! (is-eq tx-sender contract-deployer) ERR-UNAUTHORIZED-ACCESS)
        (asserts! (var-get protocol-paused-status) ERR-PROTOCOL-EMERGENCY-PAUSE)
        (asserts! (> withdrawal-amount u0) ERR-AMOUNT-CANNOT-BE-ZERO)
        (asserts! (not (is-eq recipient-address (as-contract tx-sender))) ERR-RECIPIENT-ADDRESS-INVALID)
        (asserts! (>= (stx-get-balance (as-contract tx-sender)) withdrawal-amount) ERR-VAULT-BALANCE-INSUFFICIENT)
        (as-contract (stx-transfer? withdrawal-amount tx-sender recipient-address))
    )
)
(define-read-only (query-liquidator-earnings (liquidator-address principal))
    (default-to u0 (map-get? liquidator-reward-balances liquidator-address))
)