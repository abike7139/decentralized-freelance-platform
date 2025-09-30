;; Work Escrow Contract
;; Manage project milestones, hold payments in escrow, track deliverable completion,
;; handle dispute resolution, and maintain freelancer reputation scores

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-PROJECT-NOT-FOUND (err u101))
(define-constant ERR-MILESTONE-NOT-FOUND (err u102))
(define-constant ERR-INSUFFICIENT-FUNDS (err u103))
(define-constant ERR-PROJECT-ALREADY-EXISTS (err u104))
(define-constant ERR-INVALID-STATUS (err u105))
(define-constant ERR-DEADLINE-PASSED (err u106))
(define-constant ERR-DISPUTE-ACTIVE (err u107))
(define-constant ERR-ALREADY-COMPLETED (err u108))
(define-constant ERR-INVALID-MILESTONE (err u109))

;; Status constants
(define-constant STATUS-PENDING u0)
(define-constant STATUS-IN-PROGRESS u1)
(define-constant STATUS-COMPLETED u2)
(define-constant STATUS-DISPUTED u3)
(define-constant STATUS-CANCELLED u4)

;; Data Variables
(define-data-var project-counter uint u0)
(define-data-var milestone-counter uint u0)
(define-data-var total-escrowed uint u0)

;; Data Maps
(define-map projects
  uint
  {
    client: principal,
    freelancer: principal,
    title: (string-utf8 100),
    description: (string-utf8 500),
    total-amount: uint,
    deadline: uint,
    status: uint,
    created-at: uint,
    completed-milestones: uint,
    total-milestones: uint
  }
)

(define-map milestones
  uint
  {
    project-id: uint,
    description: (string-utf8 300),
    amount: uint,
    status: uint,
    submitted-at: (optional uint),
    approved-at: (optional uint),
    deliverable-proof: (optional (string-utf8 500))
  }
)

(define-map freelancer-reputation
  principal
  {
    total-projects: uint,
    completed-projects: uint,
    reputation-score: uint,
    total-earned: uint,
    last-updated: uint
  }
)

(define-map project-milestones
  uint
  (list 2 uint)
)

(define-map disputes
  uint
  {
    project-id: uint,
    initiator: principal,
    reason: (string-utf8 300),
    status: uint,
    created-at: uint,
    resolved-at: (optional uint)
  }
)

(define-map escrow-balances
  uint
  uint
)

;; Private Functions
(define-private (is-project-participant (project-id uint) (user principal))
  (match (map-get? projects project-id)
    project (or (is-eq user (get client project))
                (is-eq user (get freelancer project)))
    false
  )
)

(define-private (calculate-reputation-score (completed uint) (total uint))
  (if (is-eq total u0)
    u50
    (+ u50 (/ (* (- completed (/ total u2)) u50) total))
  )
)

(define-private (update-freelancer-stats (freelancer principal) (amount uint) (completed bool))
  (let (
    (current-stats (default-to
      { total-projects: u0, completed-projects: u0, reputation-score: u50, total-earned: u0, last-updated: u0 }
      (map-get? freelancer-reputation freelancer)
    ))
  )
    (map-set freelancer-reputation
      freelancer
      {
        total-projects: (+ (get total-projects current-stats) u1),
        completed-projects: (if completed
          (+ (get completed-projects current-stats) u1)
          (get completed-projects current-stats)
        ),
        reputation-score: (calculate-reputation-score
          (if completed
            (+ (get completed-projects current-stats) u1)
            (get completed-projects current-stats)
          )
          (+ (get total-projects current-stats) u1)
        ),
        total-earned: (if completed
          (+ (get total-earned current-stats) amount)
          (get total-earned current-stats)
        ),
        last-updated: block-height
      }
    )
  )
)

(define-private (create-milestone-for-project
    (project-id uint)
    (description (string-utf8 300))
    (amount uint)
  )
  (let (
    (milestone-id (+ (var-get milestone-counter) u1))
  )
    (map-set milestones milestone-id
      {
        project-id: project-id,
        description: description,
        amount: amount,
        status: STATUS-PENDING,
        submitted-at: none,
        approved-at: none,
        deliverable-proof: none
      }
    )
    (var-set milestone-counter milestone-id)
    milestone-id
  )
)

;; Public Functions
(define-public (create-project
    (freelancer principal)
    (title (string-utf8 100))
    (description (string-utf8 500))
    (total-amount uint)
    (deadline uint)
    (milestone-description-1 (string-utf8 300))
    (milestone-amount-1 uint)
    (milestone-description-2 (string-utf8 300))
    (milestone-amount-2 uint)
  )
  (let (
    (project-id (+ (var-get project-counter) u1))
  )
    (asserts! (> total-amount u0) ERR-INSUFFICIENT-FUNDS)
    (asserts! (> deadline block-height) ERR-DEADLINE-PASSED)
    (asserts! (is-eq (+ milestone-amount-1 milestone-amount-2) total-amount) ERR-INVALID-MILESTONE)
    
    ;; Transfer funds to contract for escrow
    (try! (stx-transfer? total-amount tx-sender (as-contract tx-sender)))
    
    ;; Create project
    (map-set projects project-id
      {
        client: tx-sender,
        freelancer: freelancer,
        title: title,
        description: description,
        total-amount: total-amount,
        deadline: deadline,
        status: STATUS-PENDING,
        created-at: block-height,
        completed-milestones: u0,
        total-milestones: u2
      }
    )
    
    ;; Set escrow balance
    (map-set escrow-balances project-id total-amount)
    
    ;; Create milestones
    (let (
      (milestone-1 (create-milestone-for-project project-id milestone-description-1 milestone-amount-1))
      (milestone-2 (create-milestone-for-project project-id milestone-description-2 milestone-amount-2))
    )
      (map-set project-milestones project-id (list milestone-1 milestone-2))
    )
    
    ;; Update counters
    (var-set project-counter project-id)
    (var-set total-escrowed (+ (var-get total-escrowed) total-amount))
    
    (ok project-id)
  )
)

