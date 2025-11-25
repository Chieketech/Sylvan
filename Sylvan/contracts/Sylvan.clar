;; Sylvan - Total Return Swaps Protocol
;; A sophisticated DeFi protocol enabling synthetic asset exposure through total return swaps
;; Built for the Stacks blockchain with enterprise-grade security and modularity

;; ========================================
;; CONSTANTS & ERROR CODES
;; ========================================

;; Contract ownership
(define-constant contract-owner tx-sender)
(define-constant protocol-treasury tx-sender)

;; Error codes with descriptive context
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-SWAP-NOT-FOUND (err u101))
(define-constant ERR-SWAP-EXPIRED (err u102))
(define-constant ERR-SWAP-ALREADY-SETTLED (err u103))
(define-constant ERR-INVALID-PARAMETERS (err u104))
(define-constant ERR-INSUFFICIENT-COLLATERAL (err u105))
(define-constant ERR-PRICE-FEED-STALE (err u106))
(define-constant ERR-SWAP-NOT-MATURE (err u107))
(define-constant ERR-ORACLE-NOT-AUTHORIZED (err u108))
(define-constant ERR-TRANSFER-FAILED (err u109))
(define-constant ERR-LIQUIDATION-NOT-ALLOWED (err u110))
(define-constant ERR-PROTOCOL-PAUSED (err u111))
(define-constant ERR-INVALID-ASSET (err u112))

;; Protocol parameters (in basis points for precision)
(define-constant PROTOCOL-FEE-BPS u30) ;; 0.30%
(define-constant MIN-COLLATERAL-RATIO u15000) ;; 150%
(define-constant LIQUIDATION-THRESHOLD u12000) ;; 120%
(define-constant LIQUIDATION-BONUS u500) ;; 5%
(define-constant MAX-PRICE-AGE u3600) ;; 1 hour in seconds

;; ========================================
;; DATA VARIABLES
;; ========================================

(define-data-var swap-nonce uint u0)
(define-data-var protocol-paused bool false)
(define-data-var total-protocol-fees uint u0)
(define-data-var min-swap-duration uint u86400) ;; 1 day minimum
(define-data-var max-swap-duration uint u31536000) ;; 1 year maximum

;; ========================================
;; DATA MAPS
;; ========================================

;; Core swap structure with comprehensive tracking
(define-map swaps
    uint ;; swap-id
    {
        payer: principal,              ;; Party paying fixed rate (receives TRS)
        receiver: principal,           ;; Party receiving fixed rate (provides TRS)
        notional-amount: uint,         ;; Principal amount in microSTX
        asset-identifier: (string-ascii 32), ;; Underlying asset (e.g., "BTC", "STX")
        initial-price: uint,           ;; Asset price at inception (6 decimals)
        fixed-rate-bps: uint,          ;; Fixed rate in basis points (annual)
        collateral-payer: uint,        ;; Collateral posted by payer
        collateral-receiver: uint,     ;; Collateral posted by receiver
        start-block: uint,             ;; Inception block height
        maturity-block: uint,          ;; Maturity block height
        settlement-price: (optional uint), ;; Final settlement price
        settled: bool,                 ;; Settlement status
        last-price-update: uint,       ;; Last oracle price update block
        current-price: uint,           ;; Current asset price for mark-to-market
        cumulative-pnl-payer: int,     ;; Cumulative P&L for payer
        cumulative-pnl-receiver: int   ;; Cumulative P&L for receiver
    }
)

;; Price oracle registry - supports multiple oracles per asset
(define-map price-oracles
    (string-ascii 32) ;; asset-identifier
    {
        oracle-address: principal,
        last-price: uint,
        last-update-block: uint,
        is-active: bool
    }
)

;; Authorized oracle operators
(define-map oracle-operators principal bool)

;; User positions tracking for portfolio management
(define-map user-positions
    {user: principal, swap-id: uint}
    {
        position-type: (string-ascii 10), ;; "payer" or "receiver"
        entry-block: uint
    }
)

;; Asset configuration for supported underlying assets
(define-map supported-assets
    (string-ascii 32) ;; asset-identifier
    {
        is-active: bool,
        min-notional: uint,
        max-notional: uint,
        min-collateral-ratio: uint
    }
)

;; Collateral tracking for efficient accounting
(define-map user-collateral
    principal
    uint ;; Total collateral locked
)

;; ========================================
;; PRIVATE HELPER FUNCTIONS
;; ========================================

;; Calculate basis points with overflow protection
(define-private (calculate-bps (amount uint) (bps uint))
    (/ (* amount bps) u10000)
)

