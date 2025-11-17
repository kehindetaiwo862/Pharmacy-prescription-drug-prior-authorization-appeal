;; Pharmacy Prescription Drug Prior Authorization Appeal System
;; Submit authorization appeals, coordinate peer reviews, gather supporting documentation, track outcomes, and secure medication access

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_NOT_FOUND (err u101))
(define-constant ERR_ALREADY_EXISTS (err u102))
(define-constant ERR_INVALID_STATUS (err u103))
(define-constant ERR_INVALID_URGENCY (err u104))
(define-constant ERR_APPEAL_CLOSED (err u105))

;; Appeal Status Constants
(define-constant STATUS_SUBMITTED u1)
(define-constant STATUS_UNDER_REVIEW u2)
(define-constant STATUS_PEER_REVIEW_SCHEDULED u3)
(define-constant STATUS_AWAITING_DOCUMENTATION u4)
(define-constant STATUS_APPROVED u5)
(define-constant STATUS_DENIED u6)
(define-constant STATUS_WITHDRAWN u7)

;; Urgency Levels
(define-constant URGENCY_ROUTINE u1)
(define-constant URGENCY_URGENT u2)
(define-constant URGENCY_EMERGENCY u3)

;; Data Variables
(define-data-var appeal-counter uint u0)
(define-data-var peer-review-counter uint u0)
(define-data-var documentation-counter uint u0)
(define-data-var coordinator principal CONTRACT_OWNER)

;; Data Maps
(define-map appeals
  uint
  {
    patient-name: (string-ascii 100),
    prescription-id: (string-ascii 50),
    medication-name: (string-ascii 200),
    denial-reason: (string-ascii 500),
    medical-justification: (string-ascii 1000),
    submitting-provider: principal,
    pharmacy-name: (string-ascii 100),
    status: uint,
    urgency-level: uint,
    submission-date: uint,
    target-resolution-date: uint,
    approval-received: bool,
    coverage-confirmed: bool
  }
)

(define-map peer-reviews
  uint
  {
    appeal-id: uint,
    requesting-physician: (string-ascii 100),
    reviewing-physician: (string-ascii 100),
    insurance-medical-director: (string-ascii 100),
    scheduled-date: uint,
    completed: bool,
    outcome-notes: (string-ascii 1000),
    recommendation: (string-ascii 500)
  }
)

(define-map appeal-peer-reviews
  uint
  uint
)

(define-map supporting-documentation
  uint
  {
    appeal-id: uint,
    document-type: (string-ascii 100),
    document-description: (string-ascii 500),
    submitted-by: principal,
    submission-date: uint,
    verified: bool
  }
)

(define-map appeal-outcomes
  uint
  {
    appeal-id: uint,
    final-decision: bool,
    decision-date: uint,
    approval-conditions: (string-ascii 500),
    denial-reason: (string-ascii 500),
    coverage-start-date: uint,
    coverage-duration: uint
  }
)

(define-map provider-appeals
  { provider: principal, index: uint }
  uint
)

(define-map provider-appeal-counts
  principal
  uint
)

;; Private Functions
(define-private (is-coordinator (caller principal))
  (is-eq caller (var-get coordinator))
)

(define-private (is-appeal-open (appeal-id uint))
  (let
    (
      (appeal-data (unwrap! (map-get? appeals appeal-id) false))
      (status (get status appeal-data))
    )
    (and (< status STATUS_APPROVED) (not (is-eq status STATUS_WITHDRAWN)))
  )
)

(define-private (calculate-target-date (urgency-level uint))
  (let
    (
      (current-time block-height)
    )
    (if (is-eq urgency-level URGENCY_EMERGENCY)
      (+ current-time u144)  ;; 1 day for emergency
      (if (is-eq urgency-level URGENCY_URGENT)
        (+ current-time u432)  ;; 3 days for urgent
        (+ current-time u4320)  ;; 30 days for routine
      )
    )
  )
)

;; Public Functions