(define-public (submit-milestone (milestone-id uint) (deliverable-proof (string-utf8 500)))
  (let (
    (milestone (unwrap! (map-get? milestones milestone-id) ERR-MILESTONE-NOT-FOUND))
    (project (unwrap! (map-get? projects (get project-id milestone)) ERR-PROJECT-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get freelancer project)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status milestone) STATUS-PENDING) ERR-INVALID-STATUS)
    (asserts! (< block-height (get deadline project)) ERR-DEADLINE-PASSED)
    
    (map-set milestones milestone-id
      (merge milestone
        {
          status: STATUS-IN-PROGRESS,
          submitted-at: (some block-height),
          deliverable-proof: (some deliverable-proof)
        }
      )
    )
    
    (ok milestone-id)
  )
)

(define-public (approve-milestone (milestone-id uint))
  (let (
    (milestone (unwrap! (map-get? milestones milestone-id) ERR-MILESTONE-NOT-FOUND))
    (project (unwrap! (map-get? projects (get project-id milestone)) ERR-PROJECT-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get client project)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status milestone) STATUS-IN-PROGRESS) ERR-INVALID-STATUS)
    
    ;; Release payment
    (try! (as-contract (stx-transfer? (get amount milestone) tx-sender (get freelancer project))))
    
    ;; Update milestone
    (map-set milestones milestone-id
      (merge milestone
        {
          status: STATUS-COMPLETED,
          approved-at: (some block-height)
        }
      )
    )
    
    ;; Update project progress
    (let (
      (new-completed (+ (get completed-milestones project) u1))
    )
      (map-set projects (get project-id milestone)
        (merge project
          {
            completed-milestones: new-completed,
            status: (if (is-eq new-completed (get total-milestones project))
              STATUS-COMPLETED
              STATUS-IN-PROGRESS
            )
          }
        )
      )
      
      ;; Update freelancer reputation
      (update-freelancer-stats 
        (get freelancer project) 
        (get amount milestone) 
        (is-eq new-completed (get total-milestones project))
      )
    )
    
    ;; Update escrow balance
    (map-set escrow-balances 
      (get project-id milestone) 
      (- (unwrap-panic (map-get? escrow-balances (get project-id milestone))) (get amount milestone))
    )
    
    (ok milestone-id)
  )
)

(define-public (initiate-dispute (project-id uint) (reason (string-utf8 300)))
  (let (
    (project (unwrap! (map-get? projects project-id) ERR-PROJECT-NOT-FOUND))
  )
    (asserts! (is-project-participant project-id tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (not (is-eq (get status project) STATUS-DISPUTED)) ERR-DISPUTE-ACTIVE)
    (asserts! (not (is-eq (get status project) STATUS-COMPLETED)) ERR-ALREADY-COMPLETED)
    
    (map-set projects project-id
      (merge project { status: STATUS-DISPUTED })
    )
    
    (map-set disputes project-id
      {
        project-id: project-id,
        initiator: tx-sender,
        reason: reason,
        status: STATUS-PENDING,
        created-at: block-height,
        resolved-at: none
      }
    )
    
    (ok project-id)
  )
)

(define-public (emergency-withdraw (project-id uint))
  (let (
    (project (unwrap! (map-get? projects project-id) ERR-PROJECT-NOT-FOUND))
    (escrow-amount (unwrap-panic (map-get? escrow-balances project-id)))
  )
    (asserts! (is-eq tx-sender (get client project)) ERR-NOT-AUTHORIZED)
    (asserts! (> block-height (+ (get deadline project) u144)) ERR-DEADLINE-PASSED)
    (asserts! (not (is-eq (get status project) STATUS-COMPLETED)) ERR-ALREADY-COMPLETED)
    
    ;; Return funds to client after deadline + 1 day
    (try! (as-contract (stx-transfer? escrow-amount tx-sender (get client project))))
    
    ;; Update project status
    (map-set projects project-id
      (merge project { status: STATUS-CANCELLED })
    )
    
    ;; Clear escrow balance
    (map-set escrow-balances project-id u0)
    
    (ok project-id)
  )
)

;; Read-only functions
(define-read-only (get-project-details (project-id uint))
  (map-get? projects project-id)
)

(define-read-only (get-milestone-details (milestone-id uint))
  (map-get? milestones milestone-id)
)

(define-read-only (get-freelancer-reputation (freelancer principal))
  (map-get? freelancer-reputation freelancer)
)

(define-read-only (get-project-milestones (project-id uint))
  (map-get? project-milestones project-id)
)

(define-read-only (get-escrow-balance (project-id uint))
  (map-get? escrow-balances project-id)
)

(define-read-only (get-dispute-details (project-id uint))
  (map-get? disputes project-id)
)

(define-read-only (get-contract-stats)
  {
    total-projects: (var-get project-counter),
    total-milestones: (var-get milestone-counter),
    total-escrowed: (var-get total-escrowed)
  }
)
