;; Blood Inventory Manager Smart Contract
;; Manages hospital blood product inventory, expiration tracking, and emergency procurement

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-status (err u103))
(define-constant err-invalid-input (err u104))
(define-constant err-already-used (err u105))
(define-constant err-expired (err u106))
(define-constant err-insufficient-stock (err u107))
(define-constant err-incompatible-blood-type (err u108))

;; Data Variables
(define-data-var unit-nonce uint u0)
(define-data-var order-nonce uint u0)

;; Blood Type Constants
(define-constant blood-type-a-positive u0)
(define-constant blood-type-a-negative u1)
(define-constant blood-type-b-positive u2)
(define-constant blood-type-b-negative u3)
(define-constant blood-type-ab-positive u4)
(define-constant blood-type-ab-negative u5)
(define-constant blood-type-o-positive u6)
(define-constant blood-type-o-negative u7)

;; Blood Component Types
(define-constant component-whole-blood u0)
(define-constant component-rbc u1)
(define-constant component-plasma u2)
(define-constant component-platelets u3)
(define-constant component-cryoprecipitate u4)

;; Unit Status
(define-constant status-available u0)
(define-constant status-reserved u1)
(define-constant status-used u2)
(define-constant status-expired u3)
(define-constant status-quarantined u4)

;; Order Priority
(define-constant priority-routine u0)
(define-constant priority-urgent u1)
(define-constant priority-emergency u2)

;; Order Status
(define-constant order-pending u0)
(define-constant order-fulfilled u1)
(define-constant order-cancelled u2)

;; Data Maps

;; Blood Unit Records
(define-map blood-units
  { unit-id: uint }
  {
    donor-id: (string-ascii 50),
    blood-type: uint,
    component-type: uint,
    volume-ml: uint,
    collection-date: uint,
    expiration-date: uint,
    storage-location: (string-ascii 100),
    status: uint,
    hospital-id: (string-ascii 50),
    reserved-by: (optional principal),
    used-date: (optional uint),
    used-by: (optional principal)
  }
)

;; Emergency Orders
(define-map emergency-orders
  { order-id: uint }
  {
    requesting-department: (string-ascii 100),
    requester: principal,
    blood-type: uint,
    component-type: uint,
    units-needed: uint,
    priority: uint,
    request-date: uint,
    status: uint,
    fulfilled-date: (optional uint),
    notes: (string-ascii 512)
  }
)

;; Inventory Levels by Blood Type
(define-map inventory-levels
  { blood-type: uint, component-type: uint }
  { 
    available-units: uint,
    reserved-units: uint,
    minimum-level: uint
  }
)

;; Blood Type Inventory Index
(define-map blood-type-units
  { blood-type: uint, component-type: uint }
  { unit-ids: (list 200 uint) }
)

;; Expiring Soon Tracking (units expiring within threshold)
(define-map expiring-soon
  { threshold-blocks: uint }
  { unit-ids: (list 100 uint) }
)

;; Hospital Orders Index
(define-map hospital-orders
  { hospital-id: (string-ascii 50) }
  { order-ids: (list 100 uint) }
)

;; Read-only functions

(define-read-only (get-blood-unit (unit-id uint))
  (map-get? blood-units { unit-id: unit-id })
)

(define-read-only (get-emergency-order (order-id uint))
  (map-get? emergency-orders { order-id: order-id })
)

(define-read-only (get-inventory-level (blood-type uint) (component-type uint))
  (default-to
    { available-units: u0, reserved-units: u0, minimum-level: u0 }
    (map-get? inventory-levels { blood-type: blood-type, component-type: component-type })
  )
)

(define-read-only (get-blood-type-units (blood-type uint) (component-type uint))
  (default-to
    { unit-ids: (list) }
    (map-get? blood-type-units { blood-type: blood-type, component-type: component-type })
  )
)

(define-read-only (get-hospital-orders (hospital-id (string-ascii 50)))
  (default-to
    { order-ids: (list) }
    (map-get? hospital-orders { hospital-id: hospital-id })
  )
)

(define-read-only (get-unit-nonce)
  (var-get unit-nonce)
)

(define-read-only (get-order-nonce)
  (var-get order-nonce)
)

(define-read-only (check-shortage (blood-type uint) (component-type uint))
  (let
    (
      (levels (get-inventory-level blood-type component-type))
    )
    (< (get available-units levels) (get minimum-level levels))
  )
)

