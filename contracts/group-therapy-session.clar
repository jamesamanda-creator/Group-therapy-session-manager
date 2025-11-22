;; Group Therapy Session Manager Contract
;; Coordinate group therapy sessions with participant management and outcomes tracking

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u500))
(define-constant err-not-found (err u501))
(define-constant err-unauthorized (err u502))
(define-constant err-session-full (err u503))
(define-constant err-already-joined (err u504))
(define-constant err-session-started (err u505))

;; Data Variables
(define-data-var next-group-id uint u1)
(define-data-var next-session-id uint u1)

;; Data Maps
(define-map therapy-groups
  { group-id: uint }
  {
    facilitator: principal,
    group-name: (string-ascii 100),
    therapy-type: (string-ascii 50),
    max-participants: uint,
    current-participants: uint,
    created-at: uint,
    active: bool
  }
)

(define-map group-sessions
  { session-id: uint }
  {
    group-id: uint,
    facilitator: principal,
    scheduled-time: uint,
    duration: uint,
    session-plan: (buff 32),
    status: (string-ascii 20),
    attendance-count: uint
  }
)

(define-map participant-enrollments
  { group-id: uint, participant: principal }
  {
    enrolled-at: uint,
    attendance-count: uint,
    completion-status: (string-ascii 20),
    progress-notes: (buff 32)
  }
)

(define-map session-attendance
  { session-id: uint, participant: principal }
  {
    attended: bool,
    participation-level: uint,
    feedback-hash: (buff 32),
    recorded-at: uint
  }
)

(define-map facilitators
  { facilitator: principal }
  {
    certified: bool,
    specialties: (list 5 (string-ascii 50)),
    groups-facilitated: uint,
    total-sessions: uint,
    rating-average: uint
  }
)

(define-map session-outcomes
  { session-id: uint }
  {
    facilitator-notes: (buff 32),
    group-dynamics: uint,
    objectives-met: bool,
    follow-up-needed: (list 10 principal),
    completed-at: uint
  }
)

;; Facilitator Management Functions
(define-public (register-facilitator (specialties (list 5 (string-ascii 50))))
  (begin
    (map-set facilitators
      { facilitator: tx-sender }
      {
        certified: false,
        specialties: specialties,
        groups-facilitated: u0,
        total-sessions: u0,
        rating-average: u0
      }
    )
    (ok true)
  )
)

