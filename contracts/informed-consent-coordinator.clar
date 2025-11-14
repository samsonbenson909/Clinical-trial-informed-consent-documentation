;; Informed Consent Coordinator Smart Contract
;; Manages consent forms, consent process documentation, subject rights, and compliance tracking

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-status (err u103))
(define-constant err-already-exists (err u104))
(define-constant err-invalid-input (err u105))
(define-constant err-consent-withdrawn (err u106))
(define-constant err-form-not-approved (err u107))
(define-constant err-comprehension-failed (err u108))

;; Consent status constants
(define-constant status-pending u1)
(define-constant status-consented u2)
(define-constant status-withdrawn u3)
(define-constant status-reconsent-required u4)

;; Form status constants
(define-constant form-draft u1)
(define-constant form-irb-review u2)
(define-constant form-approved u3)
(define-constant form-superseded u4)

;; Data Variables
(define-data-var form-nonce uint u0)
(define-data-var session-nonce uint u0)
(define-data-var consent-nonce uint u0)
(define-data-var assessment-nonce uint u0)

;; Data Maps

;; Consent form registry - stores all consent form versions
(define-map consent-forms
  { form-id: uint }
  {
    protocol-id: (string-ascii 100),
    version: (string-ascii 20),
    form-status: uint,
    irb-number: (string-ascii 100),
    irb-approval-date: uint,
    effective-date: uint,
    expiration-date: uint,
    language: (string-ascii 20),
    created-by: principal,
    created-at: uint
  }
)

;; Consent sessions - records of consent discussions
(define-map consent-sessions
  { session-id: uint }
  {
    form-id: uint,
    subject-id: (string-ascii 50),
    coordinator: principal,
    session-date: uint,
    duration-minutes: uint,
    location: (string-ascii 200),
    witness-present: bool,
    witness-name: (string-ascii 100),
    notes: (string-utf8 500)
  }
)

;; Subject consents - individual consent records
(define-map subject-consents
  { consent-id: uint }
  {
    session-id: uint,
    subject-id: (string-ascii 50),
    form-id: uint,
    consent-status: uint,
    consent-date: uint,
    voluntary-confirmed: bool,
    withdrawal-rights-explained: bool,
    questions-answered: bool,
    coordinator: principal,
    consent-signature-time: uint
  }
)

;; Comprehension assessments - verify subject understanding
(define-map comprehension-assessments
  { assessment-id: uint }
  {
    session-id: uint,
    subject-id: (string-ascii 50),
    purpose-understood: bool,
    procedures-understood: bool,
    risks-understood: bool,
    benefits-understood: bool,
    alternatives-understood: bool,
    confidentiality-understood: bool,
    overall-score: uint,
    passed: bool,
    assessed-by: principal,
    assessment-time: uint
  }
)

;; Re-consent tracking - manages protocol amendments
(define-map reconsent-requirements
  { subject-id: (string-ascii 50), amendment-id: uint }
  {
    original-consent-id: uint,
    new-form-id: uint,
    required-date: uint,
    completed: bool,
    new-consent-id: uint,
    completion-date: uint
  }
)

;; Authorized coordinators
(define-map authorized-coordinators
  { coordinator: principal }
  { authorized: bool, role: (string-ascii 50), site-id: (string-ascii 50), authorized-at: uint }
)

;; Subject consent history count
(define-map subject-consent-count
  { subject-id: (string-ascii 50) }
  { count: uint }
)

;; Private Functions

(define-private (is-authorized (coordinator principal))
  (default-to false (get authorized (map-get? authorized-coordinators { coordinator: coordinator })))
)

(define-private (is-valid-consent-status (status uint))
  (or (is-eq status status-pending)
      (is-eq status status-consented)
      (is-eq status status-withdrawn)
      (is-eq status status-reconsent-required))
)

(define-private (is-valid-form-status (status uint))
  (or (is-eq status form-draft)
      (is-eq status form-irb-review)
      (is-eq status form-approved)
      (is-eq status form-superseded))
)

(define-private (increment-consent-count (subject-id (string-ascii 50)))
  (let
    (
      (current-count (default-to { count: u0 } (map-get? subject-consent-count { subject-id: subject-id })))
      (new-count (+ (get count current-count) u1))
    )
    (map-set subject-consent-count
      { subject-id: subject-id }
      { count: new-count }
    )
    (ok new-count)
  )
)

;; Public Functions

;; Administrative Functions

(define-public (authorize-coordinator (coordinator principal) (role (string-ascii 50)) (site-id (string-ascii 50)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set authorized-coordinators
      { coordinator: coordinator }
      { authorized: true, role: role, site-id: site-id, authorized-at: block-height }
    ))
  )
)

(define-public (revoke-coordinator-authorization (coordinator principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-delete authorized-coordinators { coordinator: coordinator }))
  )
)

;; Consent Form Management

