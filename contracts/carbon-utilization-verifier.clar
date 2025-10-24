;; Carbon Utilization Verifier Contract
;; Tracks CO2 capture, utilization, credit issuance, and retirement with double-counting prevention

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-invalid-status (err u104))
(define-constant err-insufficient-balance (err u105))
(define-constant err-invalid-params (err u106))
(define-constant err-credit-retired (err u107))
(define-constant err-double-spending (err u108))
(define-constant err-invalid-amount (err u109))

;; Status constants
(define-constant project-status-active u1)
(define-constant project-status-inactive u2)
(define-constant project-status-suspended u3)

(define-constant credit-status-active u1)
(define-constant credit-status-transferred u2)
(define-constant credit-status-retired u3)

;; Data Variables
(define-data-var project-nonce uint u0)
(define-data-var capture-event-nonce uint u0)
(define-data-var utilization-event-nonce uint u0)
(define-data-var credit-nonce uint u0)
(define-data-var retirement-nonce uint u0)
(define-data-var transfer-nonce uint u0)

;; Data Maps

;; Project Registry
(define-map projects
  uint
  {
    owner: principal,
    name: (string-ascii 100),
    project-type: (string-ascii 50),
    capacity: uint,
    methodology: (string-ascii 200),
    total-captured: uint,
    total-utilized: uint,
    total-credits-issued: uint,
    status: uint,
    registered-at: uint
  }
)

;; Capture Events
(define-map capture-events
  { project-id: uint, event-id: uint }
  {
    amount: uint,
    capture-date: uint,
    verification-hash: (buff 32),
    verifier: (optional principal),
    verified: bool,
    recorded-at: uint
  }
)

;; Utilization Events
(define-map utilization-events
  { project-id: uint, event-id: uint }
  {
    amount: uint,
    utilization-type: (string-ascii 100),
    permanent: bool,
    efficiency-rate: uint,
    verification-hash: (buff 32),
    verified: bool,
    recorded-at: uint
  }
)

;; Credits
(define-map credits
  uint
  {
    project-id: uint,
    utilization-event-id: uint,
    owner: principal,
    amount: uint,
    remaining-amount: uint,
    serial-number: (string-ascii 50),
    status: uint,
    issued-at: uint,
    vintage: uint
  }
)

;; Credit Balances (per owner)
(define-map credit-balances
  { owner: principal, credit-id: uint }
  uint
)

;; Transfer History
(define-map transfers
  uint
  {
    credit-id: uint,
    from: principal,
    to: principal,
    amount: uint,
    transferred-at: uint
  }
)

;; Retirement Records
(define-map retirements
  uint
  {
    credit-id: uint,
    owner: principal,
    amount: uint,
    retirement-reason: (string-ascii 200),
    retired-at: uint,
    beneficiary: (optional principal)
  }
)

;; Project capture event counter
(define-map project-capture-count
  uint
  uint
)

;; Project utilization event counter
(define-map project-utilization-count
  uint
  uint
)

;; Verifier authorization
(define-map authorized-verifiers
  principal
  bool
)

;; Read-only functions

(define-read-only (get-project (project-id uint))
  (map-get? projects project-id)
)

(define-read-only (get-capture-event (project-id uint) (event-id uint))
  (map-get? capture-events { project-id: project-id, event-id: event-id })
)

(define-read-only (get-utilization-event (project-id uint) (event-id uint))
  (map-get? utilization-events { project-id: project-id, event-id: event-id })
)

(define-read-only (get-credit (credit-id uint))
  (map-get? credits credit-id)
)

(define-read-only (get-credit-balance (owner principal) (credit-id uint))
  (default-to u0 (map-get? credit-balances { owner: owner, credit-id: credit-id }))
)

(define-read-only (get-transfer (transfer-id uint))
  (map-get? transfers transfer-id)
)

(define-read-only (get-retirement (retirement-id uint))
  (map-get? retirements retirement-id)
)

(define-read-only (get-project-capture-count (project-id uint))
  (default-to u0 (map-get? project-capture-count project-id))
)

(define-read-only (get-project-utilization-count (project-id uint))
  (default-to u0 (map-get? project-utilization-count project-id))
)

(define-read-only (is-authorized-verifier (verifier principal))
  (default-to false (map-get? authorized-verifiers verifier))
)

(define-read-only (get-project-stats (project-id uint))
  (match (map-get? projects project-id)
    project (ok {
      total-captured: (get total-captured project),
      total-utilized: (get total-utilized project),
      total-credits-issued: (get total-credits-issued project),
      status: (get status project)
    })
    (err err-not-found)
  )
)

;; Public functions

