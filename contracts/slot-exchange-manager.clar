;; Airport Slot Exchange Manager Contract
;; Facilitates slot trading, verifies airline credentials, ensures regulatory compliance,
;; tracks transactions, and optimizes airport capacity

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-slot-not-found (err u102))
(define-constant err-slot-unavailable (err u103))
(define-constant err-insufficient-payment (err u104))
(define-constant err-invalid-time (err u105))
(define-constant err-airline-not-verified (err u106))
(define-constant err-regulatory-violation (err u107))
(define-constant err-slot-already-exists (err u108))
(define-constant err-transfer-failed (err u109))
(define-constant err-invalid-price (err u110))

;; Data Variables
(define-data-var slot-counter uint u0)
(define-data-var transaction-counter uint u0)
(define-data-var total-capacity uint u100)
(define-data-var peak-hour-limit uint u80)

;; Data Maps

;; Airline Registry - stores verified airlines
(define-map airlines
  principal
  {
    name: (string-ascii 50),
    verified: bool,
    certificate-number: (string-ascii 30),
    registration-date: uint,
    active: bool
  }
)

;; Airport Slots - stores slot information
(define-map slots
  uint
  {
    airport-code: (string-ascii 4),
    slot-time: uint,
    slot-type: (string-ascii 10),
    owner: principal,
    price: uint,
    available: bool,
    peak-hour: bool,
    created-at: uint
  }
)

;; Transactions - tracks all slot trades
(define-map transactions
  uint
  {
    slot-id: uint,
    seller: principal,
    buyer: principal,
    price: uint,
    timestamp: uint,
    airport-code: (string-ascii 4),
    approved-by-regulator: bool
  }
)

;; Regulatory Approvals - tracks compliance
(define-map regulatory-approvals
  uint
  {
    transaction-id: uint,
    approved: bool,
    regulator: principal,
    approval-date: uint,
    notes: (string-ascii 100)
  }
)

;; Airport Capacity Tracking
(define-map airport-usage
  { airport-code: (string-ascii 4), time-slot: uint }
  {
    slots-used: uint,
    slots-available: uint,
    peak-hour: bool
  }
)

;; Read-only functions

(define-read-only (get-airline (airline principal))
  (map-get? airlines airline)
)

(define-read-only (get-slot (slot-id uint))
  (map-get? slots slot-id)
)

(define-read-only (get-transaction (tx-id uint))
  (map-get? transactions tx-id)
)

(define-read-only (get-regulatory-approval (approval-id uint))
  (map-get? regulatory-approvals approval-id)
)

(define-read-only (get-airport-usage (airport (string-ascii 4)) (time uint))
  (map-get? airport-usage { airport-code: airport, time-slot: time })
)

(define-read-only (is-airline-verified (airline principal))
  (match (map-get? airlines airline)
    airline-data (and (get verified airline-data) (get active airline-data))
    false
  )
)

(define-read-only (get-slot-counter)
  (var-get slot-counter)
)

(define-read-only (get-transaction-counter)
  (var-get transaction-counter)
)

(define-read-only (get-total-capacity)
  (var-get total-capacity)
)

;; Public functions

;; Register a new airline
(define-public (register-airline (airline principal) (name (string-ascii 50)) (certificate (string-ascii 30)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set airlines airline {
      name: name,
      verified: true,
      certificate-number: certificate,
      registration-date: block-height,
      active: true
    }))
  )
)

;; Update airline verification status
(define-public (update-airline-status (airline principal) (active bool))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (match (map-get? airlines airline)
      airline-data
        (ok (map-set airlines airline
          (merge airline-data { active: active })
        ))
      err-not-authorized
    )
  )
)

;; Create a new airport slot
(define-public (create-slot 
    (airport (string-ascii 4))
    (time uint)
    (slot-type (string-ascii 10))
    (price uint)
    (is-peak bool)
  )
  (let
    (
      (new-slot-id (+ (var-get slot-counter) u1))
    )
    (asserts! (is-airline-verified tx-sender) err-airline-not-verified)
    (asserts! (> price u0) err-invalid-price)
    (asserts! (> time block-height) err-invalid-time)
    
    (map-set slots new-slot-id {
      airport-code: airport,
      slot-time: time,
      slot-type: slot-type,
      owner: tx-sender,
      price: price,
      available: true,
      peak-hour: is-peak,
      created-at: block-height
    })
    
    (var-set slot-counter new-slot-id)
    (ok new-slot-id)
  )
)

