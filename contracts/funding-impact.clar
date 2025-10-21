;; title: funding-impact
;; version: 1.0.0
;; summary: Manages conservation project funding, donation tracking, and impact measurement
;; description: This contract handles the financial aspects and impact measurement of the wildlife conservation platform including donation collection, fund management, project funding allocation, transparent impact reporting, and recognition systems for contributors and stakeholders.

;; constants
(define-constant ERR_UNAUTHORIZED (err u200))
(define-constant ERR_PROJECT_NOT_FOUND (err u201))
(define-constant ERR_INSUFFICIENT_FUNDS (err u202))
(define-constant ERR_INVALID_AMOUNT (err u203))
(define-constant ERR_ALREADY_FUNDED (err u204))
(define-constant ERR_FUNDING_GOAL_NOT_MET (err u205))
(define-constant ERR_PROJECT_NOT_ACTIVE (err u206))
(define-constant ERR_INVALID_MILESTONE (err u207))
(define-constant ERR_MILESTONE_ALREADY_COMPLETED (err u208))
(define-constant ERR_GRANT_NOT_FOUND (err u209))

(define-constant FUNDING_STATUS_OPEN u1)
(define-constant FUNDING_STATUS_FUNDED u2)
(define-constant FUNDING_STATUS_COMPLETED u3)
(define-constant FUNDING_STATUS_CANCELLED u4)

(define-constant MILESTONE_STATUS_PENDING u1)
(define-constant MILESTONE_STATUS_COMPLETED u2)
(define-constant MILESTONE_STATUS_VERIFIED u3)

(define-constant GRANT_STATUS_ACTIVE u1)
(define-constant GRANT_STATUS_DISTRIBUTED u2)
(define-constant GRANT_STATUS_COMPLETED u3)

(define-constant MIN_DONATION_AMOUNT u1000000) ;; 1 STX in microSTX
(define-constant PLATFORM_FEE_PERCENTAGE u5) ;; 5%
(define-constant IMPACT_REWARD_MULTIPLIER u2)

;; data vars
(define-data-var funding-counter uint u0)
(define-data-var grant-counter uint u0)
(define-data-var contract-owner principal tx-sender)
(define-data-var total-donations uint u0)
(define-data-var total-projects-funded uint u0)
(define-data-var platform-treasury uint u0)

;; data maps
(define-map project-funding
  { project-id: uint }
  {
    funding-goal: uint,
    current-funding: uint,
    donor-count: uint,
    status: uint,
    created-at: uint,
    deadline: uint,
    milestones-count: uint,
    completed-milestones: uint,
    impact-score: uint
  }
)

(define-map donations
  { donor: principal, project-id: uint }
  {
    amount: uint,
    timestamp: uint,
    recognition-level: (string-ascii 50)
  }
)

(define-map project-donors
  { project-id: uint, donor-id: uint }
  {
    donor: principal,
    amount: uint,
    donation-date: uint
  }
)

(define-map funding-milestones
  { project-id: uint, milestone-id: uint }
  {
    description: (string-ascii 500),
    funding-amount: uint,
    target-date: uint,
    status: uint,
    completion-evidence: (optional (string-ascii 1000)),
    impact-metrics: (optional (string-ascii 500)),
    completed-at: (optional uint)
  }
)

(define-map impact-reports
  { project-id: uint, report-id: uint }
  {
    reporting-period: (string-ascii 50),
    species-impact: (string-ascii 500),
    habitat-impact: (string-ascii 500),
    community-engagement: uint,
    scientific-data-collected: uint,
    conservation-outcomes: (string-ascii 1000),
    verified: bool,
    created-at: uint
  }
)

(define-map grants
  { grant-id: uint }
  {
    name: (string-ascii 100),
    description: (string-ascii 500),
    total-amount: uint,
    allocated-amount: uint,
    eligible-projects: (list 50 uint),
    criteria: (string-ascii 500),
    status: uint,
    created-at: uint,
    deadline: uint
  }
)

(define-map donor-profiles
  { donor: principal }
  {
    total-donated: uint,
    projects-supported: uint,
    recognition-points: uint,
    preferred-causes: (list 10 (string-ascii 50)),
    impact-following: (list 20 uint),
    created-at: uint
  }
)

;; public functions

;; Initialize funding campaign for a project
(define-public (initialize-project-funding (project-id uint)
                                          (funding-goal uint)
                                          (deadline uint))
  (begin
    (asserts! (> funding-goal u0) ERR_INVALID_AMOUNT)
    (asserts! (> deadline burn-block-height) ERR_INVALID_AMOUNT)
    (asserts! (is-none (map-get? project-funding { project-id: project-id })) ERR_ALREADY_FUNDED)
    
    (map-set project-funding
      { project-id: project-id }
      {
        funding-goal: funding-goal,
        current-funding: u0,
        donor-count: u0,
        status: FUNDING_STATUS_OPEN,
        created-at: burn-block-height,
        deadline: deadline,
        milestones-count: u0,
        completed-milestones: u0,
        impact-score: u0
      }
    )
    (ok project-id)
  )
)