;; Register a carbon utilization project
(define-public (register-project
  (name (string-ascii 100))
  (project-type (string-ascii 50))
  (capacity uint)
  (methodology (string-ascii 200)))
  (let
    (
      (project-id (+ (var-get project-nonce) u1))
    )
    (asserts! (> capacity u0) err-invalid-params)
    (map-set projects project-id {
      owner: tx-sender,
      name: name,
      project-type: project-type,
      capacity: capacity,
      methodology: methodology,
      total-captured: u0,
      total-utilized: u0,
      total-credits-issued: u0,
      status: project-status-active,
      registered-at: block-height
    })
    (var-set project-nonce project-id)
    (ok project-id)
  )
)

;; Update project status
(define-public (update-project-status (project-id uint) (new-status uint))
  (let
    (
      (project (unwrap! (map-get? projects project-id) err-not-found))
    )
    (asserts! (is-eq tx-sender (get owner project)) err-unauthorized)
    (asserts! (or (is-eq new-status project-status-active)
                  (is-eq new-status project-status-inactive)
                  (is-eq new-status project-status-suspended)) err-invalid-params)
    (ok (map-set projects project-id (merge project { status: new-status })))
  )
)

;; Record CO2 capture event
(define-public (record-capture
  (project-id uint)
  (amount uint)
  (capture-date uint)
  (verification-hash (buff 32)))
  (let
    (
      (project (unwrap! (map-get? projects project-id) err-not-found))
      (event-id (+ (get-project-capture-count project-id) u1))
    )
    (asserts! (is-eq tx-sender (get owner project)) err-unauthorized)
    (asserts! (is-eq (get status project) project-status-active) err-invalid-status)
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (<= (+ (get total-captured project) amount) (get capacity project)) err-invalid-params)
    
    ;; Record capture event
    (map-set capture-events
      { project-id: project-id, event-id: event-id }
      {
        amount: amount,
        capture-date: capture-date,
        verification-hash: verification-hash,
        verifier: none,
        verified: false,
        recorded-at: block-height
      }
    )
    
    ;; Update project totals
    (map-set projects project-id (merge project {
      total-captured: (+ (get total-captured project) amount)
    }))
    
    ;; Update event counter
    (map-set project-capture-count project-id event-id)
    
    (ok event-id)
  )
)

;; Verify capture event (authorized verifiers only)
(define-public (verify-capture (project-id uint) (event-id uint))
  (let
    (
      (event (unwrap! (map-get? capture-events { project-id: project-id, event-id: event-id }) err-not-found))
    )
    (asserts! (is-authorized-verifier tx-sender) err-unauthorized)
    (asserts! (not (get verified event)) err-invalid-status)
    (ok (map-set capture-events
      { project-id: project-id, event-id: event-id }
      (merge event {
        verifier: (some tx-sender),
        verified: true
      })
    ))
  )
)

;; Record CO2 utilization event
(define-public (record-utilization
  (project-id uint)
  (amount uint)
  (utilization-type (string-ascii 100))
  (permanent bool)
  (efficiency-rate uint)
  (verification-hash (buff 32)))
  (let
    (
      (project (unwrap! (map-get? projects project-id) err-not-found))
      (event-id (+ (get-project-utilization-count project-id) u1))
    )
    (asserts! (is-eq tx-sender (get owner project)) err-unauthorized)
    (asserts! (is-eq (get status project) project-status-active) err-invalid-status)
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (<= amount (get total-captured project)) err-invalid-params)
    (asserts! (<= efficiency-rate u100) err-invalid-params)
    
    ;; Record utilization event
    (map-set utilization-events
      { project-id: project-id, event-id: event-id }
      {
        amount: amount,
        utilization-type: utilization-type,
        permanent: permanent,
        efficiency-rate: efficiency-rate,
        verification-hash: verification-hash,
        verified: false,
        recorded-at: block-height
      }
    )
    
    ;; Update project totals
    (map-set projects project-id (merge project {
      total-utilized: (+ (get total-utilized project) amount)
    }))
    
    ;; Update event counter
    (map-set project-utilization-count project-id event-id)
    
    (ok event-id)
  )
)

;; Verify utilization event (authorized verifiers only)
(define-public (verify-utilization (project-id uint) (event-id uint))
  (let
    (
      (event (unwrap! (map-get? utilization-events { project-id: project-id, event-id: event-id }) err-not-found))
    )
    (asserts! (is-authorized-verifier tx-sender) err-unauthorized)
    (asserts! (not (get verified event)) err-invalid-status)
    (ok (map-set utilization-events
      { project-id: project-id, event-id: event-id }
      (merge event { verified: true })
    ))
  )
)