;; Public functions

;; Register a new blood unit
(define-public (register-blood-unit
  (donor-id (string-ascii 50))
  (blood-type uint)
  (component-type uint)
  (volume-ml uint)
  (expiration-blocks uint)
  (storage-location (string-ascii 100))
  (hospital-id (string-ascii 50)))
  (let
    (
      (new-unit-id (+ (var-get unit-nonce) u1))
      (current-units (get unit-ids (get-blood-type-units blood-type component-type)))
      (current-levels (get-inventory-level blood-type component-type))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= blood-type blood-type-o-negative) err-invalid-input)
    (asserts! (<= component-type component-cryoprecipitate) err-invalid-input)
    (asserts! (> volume-ml u0) err-invalid-input)
    (asserts! (> expiration-blocks u0) err-invalid-input)
    
    ;; Create blood unit record
    (map-set blood-units
      { unit-id: new-unit-id }
      {
        donor-id: donor-id,
        blood-type: blood-type,
        component-type: component-type,
        volume-ml: volume-ml,
        collection-date: stacks-block-height,
        expiration-date: (+ stacks-block-height expiration-blocks),
        storage-location: storage-location,
        status: status-available,
        hospital-id: hospital-id,
        reserved-by: none,
        used-date: none,
        used-by: none
      }
    )
    
    ;; Update blood type units index
    (map-set blood-type-units
      { blood-type: blood-type, component-type: component-type }
      { unit-ids: (unwrap! (as-max-len? (append current-units new-unit-id) u200) err-invalid-input) }
    )
    
    ;; Update inventory levels
    (map-set inventory-levels
      { blood-type: blood-type, component-type: component-type }
      (merge current-levels { available-units: (+ (get available-units current-levels) u1) })
    )
    
    (var-set unit-nonce new-unit-id)
    (ok new-unit-id)
  )
)

;; Set minimum inventory level
(define-public (set-minimum-level
  (blood-type uint)
  (component-type uint)
  (minimum-level uint))
  (let
    (
      (current-levels (get-inventory-level blood-type component-type))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= blood-type blood-type-o-negative) err-invalid-input)
    (asserts! (<= component-type component-cryoprecipitate) err-invalid-input)
    
    (map-set inventory-levels
      { blood-type: blood-type, component-type: component-type }
      (merge current-levels { minimum-level: minimum-level })
    )
    (ok true)
  )
)

;; Reserve a blood unit
(define-public (reserve-blood-unit (unit-id uint))
  (let
    (
      (unit (unwrap! (get-blood-unit unit-id) err-not-found))
      (current-levels (get-inventory-level (get blood-type unit) (get component-type unit)))
    )
    (asserts! (is-eq (get status unit) status-available) err-invalid-status)
    (asserts! (> (get expiration-date unit) stacks-block-height) err-expired)
    
    ;; Update unit status
    (map-set blood-units
      { unit-id: unit-id }
      (merge unit {
        status: status-reserved,
        reserved-by: (some tx-sender)
      })
    )
    
    ;; Update inventory levels
    (map-set inventory-levels
      { blood-type: (get blood-type unit), component-type: (get component-type unit) }
      (merge current-levels {
        available-units: (- (get available-units current-levels) u1),
        reserved-units: (+ (get reserved-units current-levels) u1)
      })
    )
    
    (ok true)
  )
)

;; Use a blood unit (mark as transfused)
(define-public (use-blood-unit (unit-id uint))
  (let
    (
      (unit (unwrap! (get-blood-unit unit-id) err-not-found))
      (current-levels (get-inventory-level (get blood-type unit) (get component-type unit)))
    )
    (asserts! (or (is-eq (get status unit) status-reserved)
                  (is-eq (get status unit) status-available)) err-invalid-status)
    (asserts! (> (get expiration-date unit) stacks-block-height) err-expired)
    
    ;; Update unit status
    (map-set blood-units
      { unit-id: unit-id }
      (merge unit {
        status: status-used,
        used-date: (some stacks-block-height),
        used-by: (some tx-sender)
      })
    )
    
    ;; Update inventory levels
    (map-set inventory-levels
      { blood-type: (get blood-type unit), component-type: (get component-type unit) }
      (if (is-eq (get status unit) status-reserved)
        (merge current-levels {
          reserved-units: (- (get reserved-units current-levels) u1)
        })
        (merge current-levels {
          available-units: (- (get available-units current-levels) u1)
        })
      )
    )
    
    (ok true)
  )
)

