;; title: secondary-market
;; version: 1.0.0
;; summary: Secondary bond trading and portfolio management
;; description: Provides liquidity through secondary market trading, fair pricing mechanisms,
;;              bond discovery tools, portfolio analytics, and impact reporting.

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-unauthorized (err u202))
(define-constant err-invalid-amount (err u203))
(define-constant err-insufficient-shares (err u204))
(define-constant err-listing-expired (err u205))
(define-constant err-listing-not-active (err u206))
(define-constant err-invalid-price (err u207))
(define-constant err-self-purchase (err u208))
(define-constant err-invalid-parameters (err u209))

(define-constant basis-points u10000)
(define-constant fee-percentage u250) ;; 2.5% transaction fee

;; Data Variables
(define-data-var listing-nonce uint u0)
(define-data-var portfolio-nonce uint u0)
(define-data-var impact-report-nonce uint u0)

;; Data Maps
(define-map listings
  uint
  {
    bond-id: uint,
    seller: principal,
    share-count: uint,
    price-per-share: uint,
    list-block: uint,
    expiry-block: uint,
    active: bool
  }
)

(define-map trade-history
  uint
  {
    listing-id: uint,
    buyer: principal,
    seller: principal,
    share-count: uint,
    price-per-share: uint,
    total-amount: uint,
    trade-block: uint
  }
)

(define-map portfolios
  principal
  {
    total-invested: uint,
    total-bonds: uint,
    total-yield: uint,
    avg-duration: uint,
    last-updated: uint
  }
)

(define-map bond-prices
  uint
  {
    current-price: uint,
    last-trade-price: uint,
    volume-24h: uint,
    last-updated: uint
  }
)

(define-map user-watchlist
  { user: principal, bond-id: uint }
  { added-block: uint, notes: (string-ascii 200) }
)

(define-map impact-reports
  uint
  {
    project-id: uint,
    report-period: uint,
    metrics: (string-ascii 500),
    beneficiaries: uint,
    infrastructure-units: uint,
    created-block: uint
  }
)

(define-map market-stats
  uint
  {
    total-volume: uint,
    total-trades: uint,
    avg-price: uint,
    period-start: uint,
    period-end: uint
  }
)

;; Private Functions
(define-private (calculate-fee (amount uint))
  (/ (* amount fee-percentage) basis-points)
)

(define-private (calculate-adjusted-price (base-price uint) (interest-rate uint) (blocks-to-maturity uint))
  ;; Simple pricing adjustment based on time to maturity and interest rate
  (let
    (
      (time-factor (if (> blocks-to-maturity u0) (/ u100000 blocks-to-maturity) u100))
      (rate-factor (/ (* interest-rate u100) basis-points))
    )
    (+ base-price (/ (* base-price rate-factor) u100))
  )
)

;; Public Functions

;; Create bond listing for sale
(define-public (create-listing
    (bond-id uint)
    (share-count uint)
    (price-per-share uint)
    (duration-blocks uint)
  )
  (let
    (
      (listing-id (var-get listing-nonce))
    )
    (asserts! (> share-count u0) err-invalid-amount)
    (asserts! (> price-per-share u0) err-invalid-price)
    (asserts! (> duration-blocks u0) err-invalid-parameters)
    
    (map-set listings listing-id
      {
        bond-id: bond-id,
        seller: tx-sender,
        share-count: share-count,
        price-per-share: price-per-share,
        list-block: stacks-block-height,
        expiry-block: (+ stacks-block-height duration-blocks),
        active: true
      }
    )
    (var-set listing-nonce (+ listing-id u1))
    (ok listing-id)
  )
)

;; Cancel listing
(define-public (cancel-listing (listing-id uint))
  (let
    (
      (listing (unwrap! (map-get? listings listing-id) err-not-found))
    )
    (asserts! (is-eq tx-sender (get seller listing)) err-unauthorized)
    (asserts! (get active listing) err-listing-not-active)
    
    (map-set listings listing-id
      (merge listing { active: false })
    )
    (ok true)
  )
)