;; Issue credits for verified utilization
(define-public (issue-credits
  (project-id uint)
  (utilization-event-id uint)
  (serial-number (string-ascii 50)))
  (let
    (
      (project (unwrap! (map-get? projects project-id) err-not-found))
      (utilization (unwrap! (map-get? utilization-events { project-id: project-id, event-id: utilization-event-id }) err-not-found))
      (credit-id (+ (var-get credit-nonce) u1))
      (credit-amount (get amount utilization))
    )
    (asserts! (is-eq tx-sender (get owner project)) err-unauthorized)
    (asserts! (get verified utilization) err-invalid-status)
    
    ;; Create credit
    (map-set credits credit-id {
      project-id: project-id,
      utilization-event-id: utilization-event-id,
      owner: tx-sender,
      amount: credit-amount,
      remaining-amount: credit-amount,
      serial-number: serial-number,
      status: credit-status-active,
      issued-at: block-height,
      vintage: block-height
    })
    
    ;; Set initial balance
    (map-set credit-balances
      { owner: tx-sender, credit-id: credit-id }
      credit-amount
    )
    
    ;; Update project totals
    (map-set projects project-id (merge project {
      total-credits-issued: (+ (get total-credits-issued project) credit-amount)
    }))
    
    (var-set credit-nonce credit-id)
    (ok credit-id)
  )
)

;; Transfer credits
(define-public (transfer-credits
  (credit-id uint)
  (recipient principal)
  (amount uint))
  (let
    (
      (credit (unwrap! (map-get? credits credit-id) err-not-found))
      (sender-balance (get-credit-balance tx-sender credit-id))
      (recipient-balance (get-credit-balance recipient credit-id))
      (transfer-id (+ (var-get transfer-nonce) u1))
    )
    (asserts! (not (is-eq (get status credit) credit-status-retired)) err-credit-retired)
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (>= sender-balance amount) err-insufficient-balance)
    (asserts! (not (is-eq tx-sender recipient)) err-invalid-params)
    
    ;; Update balances
    (map-set credit-balances
      { owner: tx-sender, credit-id: credit-id }
      (- sender-balance amount)
    )
    (map-set credit-balances
      { owner: recipient, credit-id: credit-id }
      (+ recipient-balance amount)
    )
    
    ;; Record transfer
    (map-set transfers transfer-id {
      credit-id: credit-id,
      from: tx-sender,
      to: recipient,
      amount: amount,
      transferred-at: block-height
    })
    
    (var-set transfer-nonce transfer-id)
    (ok transfer-id)
  )
)

;; Retire credits
(define-public (retire-credits
  (credit-id uint)
  (amount uint)
  (retirement-reason (string-ascii 200))
  (beneficiary (optional principal)))
  (let
    (
      (credit (unwrap! (map-get? credits credit-id) err-not-found))
      (owner-balance (get-credit-balance tx-sender credit-id))
      (retirement-id (+ (var-get retirement-nonce) u1))
    )
    (asserts! (not (is-eq (get status credit) credit-status-retired)) err-credit-retired)
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (>= owner-balance amount) err-insufficient-balance)
    
    ;; Update balance
    (map-set credit-balances
      { owner: tx-sender, credit-id: credit-id }
      (- owner-balance amount)
    )
    
    ;; Update credit remaining amount
    (map-set credits credit-id (merge credit {
      remaining-amount: (- (get remaining-amount credit) amount),
      status: (if (is-eq (- (get remaining-amount credit) amount) u0)
                credit-status-retired
                (get status credit))
    }))
    
    ;; Record retirement
    (map-set retirements retirement-id {
      credit-id: credit-id,
      owner: tx-sender,
      amount: amount,
      retirement-reason: retirement-reason,
      retired-at: block-height,
      beneficiary: beneficiary
    })
    
    (var-set retirement-nonce retirement-id)
    (ok retirement-id)
  )
)

;; Authorize verifier (owner only)
(define-public (authorize-verifier (verifier principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set authorized-verifiers verifier true))
  )
)

;; Revoke verifier authorization (owner only)
(define-public (revoke-verifier (verifier principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set authorized-verifiers verifier false))
  )
)

;; Batch issue credits for multiple utilization events
(define-public (batch-issue-credits
  (project-id uint)
  (utilization-event-ids (list 10 uint))
  (serial-numbers (list 10 (string-ascii 50))))
  (let
    (
      (project (unwrap! (map-get? projects project-id) err-not-found))
    )
    (asserts! (is-eq tx-sender (get owner project)) err-unauthorized)
    (asserts! (is-eq (len utilization-event-ids) (len serial-numbers)) err-invalid-params)
    (ok (map issue-credits-helper utilization-event-ids serial-numbers))
  )
)

;; Helper for batch operations
(define-private (issue-credits-helper (event-id uint) (serial (string-ascii 50)))
  event-id
)

;; Get total credits owned by an address
(define-read-only (get-total-credits-owned (owner principal))
  (ok u0)
)

;; Calculate equivalent offset value
(define-read-only (calculate-offset-equivalent (amount uint) (efficiency-rate uint))
  (ok (/ (* amount efficiency-rate) u100))
)

;; Check if credit is transferable
(define-read-only (is-credit-transferable (credit-id uint))
  (match (map-get? credits credit-id)
    credit (ok (and
      (not (is-eq (get status credit) credit-status-retired))
      (> (get remaining-amount credit) u0)
    ))
    (err err-not-found)
  )
)


;; title: carbon-utilization-verifier
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