;; Submit a new prior authorization appeal
(define-public (submit-appeal
  (patient-name (string-ascii 100))
  (prescription-id (string-ascii 50))
  (medication-name (string-ascii 200))
  (denial-reason (string-ascii 500))
  (medical-justification (string-ascii 1000))
  (pharmacy-name (string-ascii 100))
  (urgency-level uint)
  )
  (let
    (
      (new-appeal-id (+ (var-get appeal-counter) u1))
      (current-time block-height)
      (target-date (calculate-target-date urgency-level))
      (current-count (default-to u0 (map-get? provider-appeal-counts tx-sender)))
    )
    (asserts! (or (is-eq urgency-level URGENCY_ROUTINE)
                  (is-eq urgency-level URGENCY_URGENT)
                  (is-eq urgency-level URGENCY_EMERGENCY))
              ERR_INVALID_URGENCY)
    
    (map-set appeals new-appeal-id
      {
        patient-name: patient-name,
        prescription-id: prescription-id,
        medication-name: medication-name,
        denial-reason: denial-reason,
        medical-justification: medical-justification,
        submitting-provider: tx-sender,
        pharmacy-name: pharmacy-name,
        status: STATUS_SUBMITTED,
        urgency-level: urgency-level,
        submission-date: current-time,
        target-resolution-date: target-date,
        approval-received: false,
        coverage-confirmed: false
      }
    )
    
    ;; Track provider appeals
    (map-set provider-appeals { provider: tx-sender, index: current-count } new-appeal-id)
    (map-set provider-appeal-counts tx-sender (+ current-count u1))
    
    (var-set appeal-counter new-appeal-id)
    (ok new-appeal-id)
  )
)

;; Coordinate peer-to-peer review
(define-public (coordinate-peer-review
  (appeal-id uint)
  (requesting-physician (string-ascii 100))
  (reviewing-physician (string-ascii 100))
  (insurance-medical-director (string-ascii 100))
  (scheduled-date uint)
  )
  (let
    (
      (appeal-data (unwrap! (map-get? appeals appeal-id) ERR_NOT_FOUND))
      (new-review-id (+ (var-get peer-review-counter) u1))
    )
    (asserts! (or (is-coordinator tx-sender) (is-eq (get submitting-provider appeal-data) tx-sender)) ERR_UNAUTHORIZED)
    (asserts! (is-appeal-open appeal-id) ERR_APPEAL_CLOSED)
    
    (map-set peer-reviews new-review-id
      {
        appeal-id: appeal-id,
        requesting-physician: requesting-physician,
        reviewing-physician: reviewing-physician,
        insurance-medical-director: insurance-medical-director,
        scheduled-date: scheduled-date,
        completed: false,
        outcome-notes: "",
        recommendation: ""
      }
    )
    
    (map-set appeal-peer-reviews appeal-id new-review-id)
    
    ;; Update appeal status
    (map-set appeals appeal-id
      (merge appeal-data { status: STATUS_PEER_REVIEW_SCHEDULED })
    )
    
    (var-set peer-review-counter new-review-id)
    (ok new-review-id)
  )
)

;; Add supporting documentation
(define-public (add-supporting-documentation
  (appeal-id uint)
  (document-type (string-ascii 100))
  (document-description (string-ascii 500))
  )
  (let
    (
      (appeal-data (unwrap! (map-get? appeals appeal-id) ERR_NOT_FOUND))
      (new-doc-id (+ (var-get documentation-counter) u1))
      (current-time block-height)
    )
    (asserts! (or (is-coordinator tx-sender) (is-eq (get submitting-provider appeal-data) tx-sender)) ERR_UNAUTHORIZED)
    (asserts! (is-appeal-open appeal-id) ERR_APPEAL_CLOSED)
    
    (map-set supporting-documentation new-doc-id
      {
        appeal-id: appeal-id,
        document-type: document-type,
        document-description: document-description,
        submitted-by: tx-sender,
        submission-date: current-time,
        verified: false
      }
    )
    
    (var-set documentation-counter new-doc-id)
    (ok new-doc-id)
  )
)

;; Update appeal status
(define-public (update-appeal-status
  (appeal-id uint)
  (new-status uint)
  )
  (let
    (
      (appeal-data (unwrap! (map-get? appeals appeal-id) ERR_NOT_FOUND))
    )
    (asserts! (is-coordinator tx-sender) ERR_UNAUTHORIZED)
    (asserts! (<= new-status STATUS_WITHDRAWN) ERR_INVALID_STATUS)
    
    (map-set appeals appeal-id
      (merge appeal-data { status: new-status })
    )
    
    (ok true)
  )
)

;; Record appeal outcome
(define-public (record-outcome
  (appeal-id uint)
  (final-decision bool)
  (approval-conditions (string-ascii 500))
  (denial-reason (string-ascii 500))
  (coverage-duration uint)
  )
  (let
    (
      (appeal-data (unwrap! (map-get? appeals appeal-id) ERR_NOT_FOUND))
      (current-time block-height)
    )
    (asserts! (is-coordinator tx-sender) ERR_UNAUTHORIZED)
    
    (map-set appeal-outcomes appeal-id
      {
        appeal-id: appeal-id,
        final-decision: final-decision,
        decision-date: current-time,
        approval-conditions: approval-conditions,
        denial-reason: denial-reason,
        coverage-start-date: current-time,
        coverage-duration: coverage-duration
      }
    )
    
    ;; Update appeal status based on decision
    (map-set appeals appeal-id
      (merge appeal-data {
        status: (if final-decision STATUS_APPROVED STATUS_DENIED),
        approval-received: final-decision
      })
    )
    
    (ok true)
  )
)

