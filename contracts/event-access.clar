;; Event Access Contract
;; Manages exclusive access to events and content

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u300))
(define-constant ERR-EVENT-NOT-FOUND (err u301))
(define-constant ERR-ACCESS-DENIED (err u302))
(define-constant ERR-EVENT-FULL (err u303))
(define-constant ERR-INVALID-INPUT (err u304))
(define-constant ERR-EVENT-EXPIRED (err u305))
(define-constant ERR-ALREADY-REGISTERED (err u306))

;; Access Levels
(define-constant ACCESS-GENERAL u1)
(define-constant ACCESS-VIP u2)
(define-constant ACCESS-PREMIUM u3)
(define-constant ACCESS-EXCLUSIVE u4)

;; Data Variables
(define-data-var next-event-id uint u1)
(define-data-var next-ticket-id uint u1)

;; Data Maps
(define-map events
  { event-id: uint }
  {
    name: (string-ascii 64),
    description: (string-ascii 256),
    creator: principal,
    start-time: uint,
    end-time: uint,
    max-capacity: uint,
    current-attendees: uint,
    access-level-required: uint,
    tier-required: uint,
    points-required: uint,
    active: bool,
    location: (string-ascii 128),
    event-type: (string-ascii 32)
  }
)

(define-map event-tickets
  { ticket-id: uint }
  {
    event-id: uint,
    holder: principal,
    access-level: uint,
    issued-at: uint,
    used: bool,
    transferable: bool
  }
)

(define-map event-registrations
  { event-id: uint, attendee: principal }
  {
    registration-time: uint,
    access-level: uint,
    ticket-id: uint,
    checked-in: bool
  }
)

(define-map user-events
  { user: principal }
  { event-ids: (list 100 uint) }
)

(define-map event-waitlist
  { event-id: uint, user: principal }
  {
    joined-at: uint,
    priority: uint
  }
)

;; Private Functions
(define-private (is-event-creator (event-id uint) (user principal))
  (match (map-get? events { event-id: event-id })
    event-data (is-eq (get creator event-data) user)
    false
  )
)

(define-private (is-event-active (event-id uint))
  (match (map-get? events { event-id: event-id })
    event-data
      (and
        (get active event-data)
        (>= (get end-time event-data) block-height)
      )
    false
  )
)

(define-private (has-event-access (user principal) (event-id uint))
  (match (map-get? events { event-id: event-id })
    event-data
      (let
        (
          ;; This would typically check loyalty contract
          (user-tier u3) ;; Placeholder - would call loyalty contract
          (user-points u5000) ;; Placeholder - would call loyalty contract
        )
        (and
          (>= user-tier (get tier-required event-data))
          (>= user-points (get points-required event-data))
        )
      )
    false
  )
)

;; Public Functions

;; Create a new event
(define-public (create-event
  (name (string-ascii 64))
  (description (string-ascii 256))
  (start-time uint)
  (end-time uint)
  (max-capacity uint)
  (access-level-required uint)
  (tier-required uint)
  (points-required uint)
  (location (string-ascii 128))
  (event-type (string-ascii 32))
)
  (let
    (
      (event-id (var-get next-event-id))
    )
    (asserts! (> (len name) u0) ERR-INVALID-INPUT)
    (asserts! (> end-time start-time) ERR-INVALID-INPUT)
    (asserts! (> max-capacity u0) ERR-INVALID-INPUT)
    (asserts! (and (>= access-level-required ACCESS-GENERAL) (<= access-level-required ACCESS-EXCLUSIVE)) ERR-INVALID-INPUT)

    (map-set events
      { event-id: event-id }
      {
        name: name,
        description: description,
        creator: tx-sender,
        start-time: start-time,
        end-time: end-time,
        max-capacity: max-capacity,
        current-attendees: u0,
        access-level-required: access-level-required,
        tier-required: tier-required,
        points-required: points-required,
        active: true,
        location: location,
        event-type: event-type
      }
    )

    (var-set next-event-id (+ event-id u1))

    (ok event-id)
  )
)

;; Register for an event
(define-public (register-for-event (event-id uint))
  (let
    (
      (event-data (unwrap! (map-get? events { event-id: event-id }) ERR-EVENT-NOT-FOUND))
      (ticket-id (var-get next-ticket-id))
      (existing-registration (map-get? event-registrations { event-id: event-id, attendee: tx-sender }))
    )
    (asserts! (is-none existing-registration) ERR-ALREADY-REGISTERED)
    (asserts! (is-event-active event-id) ERR-EVENT-EXPIRED)
    (asserts! (< (get current-attendees event-data) (get max-capacity event-data)) ERR-EVENT-FULL)
    (asserts! (has-event-access tx-sender event-id) ERR-ACCESS-DENIED)

    ;; Create ticket
    (map-set event-tickets
      { ticket-id: ticket-id }
      {
        event-id: event-id,
        holder: tx-sender,
        access-level: (get access-level-required event-data),
        issued-at: block-height,
        used: false,
        transferable: true
      }
    )

    ;; Register attendee
    (map-set event-registrations
      { event-id: event-id, attendee: tx-sender }
      {
        registration-time: block-height,
        access-level: (get access-level-required event-data),
        ticket-id: ticket-id,
        checked-in: false
      }
    )

    ;; Update event attendee count
    (map-set events
      { event-id: event-id }
      (merge event-data
        { current-attendees: (+ (get current-attendees event-data) u1) }
      )
    )

    ;; Update user events list
    (let
      (
        (current-events (default-to (list)
          (get event-ids (map-get? user-events { user: tx-sender }))
        ))
      )
      (map-set user-events
        { user: tx-sender }
        { event-ids: (unwrap! (as-max-len? (append current-events event-id) u100) ERR-INVALID-INPUT) }
      )
    )

    (var-set next-ticket-id (+ ticket-id u1))

    (ok ticket-id)
  )
)