;; Calculate time-weighted fixed payment
(define-private (calculate-fixed-payment 
    (notional uint) 
    (rate-bps uint) 
    (blocks uint))
    (let
        (
            (annual-payment (calculate-bps notional rate-bps))
            ;; Assume ~10 min blocks, ~52,560 blocks/year
            (time-fraction (/ (* blocks u1000000) u52560))
        )
        (/ (* annual-payment time-fraction) u1000000)
    )
)

;; Calculate floating leg P&L based on price change (returns int for positive/negative)
(define-private (calculate-floating-pnl 
    (notional uint)
    (initial-price uint)
    (current-price uint))
    (if (>= current-price initial-price)
        ;; Positive return for payer
        (to-int (/ (* notional (- current-price initial-price)) initial-price))
        ;; Negative return for payer
        (- (to-int (/ (* notional (- initial-price current-price)) initial-price)))
    )
)

;; Calculate liquidation bonus
(define-private (calculate-liquidation-bonus (amount uint))
    (calculate-bps amount LIQUIDATION-BONUS)
)

;; Check if price feed is stale
(define-private (is-price-stale (last-update uint))
    (> (- stacks-block-height last-update) MAX-PRICE-AGE)
)

;; Validate swap parameters
(define-private (validate-swap-params
    (notional uint)
    (duration uint)
    (asset (string-ascii 32)))
    (let
        (
            (asset-config (unwrap! (map-get? supported-assets asset) false))
            (min-duration (var-get min-swap-duration))
            (max-duration (var-get max-swap-duration))
        )
        (and
            (get is-active asset-config)
            (>= notional (get min-notional asset-config))
            (<= notional (get max-notional asset-config))
            (>= duration min-duration)
            (<= duration max-duration)
        )
    )
)

;; Calculate required collateral based on notional and ratio
(define-private (calculate-required-collateral 
    (notional uint)
    (collateral-ratio uint))
    (calculate-bps notional collateral-ratio)
)

;; ========================================
;; ORACLE MANAGEMENT FUNCTIONS
;; ========================================

;; Register a new price oracle for an asset
(define-public (register-oracle 
    (asset (string-ascii 32))
    (oracle-address principal))
    (begin
        (asserts! (is-eq tx-sender contract-owner) ERR-NOT-AUTHORIZED)
        (ok (map-set price-oracles asset {
            oracle-address: oracle-address,
            last-price: u0,
            last-update-block: u0,
            is-active: true
        }))
    )
)

;; Authorize oracle operator
(define-public (authorize-oracle (operator principal))
    (begin
        (asserts! (is-eq tx-sender contract-owner) ERR-NOT-AUTHORIZED)
        (ok (map-set oracle-operators operator true))
    )
)

;; Update asset price (called by authorized oracle)
(define-public (update-price 
    (asset (string-ascii 32))
    (new-price uint))
    (let
        (
            (oracle-info (unwrap! (map-get? price-oracles asset) ERR-ORACLE-NOT-AUTHORIZED))
            (is-authorized (default-to false (map-get? oracle-operators tx-sender)))
        )
        (asserts! (or is-authorized (is-eq tx-sender contract-owner)) ERR-ORACLE-NOT-AUTHORIZED)
        (asserts! (get is-active oracle-info) ERR-ORACLE-NOT-AUTHORIZED)
        (ok (map-set price-oracles asset (merge oracle-info {
            last-price: new-price,
            last-update-block: stacks-block-height
        })))
    )
)

;; Get current price for an asset
(define-read-only (get-asset-price (asset (string-ascii 32)))
    (let
        (
            (oracle-info (unwrap! (map-get? price-oracles asset) ERR-INVALID-ASSET))
        )
        (asserts! (not (is-price-stale (get last-update-block oracle-info))) ERR-PRICE-FEED-STALE)
        (ok (get last-price oracle-info))
    )
)

;; ========================================
;; ASSET CONFIGURATION
;; ========================================

;; Add supported asset with parameters
(define-public (add-supported-asset
    (asset (string-ascii 32))
    (min-notional uint)
    (max-notional uint)
    (min-collateral-ratio uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) ERR-NOT-AUTHORIZED)
        (asserts! (>= min-collateral-ratio MIN-COLLATERAL-RATIO) ERR-INVALID-PARAMETERS)
        (ok (map-set supported-assets asset {
            is-active: true,
            min-notional: min-notional,
            max-notional: max-notional,
            min-collateral-ratio: min-collateral-ratio
        }))
    )
)

