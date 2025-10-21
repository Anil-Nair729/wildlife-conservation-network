;; title: conservation-coordination
;; version: 1.0.0
;; summary: Coordinates citizen science projects, volunteer management, and habitat protection initiatives
;; description: This contract manages the core coordination functions of the wildlife conservation platform including citizen science project registration, volunteer participation tracking, habitat protection initiatives, and species monitoring data collection.

;; constants
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_PROJECT_NOT_FOUND (err u101))
(define-constant ERR_ALREADY_JOINED (err u102))
(define-constant ERR_NOT_PROJECT_MEMBER (err u103))
(define-constant ERR_INVALID_DATA (err u104))
(define-constant ERR_PROJECT_INACTIVE (err u105))
(define-constant ERR_INSUFFICIENT_REPUTATION (err u106))
(define-constant ERR_DATA_ALREADY_VALIDATED (err u107))
(define-constant ERR_CANNOT_VALIDATE_OWN_DATA (err u108))

(define-constant PROJECT_STATUS_ACTIVE u1)
(define-constant PROJECT_STATUS_COMPLETED u2)
(define-constant PROJECT_STATUS_PAUSED u3)

(define-constant DATA_STATUS_PENDING u1)
(define-constant DATA_STATUS_VALIDATED u2)
(define-constant DATA_STATUS_REJECTED u3)

(define-constant MIN_REPUTATION_FOR_VALIDATION u50)
(define-constant VALIDATION_REWARD u10)
(define-constant DATA_SUBMISSION_REWARD u5)

;; data vars
(define-data-var project-counter uint u0)
(define-data-var data-counter uint u0)
(define-data-var contract-owner principal tx-sender)

;; data maps
(define-map projects
  { project-id: uint }
  {
    name: (string-ascii 100),
    description: (string-ascii 500),
    creator: principal,
    location: (string-ascii 100),
    species-focus: (string-ascii 100),
    status: uint,
    created-at: uint,
    volunteer-count: uint,
    data-points-collected: uint,
    funding-required: uint
  }
)

(define-map project-volunteers
  { project-id: uint, volunteer: principal }
  {
    joined-at: uint,
    contributions: uint,
    role: (string-ascii 50)
  }
)

(define-map volunteers
  { volunteer: principal }
  {
    reputation: uint,
    total-contributions: uint,
    projects-joined: uint,
    certifications: (list 10 (string-ascii 50)),
    created-at: uint
  }
)

(define-map scientific-data
  { data-id: uint }
  {
    project-id: uint,
    contributor: principal,
    data-type: (string-ascii 50),
    location: (string-ascii 100),
    observations: (string-ascii 1000),
    timestamp: uint,
    status: uint,
    validator: (optional principal),
    validation-notes: (optional (string-ascii 500))
  }
)

(define-map habitat-zones
  { zone-id: uint }
  {
    name: (string-ascii 100),
    coordinates: (string-ascii 200),
    area-size: uint,
    protection-status: (string-ascii 50),
    monitoring-projects: (list 20 uint),
    last-assessment: uint
  }
)

;; public functions

;; Register a new conservation project
(define-public (register-project (name (string-ascii 100)) 
                                (description (string-ascii 500))
                                (location (string-ascii 100))
                                (species-focus (string-ascii 100))
                                (funding-required uint))
  (let 
    (
      (project-id (+ (var-get project-counter) u1))
    )
    (map-set projects
      { project-id: project-id }
      {
        name: name,
        description: description,
        creator: tx-sender,
        location: location,
        species-focus: species-focus,
        status: PROJECT_STATUS_ACTIVE,
        created-at: burn-block-height,
        volunteer-count: u0,
        data-points-collected: u0,
        funding-required: funding-required
      }
    )
    (var-set project-counter project-id)
    (ok project-id)
  )
)

;; Join a conservation project as a volunteer
(define-public (join-project (project-id uint) (role (string-ascii 50)))
  (let 
    (
      (project (unwrap! (map-get? projects { project-id: project-id }) ERR_PROJECT_NOT_FOUND))
      (existing-membership (map-get? project-volunteers { project-id: project-id, volunteer: tx-sender }))
    )
    (asserts! (is-none existing-membership) ERR_ALREADY_JOINED)
    (asserts! (is-eq (get status project) PROJECT_STATUS_ACTIVE) ERR_PROJECT_INACTIVE)
    
    ;; Add volunteer to project
    (map-set project-volunteers
      { project-id: project-id, volunteer: tx-sender }
      {
        joined-at: burn-block-height,
        contributions: u0,
        role: role
      }
    )
    
    ;; Update project volunteer count
    (map-set projects
      { project-id: project-id }
      (merge project { volunteer-count: (+ (get volunteer-count project) u1) })
    )
    
    ;; Create or update volunteer profile
    (match (map-get? volunteers { volunteer: tx-sender })
      volunteer-data
      (map-set volunteers
        { volunteer: tx-sender }
        (merge volunteer-data { projects-joined: (+ (get projects-joined volunteer-data) u1) })
      )
      (map-set volunteers
        { volunteer: tx-sender }
        {
          reputation: u10,
          total-contributions: u0,
          projects-joined: u1,
          certifications: (list),
          created-at: burn-block-height
        }
      )
    )
    (ok true)
  )
)

