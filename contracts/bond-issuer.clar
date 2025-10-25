;; title: bond-issuer
;; version: 1.0.0
;; summary: Municipal bond tokenization and lifecycle management
;; description: Tokenizes municipal bonds into fractional shares, manages infrastructure project listings,
;;              handles investor eligibility, distributes interest payments, and tracks project progress.

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-amount (err u103))
(define-constant err-insufficient-balance (err u104))
(define-constant err-bond-matured (err u105))
(define-constant err-bond-not-matured (err u106))
(define-constant err-already-exists (err u107))
(define-constant err-not-eligible (err u108))
(define-constant err-invalid-parameters (err u109))

(define-constant min-investment u100)
(define-constant basis-points u10000)

;; Data Variables
(define-data-var bond-nonce uint u0)
(define-data-var project-nonce uint u0)

;; Data Maps
(define-map bonds
  uint
  {
    project-id: uint,
    issuer: principal,
    total-amount: uint,
    shares-issued: uint,
    share-price: uint,
    interest-rate: uint,
    maturity-block: uint,
    credit-rating: (string-ascii 5),
    tax-exempt: bool,
    active: bool
  }
)

(define-map projects
  uint
  {
    name: (string-ascii 100),
    description: (string-ascii 500),
    project-type: (string-ascii 50),
    location: (string-ascii 100),
    funding-goal: uint,
    current-funding: uint,
    start-block: uint,
    completion-status: uint
  }
)

(define-map bond-holdings
  { bond-id: uint, holder: principal }
  { shares: uint, last-claimed-block: uint }
)

(define-map investor-eligibility
  principal
  { accredited: bool, kyc-verified: bool }
)

(define-map interest-payments
  { bond-id: uint, payment-round: uint }
  { amount-per-share: uint, payment-block: uint, total-paid: uint }
)

(define-map project-progress
  { project-id: uint, milestone: uint }
  { description: (string-ascii 200), completion-percentage: uint, verified: bool }
)

;; Private Functions
(define-private (calculate-interest (shares uint) (interest-rate uint) (share-price uint))
  (/ (* (* shares share-price) interest-rate) basis-points)
)

;; Public Functions

;; Register investor eligibility
(define-public (register-investor (accredited bool) (kyc-verified bool))
  (ok (map-set investor-eligibility
    tx-sender
    { accredited: accredited, kyc-verified: kyc-verified }
  ))
)

;; Create new infrastructure project
(define-public (create-project 
    (name (string-ascii 100))
    (description (string-ascii 500))
    (project-type (string-ascii 50))
    (location (string-ascii 100))
    (funding-goal uint)
  )
  (let
    (
      (project-id (var-get project-nonce))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> funding-goal u0) err-invalid-parameters)
    (map-set projects project-id
      {
        name: name,
        description: description,
        project-type: project-type,
        location: location,
        funding-goal: funding-goal,
        current-funding: u0,
        start-block: stacks-block-height,
        completion-status: u0
      }
    )
    (var-set project-nonce (+ project-id u1))
    (ok project-id)
  )
)

;; Issue bond for a project
(define-public (issue-bond
    (project-id uint)
    (total-amount uint)
    (share-price uint)
    (interest-rate uint)
    (maturity-blocks uint)
    (credit-rating (string-ascii 5))
    (tax-exempt bool)
  )
  (let
    (
      (bond-id (var-get bond-nonce))
      (shares (/ total-amount share-price))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-some (map-get? projects project-id)) err-not-found)
    (asserts! (and (> total-amount u0) (> share-price u0)) err-invalid-parameters)
    (asserts! (>= share-price min-investment) err-invalid-amount)
    (map-set bonds bond-id
      {
        project-id: project-id,
        issuer: tx-sender,
        total-amount: total-amount,
        shares-issued: shares,
        share-price: share-price,
        interest-rate: interest-rate,
        maturity-block: (+ stacks-block-height maturity-blocks),
        credit-rating: credit-rating,
        tax-exempt: tax-exempt,
        active: true
      }
    )
    (var-set bond-nonce (+ bond-id u1))
    (ok bond-id)
  )
)