;; Join event waitlist
(define-public (join-waitlist (event-id uint))
  (let
    (
      (event-data (unwrap! (map-get? events { event-id: event-id }) ERR-EVENT-NOT-FOUND))
      (existing-waitlist (map-get? event-waitlist { event-id: event-id, user: tx-sender }))
    )
    (asserts! (is-none existing-waitlist) ERR-ALREADY-REGISTERED)
    (asserts! (is-event-active event-id) ERR-EVENT-EXPIRED)
    (asserts! (>= (get current-attendees event-data) (get max-capacity event-data)) ERR-INVALID-INPUT)

    (map-set event-waitlist
      { event-id: event-id, user: tx-sender }
      {
        joined-at: block-height,
        priority: u1
      }
    )

    (ok true)
  )
)

;; Check in to event
(define-public (check-in (event-id uint))
  (let
    (
      (registration (unwrap!
        (map-get? event-registrations { event-id: event-id, attendee: tx-sender })
        ERR-ACCESS-DENIED
      ))
      (event-data (unwrap! (map-get? events { event-id: event-id }) ERR-EVENT-NOT-FOUND))
    )
    (asserts! (is-event-active event-id) ERR-EVENT-EXPIRED)
    (asserts! (not (get checked-in registration)) ERR-ALREADY-REGISTERED)

    ;; Update registration
    (map-set event-registrations
      { event-id: event-id, attendee: tx-sender }
      (merge registration { checked-in: true })
    )

    ;; Mark ticket as used
    (let
      (
        (ticket-data (unwrap!
          (map-get? event-tickets { ticket-id: (get ticket-id registration) })
          ERR-ACCESS-DENIED
        ))
      )
      (map-set event-tickets
        { ticket-id: (get ticket-id registration) }
        (merge ticket-data { used: true })
      )
    )

    (ok true)
  )
)

;; Transfer ticket
(define-public (transfer-ticket (ticket-id uint) (to principal))
  (let
    (
      (ticket-data (unwrap! (map-get? event-tickets { ticket-id: ticket-id }) ERR-ACCESS-DENIED))
    )
    (asserts! (is-eq tx-sender (get holder ticket-data)) ERR-NOT-AUTHORIZED)
    (asserts! (get transferable ticket-data) ERR-ACCESS-DENIED)
    (asserts! (not (get used ticket-data)) ERR-ACCESS-DENIED)

    ;; Update ticket holder
    (map-set event-tickets
      { ticket-id: ticket-id }
      (merge ticket-data { holder: to })
    )

    ;; Update registration
    (let
      (
        (event-id (get event-id ticket-data))
        (registration (unwrap!
          (map-get? event-registrations { event-id: event-id, attendee: tx-sender })
          ERR-ACCESS-DENIED
        ))
      )
      ;; Remove old registration
      (map-delete event-registrations { event-id: event-id, attendee: tx-sender })

      ;; Create new registration
      (map-set event-registrations
        { event-id: event-id, attendee: to }
        (merge registration { registration-time: block-height })
      )
    )

    (ok true)
  )
)

;; Read-only Functions

;; Get event details
(define-read-only (get-event (event-id uint))
  (map-get? events { event-id: event-id })
)

;; Get ticket details
(define-read-only (get-ticket (ticket-id uint))
  (map-get? event-tickets { ticket-id: ticket-id })
)

;; Get user's registration for event
(define-read-only (get-registration (event-id uint) (user principal))
  (map-get? event-registrations { event-id: event-id, attendee: user })
)

;; Get user's events
(define-read-only (get-user-events (user principal))
  (get event-ids (map-get? user-events { user: user }))
)

;; Check if user is registered for event
(define-read-only (is-registered (event-id uint) (user principal))
  (is-some (map-get? event-registrations { event-id: event-id, attendee: user }))
)

;; Check if user is on waitlist
(define-read-only (is-on-waitlist (event-id uint) (user principal))
  (is-some (map-get? event-waitlist { event-id: event-id, user: user }))
)

;; Get event capacity info
(define-read-only (get-event-capacity (event-id uint))
  (match (map-get? events { event-id: event-id })
    event-data
      (some {
        max-capacity: (get max-capacity event-data),
        current-attendees: (get current-attendees event-data),
        available-spots: (- (get max-capacity event-data) (get current-attendees event-data))
      })
    none
  )
)

;; Get next event ID
(define-read-only (get-next-event-id)
  (var-get next-event-id)
)

;; Get access level name
(define-read-only (get-access-level-name (level uint))
  (if (is-eq level ACCESS-EXCLUSIVE)
    "Exclusive"
    (if (is-eq level ACCESS-PREMIUM)
      "Premium"
      (if (is-eq level ACCESS-VIP)
        "VIP"
        "General"
      )
    )
  )
)