(define-public (register-consent-form
  (protocol-id (string-ascii 100))
  (version (string-ascii 20))
  (language (string-ascii 20))
  (effective-date uint)
  (expiration-date uint)
  )
  (let
    (
      (form-id (+ (var-get form-nonce) u1))
    )
    (asserts! (or (is-eq tx-sender contract-owner) (is-authorized tx-sender)) err-unauthorized)
    (asserts! (> expiration-date effective-date) err-invalid-input)
    
    (map-set consent-forms
      { form-id: form-id }
      {
        protocol-id: protocol-id,
        version: version,
        form-status: form-draft,
        irb-number: "",
        irb-approval-date: u0,
        effective-date: effective-date,
        expiration-date: expiration-date,
        language: language,
        created-by: tx-sender,
        created-at: block-height
      }
    )
    (var-set form-nonce form-id)
    (ok form-id)
  )
)

(define-public (update-form-irb-approval
  (form-id uint)
  (irb-number (string-ascii 100))
  (approval-date uint)
  )
  (let
    (
      (form (unwrap! (map-get? consent-forms { form-id: form-id }) err-not-found))
    )
    (asserts! (or (is-eq tx-sender contract-owner) (is-authorized tx-sender)) err-unauthorized)
    (asserts! (> approval-date u0) err-invalid-input)
    
    (map-set consent-forms
      { form-id: form-id }
      (merge form { 
        irb-number: irb-number, 
        irb-approval-date: approval-date,
        form-status: form-approved 
      })
    )
    (ok true)
  )
)

(define-public (update-form-status (form-id uint) (new-status uint))
  (let
    (
      (form (unwrap! (map-get? consent-forms { form-id: form-id }) err-not-found))
    )
    (asserts! (or (is-eq tx-sender contract-owner) (is-authorized tx-sender)) err-unauthorized)
    (asserts! (is-valid-form-status new-status) err-invalid-status)
    
    (map-set consent-forms
      { form-id: form-id }
      (merge form { form-status: new-status })
    )
    (ok true)
  )
)

;; Consent Process Functions

(define-public (initiate-consent-session
  (form-id uint)
  (subject-id (string-ascii 50))
  (duration-minutes uint)
  (location (string-ascii 200))
  (witness-present bool)
  (witness-name (string-ascii 100))
  (notes (string-utf8 500))
  )
  (let
    (
      (session-id (+ (var-get session-nonce) u1))
      (form (unwrap! (map-get? consent-forms { form-id: form-id }) err-not-found))
    )
    (asserts! (is-authorized tx-sender) err-unauthorized)
    (asserts! (is-eq (get form-status form) form-approved) err-form-not-approved)
    
    (map-set consent-sessions
      { session-id: session-id }
      {
        form-id: form-id,
        subject-id: subject-id,
        coordinator: tx-sender,
        session-date: block-height,
        duration-minutes: duration-minutes,
        location: location,
        witness-present: witness-present,
        witness-name: witness-name,
        notes: notes
      }
    )
    (var-set session-nonce session-id)
    (ok session-id)
  )
)

(define-public (assess-subject-comprehension
  (session-id uint)
  (subject-id (string-ascii 50))
  (purpose-understood bool)
  (procedures-understood bool)
  (risks-understood bool)
  (benefits-understood bool)
  (alternatives-understood bool)
  (confidentiality-understood bool)
  )
  (let
    (
      (assessment-id (+ (var-get assessment-nonce) u1))
      (session (unwrap! (map-get? consent-sessions { session-id: session-id }) err-not-found))
      (score (+ (if purpose-understood u1 u0)
                (+ (if procedures-understood u1 u0)
                   (+ (if risks-understood u1 u0)
                      (+ (if benefits-understood u1 u0)
                         (+ (if alternatives-understood u1 u0)
                            (if confidentiality-understood u1 u0)))))))
      (passed (>= score u5))
    )
    (asserts! (is-authorized tx-sender) err-unauthorized)
    (asserts! (is-eq (get subject-id session) subject-id) err-invalid-input)
    
    (map-set comprehension-assessments
      { assessment-id: assessment-id }
      {
        session-id: session-id,
        subject-id: subject-id,
        purpose-understood: purpose-understood,
        procedures-understood: procedures-understood,
        risks-understood: risks-understood,
        benefits-understood: benefits-understood,
        alternatives-understood: alternatives-understood,
        confidentiality-understood: confidentiality-understood,
        overall-score: score,
        passed: passed,
        assessed-by: tx-sender,
        assessment-time: block-height
      }
    )
    (var-set assessment-nonce assessment-id)
    (ok assessment-id)
  )
)

(define-public (record-subject-consent
  (session-id uint)
  (subject-id (string-ascii 50))
  (voluntary-confirmed bool)
  (withdrawal-rights-explained bool)
  (questions-answered bool)
  )
  (let
    (
      (consent-id (+ (var-get consent-nonce) u1))
      (session (unwrap! (map-get? consent-sessions { session-id: session-id }) err-not-found))
    )
    (asserts! (is-authorized tx-sender) err-unauthorized)
    (asserts! (is-eq (get subject-id session) subject-id) err-invalid-input)
    (asserts! (and voluntary-confirmed (and withdrawal-rights-explained questions-answered)) err-invalid-input)
    
    (map-set subject-consents
      { consent-id: consent-id }
      {
        session-id: session-id,
        subject-id: subject-id,
        form-id: (get form-id session),
        consent-status: status-consented,
        consent-date: block-height,
        voluntary-confirmed: voluntary-confirmed,
        withdrawal-rights-explained: withdrawal-rights-explained,
        questions-answered: questions-answered,
        coordinator: tx-sender,
        consent-signature-time: block-height
      }
    )
    
    (unwrap! (increment-consent-count subject-id) err-invalid-input)
    
    (var-set consent-nonce consent-id)
    (ok consent-id)
  )
)