;; Purchase shares from listing
(define-public (purchase-from-listing (listing-id uint) (share-count uint))
  (let
    (
      (listing (unwrap! (map-get? listings listing-id) err-not-found))
      (total-cost (* share-count (get price-per-share listing)))
      (fee (calculate-fee total-cost))
      (seller-receives (- total-cost fee))
      (trade-id (var-get listing-nonce))
    )
    (asserts! (get active listing) err-listing-not-active)
    (asserts! (<= stacks-block-height (get expiry-block listing)) err-listing-expired)
    (asserts! (not (is-eq tx-sender (get seller listing))) err-self-purchase)
    (asserts! (<= share-count (get share-count listing)) err-insufficient-shares)
    (asserts! (> share-count u0) err-invalid-amount)
    
    ;; Record trade
    (map-set trade-history trade-id
      {
        listing-id: listing-id,
        buyer: tx-sender,
        seller: (get seller listing),
        share-count: share-count,
        price-per-share: (get price-per-share listing),
        total-amount: total-cost,
        trade-block: stacks-block-height
      }
    )
    
    ;; Update listing
    (if (is-eq share-count (get share-count listing))
      (map-set listings listing-id (merge listing { active: false, share-count: u0 }))
      (map-set listings listing-id (merge listing { share-count: (- (get share-count listing) share-count) }))
    )
    
    ;; Update bond price
    (map-set bond-prices (get bond-id listing)
      {
        current-price: (get price-per-share listing),
        last-trade-price: (get price-per-share listing),
        volume-24h: (+ (default-to u0 (get volume-24h (map-get? bond-prices (get bond-id listing)))) share-count),
        last-updated: stacks-block-height
      }
    )
    
    (ok trade-id)
  )
)

;; Update portfolio
(define-public (update-portfolio (total-invested uint) (total-bonds uint) (total-yield uint) (avg-duration uint))
  (ok (map-set portfolios tx-sender
    {
      total-invested: total-invested,
      total-bonds: total-bonds,
      total-yield: total-yield,
      avg-duration: avg-duration,
      last-updated: stacks-block-height
    }
  ))
)

;; Add bond to watchlist
(define-public (add-to-watchlist (bond-id uint) (notes (string-ascii 200)))
  (ok (map-set user-watchlist
    { user: tx-sender, bond-id: bond-id }
    { added-block: stacks-block-height, notes: notes }
  ))
)

;; Remove from watchlist
(define-public (remove-from-watchlist (bond-id uint))
  (ok (map-delete user-watchlist { user: tx-sender, bond-id: bond-id }))
)

;; Create impact report
(define-public (create-impact-report
    (project-id uint)
    (report-period uint)
    (metrics (string-ascii 500))
    (beneficiaries uint)
    (infrastructure-units uint)
  )
  (let
    (
      (report-id (var-get impact-report-nonce))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set impact-reports report-id
      {
        project-id: project-id,
        report-period: report-period,
        metrics: metrics,
        beneficiaries: beneficiaries,
        infrastructure-units: infrastructure-units,
        created-block: stacks-block-height
      }
    )
    (var-set impact-report-nonce (+ report-id u1))
    (ok report-id)
  )
)

;; Update market statistics
(define-public (update-market-stats
    (period-id uint)
    (total-volume uint)
    (total-trades uint)
    (avg-price uint)
    (period-start uint)
    (period-end uint)
  )
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set market-stats period-id
      {
        total-volume: total-volume,
        total-trades: total-trades,
        avg-price: avg-price,
        period-start: period-start,
        period-end: period-end
      }
    )
    (ok true)
  )
)

;; Calculate market price with adjustments
(define-public (calculate-market-price
    (bond-id uint)
    (base-price uint)
    (interest-rate uint)
    (blocks-to-maturity uint)
  )
  (ok (calculate-adjusted-price base-price interest-rate blocks-to-maturity))
)

;; Read-Only Functions

(define-read-only (get-listing (listing-id uint))
  (map-get? listings listing-id)
)

(define-read-only (get-trade (trade-id uint))
  (map-get? trade-history trade-id)
)

(define-read-only (get-portfolio (user principal))
  (map-get? portfolios user)
)

(define-read-only (get-bond-price (bond-id uint))
  (map-get? bond-prices bond-id)
)

(define-read-only (get-watchlist-item (user principal) (bond-id uint))
  (map-get? user-watchlist { user: user, bond-id: bond-id })
)

(define-read-only (get-impact-report (report-id uint))
  (map-get? impact-reports report-id)
)

(define-read-only (get-market-stats (period-id uint))
  (map-get? market-stats period-id)
)

(define-read-only (calculate-transaction-fee (amount uint))
  (ok (calculate-fee amount))
)

(define-read-only (get-listing-count)
  (ok (var-get listing-nonce))
)

(define-read-only (get-impact-report-count)
  (ok (var-get impact-report-nonce))
)

(define-read-only (is-listing-active (listing-id uint))
  (match (map-get? listings listing-id)
    listing (ok (and (get active listing) (<= stacks-block-height (get expiry-block listing))))
    err-not-found
  )
)

(define-read-only (get-active-listings-for-bond (bond-id uint))
  ;; Note: In production, this would require iteration or indexing
  ;; This is a placeholder that returns a success response
  (ok true)
)