;; Donate STX to a conservation project
(define-public (donate-to-project (project-id uint) (amount uint))
  (let 
    (
      (project-funding-data (unwrap! (map-get? project-funding { project-id: project-id }) ERR_PROJECT_NOT_FOUND))
      (platform-fee (/ (* amount PLATFORM_FEE_PERCENTAGE) u100))
      (net-donation (- amount platform-fee))
      (existing-donation (map-get? donations { donor: tx-sender, project-id: project-id }))
    )
    (asserts! (>= amount MIN_DONATION_AMOUNT) ERR_INVALID_AMOUNT)
    (asserts! (is-eq (get status project-funding-data) FUNDING_STATUS_OPEN) ERR_PROJECT_NOT_ACTIVE)
    (asserts! (< burn-block-height (get deadline project-funding-data)) ERR_FUNDING_GOAL_NOT_MET)
    
    ;; Transfer STX from donor
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    
    ;; Update platform treasury
    (var-set platform-treasury (+ (var-get platform-treasury) platform-fee))
    
    ;; Update or create donation record
    (match existing-donation
      donation-data
      (map-set donations
        { donor: tx-sender, project-id: project-id }
        (merge donation-data { amount: (+ (get amount donation-data) net-donation) })
      )
      (begin
        (map-set donations
          { donor: tx-sender, project-id: project-id }
          {
            amount: net-donation,
            timestamp: burn-block-height,
            recognition-level: (calculate-recognition-level net-donation)
          }
        )
        ;; Update donor count
        (map-set project-funding
          { project-id: project-id }
          (merge project-funding-data { donor-count: (+ (get donor-count project-funding-data) u1) })
        )
      )
    )
    
    ;; Update project funding
    (let 
      (
        (updated-funding (+ (get current-funding project-funding-data) net-donation))
        (new-status (if (>= updated-funding (get funding-goal project-funding-data)) FUNDING_STATUS_FUNDED FUNDING_STATUS_OPEN))
      )
      (map-set project-funding
        { project-id: project-id }
        (merge project-funding-data {
          current-funding: updated-funding,
          status: new-status
        })
      )
      
      ;; Update donor profile
      (unwrap-panic (update-donor-profile tx-sender net-donation))
      
      ;; Update global stats
      (var-set total-donations (+ (var-get total-donations) net-donation))
      (if (is-eq new-status FUNDING_STATUS_FUNDED)
        (begin
          (var-set total-projects-funded (+ (var-get total-projects-funded) u1))
          (ok net-donation)
        )
        (ok net-donation)
      )
    )
  )
)

;; Create funding milestone for a project
(define-public (create-milestone (project-id uint)
                                (milestone-id uint)
                                (description (string-ascii 500))
                                (funding-amount uint)
                                (target-date uint))
  (let 
    (
      (project-funding-data (unwrap! (map-get? project-funding { project-id: project-id }) ERR_PROJECT_NOT_FOUND))
    )
    (asserts! (> funding-amount u0) ERR_INVALID_AMOUNT)
    (asserts! (> target-date burn-block-height) ERR_INVALID_AMOUNT)
    (asserts! (is-none (map-get? funding-milestones { project-id: project-id, milestone-id: milestone-id })) ERR_INVALID_MILESTONE)
    
    (map-set funding-milestones
      { project-id: project-id, milestone-id: milestone-id }
      {
        description: description,
        funding-amount: funding-amount,
        target-date: target-date,
        status: MILESTONE_STATUS_PENDING,
        completion-evidence: none,
        impact-metrics: none,
        completed-at: none
      }
    )
    
    ;; Update milestone count
    (map-set project-funding
      { project-id: project-id }
      (merge project-funding-data { milestones-count: (+ (get milestones-count project-funding-data) u1) })
    )
    (ok milestone-id)
  )
)

;; Complete a funding milestone
(define-public (complete-milestone (project-id uint)
                                  (milestone-id uint)
                                  (evidence (string-ascii 1000))
                                  (impact-metrics (string-ascii 500)))
  (let 
    (
      (milestone (unwrap! (map-get? funding-milestones { project-id: project-id, milestone-id: milestone-id }) ERR_INVALID_MILESTONE))
      (project-funding-data (unwrap! (map-get? project-funding { project-id: project-id }) ERR_PROJECT_NOT_FOUND))
    )
    (asserts! (is-eq (get status milestone) MILESTONE_STATUS_PENDING) ERR_MILESTONE_ALREADY_COMPLETED)
    
    ;; Update milestone
    (map-set funding-milestones
      { project-id: project-id, milestone-id: milestone-id }
      (merge milestone {
        status: MILESTONE_STATUS_COMPLETED,
        completion-evidence: (some evidence),
        impact-metrics: (some impact-metrics),
        completed-at: (some burn-block-height)
      })
    )
    
    ;; Update completed milestones count
    (map-set project-funding
      { project-id: project-id }
      (merge project-funding-data { completed-milestones: (+ (get completed-milestones project-funding-data) u1) })
    )
    
    ;; Calculate impact score bonus
    (try! (update-impact-score project-id IMPACT_REWARD_MULTIPLIER))
    (ok true)
  )
)