(define-public (certify-facilitator (facilitator principal))
  (let
    (
      (facilitator-data (unwrap! (map-get? facilitators { facilitator: facilitator }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set facilitators
      { facilitator: facilitator }
      (merge facilitator-data { certified: true })
    )
    (ok true)
  )
)

;; Group Management Functions
(define-public (create-therapy-group (group-name (string-ascii 100)) (therapy-type (string-ascii 50)) (max-participants uint))
  (let
    (
      (group-id (var-get next-group-id))
      (facilitator-data (unwrap! (map-get? facilitators { facilitator: tx-sender }) err-unauthorized))
    )
    (asserts! (get certified facilitator-data) err-unauthorized)
    
    (map-set therapy-groups
      { group-id: group-id }
      {
        facilitator: tx-sender,
        group-name: group-name,
        therapy-type: therapy-type,
        max-participants: max-participants,
        current-participants: u0,
        created-at: stacks-block-height,
        active: true
      }
    )
    
    ;; Update facilitator stats
    (map-set facilitators
      { facilitator: tx-sender }
      (merge facilitator-data { 
        groups-facilitated: (+ (get groups-facilitated facilitator-data) u1)
      })
    )
    
    (var-set next-group-id (+ group-id u1))
    (ok group-id)
  )
)

(define-public (join-therapy-group (group-id uint))
  (let
    (
      (group (unwrap! (map-get? therapy-groups { group-id: group-id }) err-not-found))
    )
    (asserts! (get active group) err-unauthorized)
    (asserts! (< (get current-participants group) (get max-participants group)) err-session-full)
    (asserts! (is-none (map-get? participant-enrollments { group-id: group-id, participant: tx-sender })) err-already-joined)
    
    ;; Create enrollment
    (map-set participant-enrollments
      { group-id: group-id, participant: tx-sender }
      {
        enrolled-at: stacks-block-height,
        attendance-count: u0,
        completion-status: "active",
        progress-notes: 0x
      }
    )
    
    ;; Update group participant count
    (map-set therapy-groups
      { group-id: group-id }
      (merge group { 
        current-participants: (+ (get current-participants group) u1)
      })
    )
    
    (ok true)
  )
)

;; Session Management Functions
(define-public (schedule-group-session (group-id uint) (scheduled-time uint) (duration uint) (session-plan (buff 32)))
  (let
    (
      (group (unwrap! (map-get? therapy-groups { group-id: group-id }) err-not-found))
      (session-id (var-get next-session-id))
    )
    (asserts! (is-eq tx-sender (get facilitator group)) err-unauthorized)
    (asserts! (get active group) err-unauthorized)
    
    (map-set group-sessions
      { session-id: session-id }
      {
        group-id: group-id,
        facilitator: tx-sender,
        scheduled-time: scheduled-time,
        duration: duration,
        session-plan: session-plan,
        status: "scheduled",
        attendance-count: u0
      }
    )
    
    (var-set next-session-id (+ session-id u1))
    (ok session-id)
  )
)

(define-public (start-session (session-id uint))
  (let
    (
      (session (unwrap! (map-get? group-sessions { session-id: session-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get facilitator session)) err-unauthorized)
    (asserts! (is-eq (get status session) "scheduled") err-session-started)
    
    (map-set group-sessions
      { session-id: session-id }
      (merge session { status: "in-progress" })
    )
    (ok true)
  )
)

(define-public (record-attendance (session-id uint) (participant principal) (participation-level uint) (feedback-hash (buff 32)))
  (let
    (
      (session (unwrap! (map-get? group-sessions { session-id: session-id }) err-not-found))
      (enrollment (unwrap! (map-get? participant-enrollments 
        { group-id: (get group-id session), participant: participant }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get facilitator session)) err-unauthorized)
    (asserts! (and (>= participation-level u1) (<= participation-level u5)) err-unauthorized)
    
    ;; Record attendance
    (map-set session-attendance
      { session-id: session-id, participant: participant }
      {
        attended: true,
        participation-level: participation-level,
        feedback-hash: feedback-hash,
        recorded-at: stacks-block-height
      }
    )
    
    ;; Update enrollment stats
    (map-set participant-enrollments
      { group-id: (get group-id session), participant: participant }
      (merge enrollment {
        attendance-count: (+ (get attendance-count enrollment) u1)
      })
    )
    
    ;; Update session attendance count
    (map-set group-sessions
      { session-id: session-id }
      (merge session {
        attendance-count: (+ (get attendance-count session) u1)
      })
    )
    
    (ok true)
  )
)

(define-public (complete-session (session-id uint) (facilitator-notes (buff 32)) (group-dynamics uint) (objectives-met bool) (follow-up-needed (list 10 principal)))
  (let
    (
      (session (unwrap! (map-get? group-sessions { session-id: session-id }) err-not-found))
      (facilitator-data (unwrap! (map-get? facilitators { facilitator: tx-sender }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get facilitator session)) err-unauthorized)
    (asserts! (is-eq (get status session) "in-progress") err-unauthorized)
    (asserts! (and (>= group-dynamics u1) (<= group-dynamics u10)) err-unauthorized)
    
    ;; Update session status
    (map-set group-sessions
      { session-id: session-id }
      (merge session { status: "completed" })
    )
    
    ;; Record outcomes
    (map-set session-outcomes
      { session-id: session-id }
      {
        facilitator-notes: facilitator-notes,
        group-dynamics: group-dynamics,
        objectives-met: objectives-met,
        follow-up-needed: follow-up-needed,
        completed-at: stacks-block-height
      }
    )
    
    ;; Update facilitator stats
    (map-set facilitators
      { facilitator: tx-sender }
      (merge facilitator-data {
        total-sessions: (+ (get total-sessions facilitator-data) u1)
      })
    )
    
    (ok true)
  )
)

;; Read-only Functions
(define-read-only (get-therapy-group (group-id uint))
  (map-get? therapy-groups { group-id: group-id })
)

(define-read-only (get-group-session (session-id uint))
  (map-get? group-sessions { session-id: session-id })
)

(define-read-only (get-participant-enrollment (group-id uint) (participant principal))
  (map-get? participant-enrollments { group-id: group-id, participant: participant })
)

(define-read-only (get-session-attendance-record (session-id uint) (participant principal))
  (map-get? session-attendance { session-id: session-id, participant: participant })
)

(define-read-only (get-facilitator-profile (facilitator principal))
  (map-get? facilitators { facilitator: facilitator })
)

(define-read-only (get-session-outcomes (session-id uint))
  (map-get? session-outcomes { session-id: session-id })
)

(define-read-only (is-group-full (group-id uint))
  (match (map-get? therapy-groups { group-id: group-id })
    group (>= (get current-participants group) (get max-participants group))
    true
  )
)