;; List a slot for sale
(define-public (list-slot-for-sale (slot-id uint) (price uint))
  (let
    (
      (slot-data (unwrap! (map-get? slots slot-id) err-slot-not-found))
    )
    (asserts! (is-eq (get owner slot-data) tx-sender) err-not-authorized)
    (asserts! (> price u0) err-invalid-price)
    
    (ok (map-set slots slot-id
      (merge slot-data { price: price, available: true })
    ))
  )
)

;; Purchase a slot
(define-public (purchase-slot (slot-id uint))
  (let
    (
      (slot-data (unwrap! (map-get? slots slot-id) err-slot-not-found))
      (seller (get owner slot-data))
      (price (get price slot-data))
      (new-tx-id (+ (var-get transaction-counter) u1))
    )
    (asserts! (is-airline-verified tx-sender) err-airline-not-verified)
    (asserts! (get available slot-data) err-slot-unavailable)
    (asserts! (not (is-eq tx-sender seller)) err-not-authorized)
    
    ;; Transfer payment
    (try! (stx-transfer? price tx-sender seller))
    
    ;; Update slot ownership
    (map-set slots slot-id
      (merge slot-data {
        owner: tx-sender,
        available: false
      })
    )
    
    ;; Record transaction
    (map-set transactions new-tx-id {
      slot-id: slot-id,
      seller: seller,
      buyer: tx-sender,
      price: price,
      timestamp: block-height,
      airport-code: (get airport-code slot-data),
      approved-by-regulator: false
    })
    
    (var-set transaction-counter new-tx-id)
    (ok new-tx-id)
  )
)

;; Regulatory approval for transaction
(define-public (approve-transaction (tx-id uint) (notes (string-ascii 100)))
  (let
    (
      (tx-data (unwrap! (map-get? transactions tx-id) err-slot-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set transactions tx-id
      (merge tx-data { approved-by-regulator: true })
    )
    
    (ok (map-set regulatory-approvals tx-id {
      transaction-id: tx-id,
      approved: true,
      regulator: tx-sender,
      approval-date: block-height,
      notes: notes
    }))
  )
)

;; Cancel slot listing
(define-public (cancel-slot-listing (slot-id uint))
  (let
    (
      (slot-data (unwrap! (map-get? slots slot-id) err-slot-not-found))
    )
    (asserts! (is-eq (get owner slot-data) tx-sender) err-not-authorized)
    
    (ok (map-set slots slot-id
      (merge slot-data { available: false })
    ))
  )
)

;; Update slot price
(define-public (update-slot-price (slot-id uint) (new-price uint))
  (let
    (
      (slot-data (unwrap! (map-get? slots slot-id) err-slot-not-found))
    )
    (asserts! (is-eq (get owner slot-data) tx-sender) err-not-authorized)
    (asserts! (> new-price u0) err-invalid-price)
    
    (ok (map-set slots slot-id
      (merge slot-data { price: new-price })
    ))
  )
)

;; Track airport capacity usage
(define-public (update-airport-capacity 
    (airport (string-ascii 4))
    (time uint)
    (used uint)
    (available uint)
    (is-peak bool)
  )
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set airport-usage
      { airport-code: airport, time-slot: time }
      {
        slots-used: used,
        slots-available: available,
        peak-hour: is-peak
      }
    ))
  )
)

;; Emergency slot reallocation (regulatory override)
(define-public (emergency-reallocate (slot-id uint) (new-owner principal))
  (let
    (
      (slot-data (unwrap! (map-get? slots slot-id) err-slot-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-airline-verified new-owner) err-airline-not-verified)
    
    (ok (map-set slots slot-id
      (merge slot-data {
        owner: new-owner,
        available: false
      })
    ))
  )
)

;; Set total capacity
(define-public (set-total-capacity (new-capacity uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (var-set total-capacity new-capacity))
  )
)

;; Set peak hour limit
(define-public (set-peak-hour-limit (new-limit uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (var-set peak-hour-limit new-limit))
  )
)


;; title: slot-exchange-manager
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