;; Mark expired units
(define-public (mark-unit-expired (unit-id uint))
  (let
    (
      (unit (unwrap! (get-blood-unit unit-id) err-not-found))
      (current-levels (get-inventory-level (get blood-type unit) (get component-type unit)))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= (get expiration-date unit) stacks-block-height) err-invalid-status)
    (asserts! (not (is-eq (get status unit) status-used)) err-already-used)
    
    ;; Update unit status
    (map-set blood-units
      { unit-id: unit-id }
      (merge unit { status: status-expired })
    )
    
    ;; Update inventory levels
    (map-set inventory-levels
      { blood-type: (get blood-type unit), component-type: (get component-type unit) }
      (if (is-eq (get status unit) status-available)
        (merge current-levels {
          available-units: (- (get available-units current-levels) u1)
        })
        (if (is-eq (get status unit) status-reserved)
          (merge current-levels {
            reserved-units: (- (get reserved-units current-levels) u1)
          })
          current-levels
        )
      )
    )
    
    (ok true)
  )
)

;; Create emergency order
(define-public (create-emergency-order
  (requesting-department (string-ascii 100))
  (blood-type uint)
  (component-type uint)
  (units-needed uint)
  (priority uint)
  (hospital-id (string-ascii 50))
  (notes (string-ascii 512)))
  (let
    (
      (new-order-id (+ (var-get order-nonce) u1))
      (current-orders (get order-ids (get-hospital-orders hospital-id)))
    )
    (asserts! (<= blood-type blood-type-o-negative) err-invalid-input)
    (asserts! (<= component-type component-cryoprecipitate) err-invalid-input)
    (asserts! (> units-needed u0) err-invalid-input)
    (asserts! (<= priority priority-emergency) err-invalid-input)
    
    ;; Create emergency order
    (map-set emergency-orders
      { order-id: new-order-id }
      {
        requesting-department: requesting-department,
        requester: tx-sender,
        blood-type: blood-type,
        component-type: component-type,
        units-needed: units-needed,
        priority: priority,
        request-date: stacks-block-height,
        status: order-pending,
        fulfilled-date: none,
        notes: notes
      }
    )
    
    ;; Update hospital orders index
    (map-set hospital-orders
      { hospital-id: hospital-id }
      { order-ids: (unwrap! (as-max-len? (append current-orders new-order-id) u100) err-invalid-input) }
    )
    
    (var-set order-nonce new-order-id)
    (ok new-order-id)
  )
)

;; Fulfill emergency order
(define-public (fulfill-emergency-order (order-id uint))
  (let
    (
      (order (unwrap! (get-emergency-order order-id) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-eq (get status order) order-pending) err-invalid-status)
    
    (map-set emergency-orders
      { order-id: order-id }
      (merge order {
        status: order-fulfilled,
        fulfilled-date: (some stacks-block-height)
      })
    )
    (ok true)
  )
)

;; Cancel emergency order
(define-public (cancel-emergency-order (order-id uint))
  (let
    (
      (order (unwrap! (get-emergency-order order-id) err-not-found))
    )
    (asserts! (or (is-eq tx-sender contract-owner)
                  (is-eq tx-sender (get requester order))) err-unauthorized)
    (asserts! (is-eq (get status order) order-pending) err-invalid-status)
    
    (map-set emergency-orders
      { order-id: order-id }
      (merge order { status: order-cancelled })
    )
    (ok true)
  )
)

;; Release reservation
(define-public (release-reservation (unit-id uint))
  (let
    (
      (unit (unwrap! (get-blood-unit unit-id) err-not-found))
      (current-levels (get-inventory-level (get blood-type unit) (get component-type unit)))
    )
    (asserts! (is-eq (get status unit) status-reserved) err-invalid-status)
    (asserts! (is-eq (some tx-sender) (get reserved-by unit)) err-unauthorized)
    
    ;; Update unit status
    (map-set blood-units
      { unit-id: unit-id }
      (merge unit {
        status: status-available,
        reserved-by: none
      })
    )
    
    ;; Update inventory levels
    (map-set inventory-levels
      { blood-type: (get blood-type unit), component-type: (get component-type unit) }
      (merge current-levels {
        available-units: (+ (get available-units current-levels) u1),
        reserved-units: (- (get reserved-units current-levels) u1)
      })
    )
    
    (ok true)
  )
)