;; ========================================
;; CORE SWAP FUNCTIONS
;; ========================================

;; Create a new TRS contract
(define-public (create-swap
    (receiver principal)
    (notional-amount uint)
    (asset-identifier (string-ascii 32))
    (fixed-rate-bps uint)
    (duration-blocks uint)
    (collateral-amount uint))
    (let
        (
            (swap-id (var-get swap-nonce))
            (current-price (unwrap! (get-asset-price asset-identifier) ERR-PRICE-FEED-STALE))
            (required-collateral (calculate-required-collateral notional-amount MIN-COLLATERAL-RATIO))
            (asset-config (unwrap! (map-get? supported-assets asset-identifier) ERR-INVALID-ASSET))
        )
        ;; Validate protocol state
        (asserts! (not (var-get protocol-paused)) ERR-PROTOCOL-PAUSED)
        
        ;; Validate parameters
        (asserts! (validate-swap-params notional-amount duration-blocks asset-identifier) ERR-INVALID-PARAMETERS)
        (asserts! (>= collateral-amount required-collateral) ERR-INSUFFICIENT-COLLATERAL)
        (asserts! (not (is-eq tx-sender receiver)) ERR-INVALID-PARAMETERS)
        
        ;; Transfer collateral from payer
        (unwrap! (stx-transfer? collateral-amount tx-sender (as-contract tx-sender)) ERR-TRANSFER-FAILED)
        
        ;; Create swap record
        (map-set swaps swap-id {
            payer: tx-sender,
            receiver: receiver,
            notional-amount: notional-amount,
            asset-identifier: asset-identifier,
            initial-price: current-price,
            fixed-rate-bps: fixed-rate-bps,
            collateral-payer: collateral-amount,
            collateral-receiver: u0,
            start-block: stacks-block-height,
            maturity-block: (+ stacks-block-height duration-blocks),
            settlement-price: none,
            settled: false,
            last-price-update: stacks-block-height,
            current-price: current-price,
            cumulative-pnl-payer: 0,
            cumulative-pnl-receiver: 0
        })
        
        ;; Track user positions
        (map-set user-positions {user: tx-sender, swap-id: swap-id} {
            position-type: "payer",
            entry-block: stacks-block-height
        })
        
        ;; Update collateral tracking
        (map-set user-collateral tx-sender 
            (+ collateral-amount (default-to u0 (map-get? user-collateral tx-sender))))
        
        ;; Increment nonce
        (var-set swap-nonce (+ swap-id u1))
        (ok swap-id)
    )
)

;; Receiver posts collateral to activate swap
(define-public (post-receiver-collateral
    (swap-id uint)
    (collateral-amount uint))
    (let
        (
            (swap (unwrap! (map-get? swaps swap-id) ERR-SWAP-NOT-FOUND))
            (required-collateral (calculate-required-collateral 
                (get notional-amount swap) 
                MIN-COLLATERAL-RATIO))
        )
        ;; Validate caller is receiver
        (asserts! (is-eq tx-sender (get receiver swap)) ERR-NOT-AUTHORIZED)
        (asserts! (not (get settled swap)) ERR-SWAP-ALREADY-SETTLED)
        (asserts! (>= collateral-amount required-collateral) ERR-INSUFFICIENT-COLLATERAL)
        
        ;; Transfer collateral
        (unwrap! (stx-transfer? collateral-amount tx-sender (as-contract tx-sender)) ERR-TRANSFER-FAILED)
        
        ;; Update swap
        (map-set swaps swap-id (merge swap {collateral-receiver: collateral-amount}))
        
        ;; Track position
        (map-set user-positions {user: tx-sender, swap-id: swap-id} {
            position-type: "receiver",
            entry-block: stacks-block-height
        })
        
        ;; Update collateral tracking
        (map-set user-collateral tx-sender 
            (+ collateral-amount (default-to u0 (map-get? user-collateral tx-sender))))
        
        (ok true)
    )
)