;; Submit scientific data for a project
(define-public (submit-data (project-id uint)
                           (data-type (string-ascii 50))
                           (location (string-ascii 100))
                           (observations (string-ascii 1000)))
  (let 
    (
      (project (unwrap! (map-get? projects { project-id: project-id }) ERR_PROJECT_NOT_FOUND))
      (membership (unwrap! (map-get? project-volunteers { project-id: project-id, volunteer: tx-sender }) ERR_NOT_PROJECT_MEMBER))
      (data-id (+ (var-get data-counter) u1))
    )
    (asserts! (is-eq (get status project) PROJECT_STATUS_ACTIVE) ERR_PROJECT_INACTIVE)
    
    ;; Store scientific data
    (map-set scientific-data
      { data-id: data-id }
      {
        project-id: project-id,
        contributor: tx-sender,
        data-type: data-type,
        location: location,
        observations: observations,
        timestamp: burn-block-height,
        status: DATA_STATUS_PENDING,
        validator: none,
        validation-notes: none
      }
    )
    
    ;; Update counters and volunteer contributions
    (var-set data-counter data-id)
    
    (map-set project-volunteers
      { project-id: project-id, volunteer: tx-sender }
      (merge membership { contributions: (+ (get contributions membership) u1) })
    )
    
    (map-set projects
      { project-id: project-id }
      (merge project { data-points-collected: (+ (get data-points-collected project) u1) })
    )
    
    ;; Reward contributor
    (try! (reward-volunteer tx-sender DATA_SUBMISSION_REWARD))
    (ok data-id)
  )
)

;; Validate submitted scientific data
(define-public (validate-data (data-id uint) (approved bool) (notes (string-ascii 500)))
  (let 
    (
      (data (unwrap! (map-get? scientific-data { data-id: data-id }) ERR_INVALID_DATA))
      (validator-profile (unwrap! (map-get? volunteers { volunteer: tx-sender }) ERR_UNAUTHORIZED))
    )
    (asserts! (not (is-eq (get contributor data) tx-sender)) ERR_CANNOT_VALIDATE_OWN_DATA)
    (asserts! (is-eq (get status data) DATA_STATUS_PENDING) ERR_DATA_ALREADY_VALIDATED)
    (asserts! (>= (get reputation validator-profile) MIN_REPUTATION_FOR_VALIDATION) ERR_INSUFFICIENT_REPUTATION)
    
    ;; Update data status
    (map-set scientific-data
      { data-id: data-id }
      (merge data {
        status: (if approved DATA_STATUS_VALIDATED DATA_STATUS_REJECTED),
        validator: (some tx-sender),
        validation-notes: (some notes)
      })
    )
    
    ;; Reward validator
    (try! (reward-volunteer tx-sender VALIDATION_REWARD))
    
    ;; If approved, reward original contributor
    (if approved
      (reward-volunteer (get contributor data) DATA_SUBMISSION_REWARD)
      (ok true)
    )
  )
)

;; Update project status
(define-public (update-project-status (project-id uint) (new-status uint))
  (let 
    (
      (project (unwrap! (map-get? projects { project-id: project-id }) ERR_PROJECT_NOT_FOUND))
    )
    (asserts! (or (is-eq tx-sender (get creator project)) (is-eq tx-sender (var-get contract-owner))) ERR_UNAUTHORIZED)
    
    (map-set projects
      { project-id: project-id }
      (merge project { status: new-status })
    )
    (ok true)
  )
)

;; Private helper function to reward volunteers
(define-private (reward-volunteer (volunteer principal) (amount uint))
  (match (map-get? volunteers { volunteer: volunteer })
    volunteer-data
    (begin
      (map-set volunteers
        { volunteer: volunteer }
        (merge volunteer-data {
          reputation: (+ (get reputation volunteer-data) amount),
          total-contributions: (+ (get total-contributions volunteer-data) u1)
        })
      )
      (ok true)
    )
    ERR_UNAUTHORIZED
  )
)

;; read only functions

;; Get project information
(define-read-only (get-project (project-id uint))
  (map-get? projects { project-id: project-id })
)

;; Get volunteer profile
(define-read-only (get-volunteer-profile (volunteer principal))
  (map-get? volunteers { volunteer: volunteer })
)

;; Get volunteer membership in project
(define-read-only (get-volunteer-membership (project-id uint) (volunteer principal))
  (map-get? project-volunteers { project-id: project-id, volunteer: volunteer })
)

;; Get scientific data entry
(define-read-only (get-scientific-data (data-id uint))
  (map-get? scientific-data { data-id: data-id })
)

;; Get project counter
(define-read-only (get-project-counter)
  (var-get project-counter)
)

;; Get data counter
(define-read-only (get-data-counter)
  (var-get data-counter)
)

;; Check if user can validate data
(define-read-only (can-validate-data (validator principal))
  (match (map-get? volunteers { volunteer: validator })
    volunteer-data
    (>= (get reputation volunteer-data) MIN_REPUTATION_FOR_VALIDATION)
    false
  )
)