;; Verify coverage confirmation
(define-public (verify-coverage
  (appeal-id uint)
  )
  (let
    (
      (appeal-data (unwrap! (map-get? appeals appeal-id) ERR_NOT_FOUND))
    )
    (asserts! (is-coordinator tx-sender) ERR_UNAUTHORIZED)
    (asserts! (get approval-received appeal-data) ERR_INVALID_STATUS)
    
    (map-set appeals appeal-id
      (merge appeal-data { coverage-confirmed: true })
    )
    
    (ok true)
  )
)

;; Update urgency level
(define-public (update-urgency-level
  (appeal-id uint)
  (new-urgency uint)
  )
  (let
    (
      (appeal-data (unwrap! (map-get? appeals appeal-id) ERR_NOT_FOUND))
      (new-target-date (calculate-target-date new-urgency))
    )
    (asserts! (or (is-coordinator tx-sender) (is-eq (get submitting-provider appeal-data) tx-sender)) ERR_UNAUTHORIZED)
    (asserts! (is-appeal-open appeal-id) ERR_APPEAL_CLOSED)
    (asserts! (or (is-eq new-urgency URGENCY_ROUTINE)
                  (is-eq new-urgency URGENCY_URGENT)
                  (is-eq new-urgency URGENCY_EMERGENCY))
              ERR_INVALID_URGENCY)
    
    (map-set appeals appeal-id
      (merge appeal-data {
        urgency-level: new-urgency,
        target-resolution-date: new-target-date
      })
    )
    
    (ok true)
  )
)

;; Complete peer review
(define-public (complete-peer-review
  (review-id uint)
  (outcome-notes (string-ascii 1000))
  (recommendation (string-ascii 500))
  )
  (let
    (
      (review-data (unwrap! (map-get? peer-reviews review-id) ERR_NOT_FOUND))
    )
    (asserts! (is-coordinator tx-sender) ERR_UNAUTHORIZED)
    
    (map-set peer-reviews review-id
      (merge review-data {
        completed: true,
        outcome-notes: outcome-notes,
        recommendation: recommendation
      })
    )
    
    (ok true)
  )
)

;; Update coordinator
(define-public (set-coordinator (new-coordinator principal))
  (begin
    (asserts! (is-coordinator tx-sender) ERR_UNAUTHORIZED)
    (var-set coordinator new-coordinator)
    (ok true)
  )
)

;; Read-Only Functions

;; Get appeal details
(define-read-only (get-appeal-details (appeal-id uint))
  (map-get? appeals appeal-id)
)

;; Get peer review information
(define-read-only (get-peer-review-info (review-id uint))
  (map-get? peer-reviews review-id)
)

;; Get appeal status
(define-read-only (get-appeal-status (appeal-id uint))
  (match (map-get? appeals appeal-id)
    appeal-data (ok (get status appeal-data))
    ERR_NOT_FOUND
  )
)

;; Get outcome record
(define-read-only (get-outcome-record (appeal-id uint))
  (map-get? appeal-outcomes appeal-id)
)

;; Get supporting documentation
(define-read-only (get-documentation (doc-id uint))
  (map-get? supporting-documentation doc-id)
)

;; Get appeal by peer review
(define-read-only (get-appeal-peer-review (appeal-id uint))
  (map-get? appeal-peer-reviews appeal-id)
)

;; Get provider appeal count
(define-read-only (get-provider-appeal-count (provider principal))
  (ok (default-to u0 (map-get? provider-appeal-counts provider)))
)

;; Get provider appeal by index
(define-read-only (get-provider-appeal (provider principal) (index uint))
  (map-get? provider-appeals { provider: provider, index: index })
)

;; Get current coordinator
(define-read-only (get-coordinator)
  (ok (var-get coordinator))
)

;; Get total appeals
(define-read-only (get-total-appeals)
  (ok (var-get appeal-counter))
)

;; Get total peer reviews
(define-read-only (get-total-peer-reviews)
  (ok (var-get peer-review-counter))
)

;; Check if appeal is open
(define-read-only (check-appeal-open (appeal-id uint))
  (ok (is-appeal-open appeal-id))
)


;; title: prior-auth-appeal-coordinator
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