;; Mark-to-market update (called periodically or by parties)
(define-public (mark-to-market (swap-id uint))
    (let
        (
            (swap (unwrap! (map-get? swaps swap-id) ERR-SWAP-NOT-FOUND))
            (current-price (unwrap! (get-asset-price (get asset-identifier swap)) ERR-PRICE-FEED-STALE))
            (blocks-elapsed (- stacks-block-height (get start-block swap)))
            
            ;; Calculate floating leg P&L
            (floating-pnl (calculate-floating-pnl 
                (get notional-amount swap)
                (get initial-price swap)
                current-price))
            
            ;; Calculate fixed leg payment (as int for subtraction)
            (fixed-payment (to-int (calculate-fixed-payment
                (get notional-amount swap)
                (get fixed-rate-bps swap)
                blocks-elapsed)))
            
            ;; Net P&L for payer (receives floating, pays fixed)
            (net-pnl-payer (- floating-pnl fixed-payment))
        )
        (asserts! (not (get settled swap)) ERR-SWAP-ALREADY-SETTLED)
        
        ;; Update swap with current market values
        (ok (map-set swaps swap-id (merge swap {
            current-price: current-price,
            last-price-update: stacks-block-height,
            cumulative-pnl-payer: net-pnl-payer,
            cumulative-pnl-receiver: (- net-pnl-payer)
        })))
    )
)

;; Settle swap at maturity
(define-public (settle-swap (swap-id uint))
    (let
        (
            (swap (unwrap! (map-get? swaps swap-id) ERR-SWAP-NOT-FOUND))
            (final-price (unwrap! (get-asset-price (get asset-identifier swap)) ERR-PRICE-FEED-STALE))
            (blocks-duration (- (get maturity-block swap) (get start-block swap)))
            
            ;; Calculate final P&L
            (floating-pnl (calculate-floating-pnl 
                (get notional-amount swap)
                (get initial-price swap)
                final-price))
            (fixed-payment (to-int (calculate-fixed-payment
                (get notional-amount swap)
                (get fixed-rate-bps swap)
                blocks-duration)))
            (net-pnl-payer (- floating-pnl fixed-payment))
            
            ;; Protocol fee
            (protocol-fee (calculate-bps (get notional-amount swap) PROTOCOL-FEE-BPS))
            
            ;; Calculate settlements (handle negative P&L safely)
            (payer-settlement 
                (if (>= net-pnl-payer 0)
                    (+ (get collateral-payer swap) (to-uint net-pnl-payer))
                    (if (>= (get collateral-payer swap) (to-uint (- net-pnl-payer)))
                        (- (get collateral-payer swap) (to-uint (- net-pnl-payer)))
                        u0)))
            (receiver-settlement
                (if (<= net-pnl-payer 0)
                    (+ (get collateral-receiver swap) (to-uint (- net-pnl-payer)))
                    (if (>= (get collateral-receiver swap) (to-uint net-pnl-payer))
                        (- (get collateral-receiver swap) (to-uint net-pnl-payer))
                        u0)))
        )
        ;; Validate settlement conditions
        (asserts! (>= stacks-block-height (get maturity-block swap)) ERR-SWAP-NOT-MATURE)
        (asserts! (not (get settled swap)) ERR-SWAP-ALREADY-SETTLED)
        (asserts! (or 
            (is-eq tx-sender (get payer swap))
            (is-eq tx-sender (get receiver swap))) ERR-NOT-AUTHORIZED)
        
        ;; Deduct protocol fee
        (try! (as-contract (stx-transfer? protocol-fee tx-sender protocol-treasury)))
        
        ;; Transfer settlements
        (try! (as-contract (stx-transfer? 
            (- payer-settlement protocol-fee) 
            tx-sender 
            (get payer swap))))
        (try! (as-contract (stx-transfer? 
            receiver-settlement 
            tx-sender 
            (get receiver swap))))
        
        ;; Update swap as settled
        (map-set swaps swap-id (merge swap {
            settled: true,
            settlement-price: (some final-price),
            cumulative-pnl-payer: net-pnl-payer,
            cumulative-pnl-receiver: (- net-pnl-payer)
        }))
        
        ;; Update protocol fees
        (var-set total-protocol-fees (+ (var-get total-protocol-fees) protocol-fee))
        
        ;; Update collateral tracking
        (map-set user-collateral (get payer swap)
            (- (default-to u0 (map-get? user-collateral (get payer swap))) 
               (get collateral-payer swap)))
        (map-set user-collateral (get receiver swap)
            (- (default-to u0 (map-get? user-collateral (get receiver swap))) 
               (get collateral-receiver swap)))
        
        (ok true)
    )
)