;; Purchase bond shares
(define-public (purchase-shares (bond-id uint) (share-count uint))
  (let
    (
      (bond (unwrap! (map-get? bonds bond-id) err-not-found))
      (eligibility (default-to { accredited: false, kyc-verified: false }
        (map-get? investor-eligibility tx-sender)))
      (purchase-amount (* share-count (get share-price bond)))
      (current-holding (default-to { shares: u0, last-claimed-block: stacks-block-height }
        (map-get? bond-holdings { bond-id: bond-id, holder: tx-sender })))
      (project (unwrap! (map-get? projects (get project-id bond)) err-not-found))
    )
    (asserts! (get active bond) err-bond-matured)
    (asserts! (< stacks-block-height (get maturity-block bond)) err-bond-matured)
    (asserts! (get kyc-verified eligibility) err-not-eligible)
    (asserts! (> share-count u0) err-invalid-amount)
    (asserts! (>= purchase-amount min-investment) err-invalid-amount)
    
    ;; Update bond holdings
    (map-set bond-holdings
      { bond-id: bond-id, holder: tx-sender }
      {
        shares: (+ (get shares current-holding) share-count),
        last-claimed-block: stacks-block-height
      }
    )
    
    ;; Update project funding
    (map-set projects (get project-id bond)
      (merge project { current-funding: (+ (get current-funding project) purchase-amount) })
    )
    
    (ok share-count)
  )
)

;; Distribute interest payment
(define-public (distribute-interest (bond-id uint) (payment-round uint) (amount-per-share uint))
  (let
    (
      (bond (unwrap! (map-get? bonds bond-id) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (get active bond) err-not-found)
    (map-set interest-payments
      { bond-id: bond-id, payment-round: payment-round }
      {
        amount-per-share: amount-per-share,
        payment-block: stacks-block-height,
        total-paid: (* amount-per-share (get shares-issued bond))
      }
    )
    (ok true)
  )
)

;; Claim interest payment
(define-public (claim-interest (bond-id uint) (payment-round uint))
  (let
    (
      (holding (unwrap! (map-get? bond-holdings { bond-id: bond-id, holder: tx-sender }) err-not-found))
      (payment (unwrap! (map-get? interest-payments { bond-id: bond-id, payment-round: payment-round }) err-not-found))
      (interest-amount (* (get shares holding) (get amount-per-share payment)))
    )
    (asserts! (> (get shares holding) u0) err-insufficient-balance)
    (ok interest-amount)
  )
)

;; Update project progress
(define-public (update-project-progress
    (project-id uint)
    (milestone uint)
    (description (string-ascii 200))
    (completion-percentage uint)
  )
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-some (map-get? projects project-id)) err-not-found)
    (asserts! (<= completion-percentage u100) err-invalid-parameters)
    (map-set project-progress
      { project-id: project-id, milestone: milestone }
      {
        description: description,
        completion-percentage: completion-percentage,
        verified: true
      }
    )
    (ok true)
  )
)

;; Redeem matured bond
(define-public (redeem-bond (bond-id uint))
  (let
    (
      (bond (unwrap! (map-get? bonds bond-id) err-not-found))
      (holding (unwrap! (map-get? bond-holdings { bond-id: bond-id, holder: tx-sender }) err-not-found))
      (redemption-amount (* (get shares holding) (get share-price bond)))
    )
    (asserts! (>= stacks-block-height (get maturity-block bond)) err-bond-not-matured)
    (asserts! (> (get shares holding) u0) err-insufficient-balance)
    
    ;; Clear holdings
    (map-delete bond-holdings { bond-id: bond-id, holder: tx-sender })
    (ok redemption-amount)
  )
)

;; Read-Only Functions

(define-read-only (get-bond (bond-id uint))
  (map-get? bonds bond-id)
)

(define-read-only (get-project (project-id uint))
  (map-get? projects project-id)
)

(define-read-only (get-bond-holding (bond-id uint) (holder principal))
  (map-get? bond-holdings { bond-id: bond-id, holder: holder })
)

(define-read-only (get-investor-eligibility (investor principal))
  (map-get? investor-eligibility investor)
)

(define-read-only (get-interest-payment (bond-id uint) (payment-round uint))
  (map-get? interest-payments { bond-id: bond-id, payment-round: payment-round })
)

(define-read-only (get-project-progress (project-id uint) (milestone uint))
  (map-get? project-progress { project-id: project-id, milestone: milestone })
)

(define-read-only (calculate-accrued-interest (bond-id uint) (holder principal))
  (let
    (
      (bond (unwrap! (map-get? bonds bond-id) err-not-found))
      (holding (unwrap! (map-get? bond-holdings { bond-id: bond-id, holder: holder }) err-not-found))
    )
    (ok (calculate-interest 
      (get shares holding)
      (get interest-rate bond)
      (get share-price bond)
    ))
  )
)

(define-read-only (get-bond-count)
  (ok (var-get bond-nonce))
)

(define-read-only (get-project-count)
  (ok (var-get project-nonce))
)