(define-public (document-consent-withdrawal
  (consent-id uint)
  (subject-id (string-ascii 50))
  )
  (let
    (
      (consent (unwrap! (map-get? subject-consents { consent-id: consent-id }) err-not-found))
    )
    (asserts! (is-authorized tx-sender) err-unauthorized)
    (asserts! (is-eq (get subject-id consent) subject-id) err-invalid-input)
    (asserts! (is-eq (get consent-status consent) status-consented) err-invalid-status)
    
    (map-set subject-consents
      { consent-id: consent-id }
      (merge consent { consent-status: status-withdrawn })
    )
    (ok true)
  )
)

;; Re-consent Management

(define-public (flag-reconsent-required
  (subject-id (string-ascii 50))
  (amendment-id uint)
  (original-consent-id uint)
  (new-form-id uint)
  (required-date uint)
  )
  (let
    (
      (consent (unwrap! (map-get? subject-consents { consent-id: original-consent-id }) err-not-found))
      (form (unwrap! (map-get? consent-forms { form-id: new-form-id }) err-not-found))
    )
    (asserts! (or (is-eq tx-sender contract-owner) (is-authorized tx-sender)) err-unauthorized)
    (asserts! (is-eq (get subject-id consent) subject-id) err-invalid-input)
    
    (map-set reconsent-requirements
      { subject-id: subject-id, amendment-id: amendment-id }
      {
        original-consent-id: original-consent-id,
        new-form-id: new-form-id,
        required-date: required-date,
        completed: false,
        new-consent-id: u0,
        completion-date: u0
      }
    )
    
    ;; Update original consent status
    (map-set subject-consents
      { consent-id: original-consent-id }
      (merge consent { consent-status: status-reconsent-required })
    )
    (ok true)
  )
)

(define-public (complete-reconsent
  (subject-id (string-ascii 50))
  (amendment-id uint)
  (new-consent-id uint)
  )
  (let
    (
      (reconsent (unwrap! (map-get? reconsent-requirements { subject-id: subject-id, amendment-id: amendment-id }) err-not-found))
    )
    (asserts! (is-authorized tx-sender) err-unauthorized)
    (asserts! (not (get completed reconsent)) err-invalid-status)
    
    (map-set reconsent-requirements
      { subject-id: subject-id, amendment-id: amendment-id }
      (merge reconsent { 
        completed: true,
        new-consent-id: new-consent-id,
        completion-date: block-height
      })
    )
    (ok true)
  )
)

;; Read-only Functions

(define-read-only (get-consent-form-details (form-id uint))
  (ok (map-get? consent-forms { form-id: form-id }))
)

(define-read-only (get-consent-session-details (session-id uint))
  (ok (map-get? consent-sessions { session-id: session-id }))
)

(define-read-only (get-subject-consent-status (consent-id uint))
  (ok (map-get? subject-consents { consent-id: consent-id }))
)

(define-read-only (get-comprehension-assessment (assessment-id uint))
  (ok (map-get? comprehension-assessments { assessment-id: assessment-id }))
)

(define-read-only (get-reconsent-requirement (subject-id (string-ascii 50)) (amendment-id uint))
  (ok (map-get? reconsent-requirements { subject-id: subject-id, amendment-id: amendment-id }))
)

(define-read-only (get-subject-consent-count (subject-id (string-ascii 50)))
  (ok (default-to { count: u0 } (map-get? subject-consent-count { subject-id: subject-id })))
)

(define-read-only (is-coordinator-authorized (coordinator principal))
  (ok (is-authorized coordinator))
)

(define-read-only (get-coordinator-info (coordinator principal))
  (ok (map-get? authorized-coordinators { coordinator: coordinator }))
)

(define-read-only (verify-consent-validity (consent-id uint))
  (let
    (
      (consent (map-get? subject-consents { consent-id: consent-id }))
    )
    (ok (and (is-some consent) (is-eq (get consent-status (unwrap-panic consent)) status-consented)))
  )
)

(define-read-only (get-form-nonce)
  (ok (var-get form-nonce))
)

(define-read-only (get-session-nonce)
  (ok (var-get session-nonce))
)

(define-read-only (get-consent-nonce)
  (ok (var-get consent-nonce))
)

(define-read-only (get-assessment-nonce)
  (ok (var-get assessment-nonce))
)

(define-read-only (get-contract-owner)
  (ok contract-owner)
)


;; title: informed-consent-coordinator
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