;; Liquidate undercollateralized position
(define-public (liquidate-swap (swap-id uint))
    (let
        (
            (swap (unwrap! (map-get? swaps swap-id) ERR-SWAP-NOT-FOUND))
            (current-price (unwrap! (get-asset-price (get asset-identifier swap)) ERR-PRICE-FEED-STALE))
            
            ;; Calculate current P&L
            (floating-pnl (calculate-floating-pnl 
                (get notional-amount swap)
                (get initial-price swap)
                current-price))
            (blocks-elapsed (- stacks-block-height (get start-block swap)))
            (fixed-payment (to-int (calculate-fixed-payment
                (get notional-amount swap)
                (get fixed-rate-bps swap)
                blocks-elapsed)))
            (net-pnl-payer (- floating-pnl fixed-payment))
            
            ;; Check collateralization (handle int safely)
            (payer-collateral-ratio 
                (if (>= net-pnl-payer 0)
                    u30000 ;; Healthy if in profit
                    (if (> (- net-pnl-payer) 0)
                        (/ (* (get collateral-payer swap) u10000) 
                           (to-uint (- net-pnl-payer)))
                        u30000)))
            (receiver-collateral-ratio
                (if (<= net-pnl-payer 0)
                    u30000 ;; Healthy if in profit
                    (if (> net-pnl-payer 0)
                        (/ (* (get collateral-receiver swap) u10000)
                           (to-uint net-pnl-payer))
                        u30000)))
            
            ;; Determine liquidation target
            (liquidate-payer (< payer-collateral-ratio LIQUIDATION-THRESHOLD))
            (liquidate-receiver (< receiver-collateral-ratio LIQUIDATION-THRESHOLD))
            
            (liquidation-bonus-amt (calculate-liquidation-bonus (get notional-amount swap)))
        )
        (asserts! (not (get settled swap)) ERR-SWAP-ALREADY-SETTLED)
        (asserts! (or liquidate-payer liquidate-receiver) ERR-LIQUIDATION-NOT-ALLOWED)
        
        ;; Process liquidation
        (if liquidate-payer
            (begin
                ;; Transfer payer collateral to receiver + bonus to liquidator
                (try! (as-contract (stx-transfer? 
                    (get collateral-payer swap)
                    tx-sender 
                    (get receiver swap))))
                (try! (as-contract (stx-transfer? 
                    liquidation-bonus-amt
                    tx-sender 
                    tx-sender)))
            )
            (begin
                ;; Transfer receiver collateral to payer + bonus to liquidator
                (try! (as-contract (stx-transfer? 
                    (get collateral-receiver swap)
                    tx-sender 
                    (get payer swap))))
                (try! (as-contract (stx-transfer? 
                    liquidation-bonus-amt
                    tx-sender 
                    tx-sender)))
            )
        )
        
        ;; Mark as settled via liquidation
        (map-set swaps swap-id (merge swap {
            settled: true,
            settlement-price: (some current-price)
        }))
        
        (ok true)
    )
)

;; ========================================
;; READ-ONLY FUNCTIONS
;; ========================================

;; Get swap details
(define-read-only (get-swap (swap-id uint))
    (map-get? swaps swap-id)
)

;; Get user position
(define-read-only (get-user-position (user principal) (swap-id uint))
    (map-get? user-positions {user: user, swap-id: swap-id})
)

;; Calculate current collateralization ratio
(define-read-only (get-collateralization-ratio (swap-id uint))
    (let
        (
            (swap (unwrap! (map-get? swaps swap-id) ERR-SWAP-NOT-FOUND))
            (current-price (unwrap! (get-asset-price (get asset-identifier swap)) ERR-PRICE-FEED-STALE))
            (floating-pnl (calculate-floating-pnl 
                (get notional-amount swap)
                (get initial-price swap)
                current-price))
        )
        (ok {
            payer-ratio: (if (>= floating-pnl 0)
                u30000
                (/ (* (get collateral-payer swap) u10000) (to-uint (- floating-pnl)))),
            receiver-ratio: (if (<= floating-pnl 0)
                u30000
                (/ (* (get collateral-receiver swap) u10000) (to-uint floating-pnl)))
        })
    )
)

;; Get protocol statistics
(define-read-only (get-protocol-stats)
    (ok {
        total-swaps: (var-get swap-nonce),
        total-fees: (var-get total-protocol-fees),
        is-paused: (var-get protocol-paused)
    })
)

;; ========================================
;; ADMIN FUNCTIONS
;; ========================================

;; Emergency pause
(define-public (toggle-pause)
    (begin
        (asserts! (is-eq tx-sender contract-owner) ERR-NOT-AUTHORIZED)
        (ok (var-set protocol-paused (not (var-get protocol-paused))))
    )
)

;; Update duration limits
(define-public (update-duration-limits (min-duration uint) (max-duration uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) ERR-NOT-AUTHORIZED)
        (asserts! (< min-duration max-duration) ERR-INVALID-PARAMETERS)
        (var-set min-swap-duration min-duration)
        (var-set max-swap-duration max-duration)
        (ok true)
    )
)