;; Submit impact report for a project
(define-public (submit-impact-report (project-id uint)
                                    (report-id uint)
                                    (reporting-period (string-ascii 50))
                                    (species-impact (string-ascii 500))
                                    (habitat-impact (string-ascii 500))
                                    (community-engagement uint)
                                    (scientific-data-collected uint)
                                    (conservation-outcomes (string-ascii 1000)))
  (begin
    (asserts! (is-some (map-get? project-funding { project-id: project-id })) ERR_PROJECT_NOT_FOUND)
    
    (map-set impact-reports
      { project-id: project-id, report-id: report-id }
      {
        reporting-period: reporting-period,
        species-impact: species-impact,
        habitat-impact: habitat-impact,
        community-engagement: community-engagement,
        scientific-data-collected: scientific-data-collected,
        conservation-outcomes: conservation-outcomes,
        verified: false,
        created-at: burn-block-height
      }
    )
    (ok report-id)
  )
)

;; Create a conservation grant
(define-public (create-grant (name (string-ascii 100))
                            (description (string-ascii 500))
                            (total-amount uint)
                            (criteria (string-ascii 500))
                            (deadline uint))
  (let 
    (
      (grant-id (+ (var-get grant-counter) u1))
    )
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_UNAUTHORIZED)
    (asserts! (> total-amount u0) ERR_INVALID_AMOUNT)
    
    (map-set grants
      { grant-id: grant-id }
      {
        name: name,
        description: description,
        total-amount: total-amount,
        allocated-amount: u0,
        eligible-projects: (list),
        criteria: criteria,
        status: GRANT_STATUS_ACTIVE,
        created-at: burn-block-height,
        deadline: deadline
      }
    )
    (var-set grant-counter grant-id)
    (ok grant-id)
  )
)

;; Private helper functions

;; Calculate recognition level based on donation amount
(define-private (calculate-recognition-level (amount uint))
  (if (>= amount (* u100 MIN_DONATION_AMOUNT))
    "platinum"
    (if (>= amount (* u50 MIN_DONATION_AMOUNT))
      "gold"
      (if (>= amount (* u20 MIN_DONATION_AMOUNT))
        "silver"
        "bronze"
      )
    )
  )
)

;; Update donor profile
(define-private (update-donor-profile (donor principal) (amount uint))
  (begin
    (match (map-get? donor-profiles { donor: donor })
      profile-data
      (map-set donor-profiles
        { donor: donor }
        (merge profile-data {
          total-donated: (+ (get total-donated profile-data) amount),
          projects-supported: (+ (get projects-supported profile-data) u1),
          recognition-points: (+ (get recognition-points profile-data) (/ amount u1000000))
        })
      )
      (map-set donor-profiles
        { donor: donor }
        {
          total-donated: amount,
          projects-supported: u1,
          recognition-points: (/ amount u1000000),
          preferred-causes: (list),
          impact-following: (list),
          created-at: burn-block-height
        }
      )
    )
    (ok true)
  )
)

;; Update impact score for a project
(define-private (update-impact-score (project-id uint) (multiplier uint))
  (match (map-get? project-funding { project-id: project-id })
    project-data
    (begin
      (map-set project-funding
        { project-id: project-id }
        (merge project-data { impact-score: (+ (get impact-score project-data) (* u10 multiplier)) })
      )
      (ok true)
    )
    ERR_PROJECT_NOT_FOUND
  )
)

;; read only functions

;; Get project funding information
(define-read-only (get-project-funding (project-id uint))
  (map-get? project-funding { project-id: project-id })
)

;; Get donation information
(define-read-only (get-donation (donor principal) (project-id uint))
  (map-get? donations { donor: donor, project-id: project-id })
)

;; Get funding milestone
(define-read-only (get-milestone (project-id uint) (milestone-id uint))
  (map-get? funding-milestones { project-id: project-id, milestone-id: milestone-id })
)

;; Get impact report
(define-read-only (get-impact-report (project-id uint) (report-id uint))
  (map-get? impact-reports { project-id: project-id, report-id: report-id })
)

;; Get donor profile
(define-read-only (get-donor-profile (donor principal))
  (map-get? donor-profiles { donor: donor })
)

;; Get grant information
(define-read-only (get-grant (grant-id uint))
  (map-get? grants { grant-id: grant-id })
)

;; Get platform statistics
(define-read-only (get-platform-stats)
  {
    total-donations: (var-get total-donations),
    total-projects-funded: (var-get total-projects-funded),
    platform-treasury: (var-get platform-treasury),
    funding-counter: (var-get funding-counter),
    grant-counter: (var-get grant-counter)
  }
)

;; Calculate project funding percentage
(define-read-only (get-funding-percentage (project-id uint))
  (match (map-get? project-funding { project-id: project-id })
    funding-data
    (some (/ (* (get current-funding funding-data) u100) (get funding-goal funding-data)))
    none
  )
)
