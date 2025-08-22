;; Authentic - Decentralized Identity Verification System
;; Smart contract for managing identity verifications on Stacks blockchain

;; Constants
(define-constant contract-administrator tx-sender)
(define-constant err-unauthorized-access (err u1))
(define-constant err-identity-exists (err u2))
(define-constant err-invalid-verification-state (err u3))
(define-constant err-identity-not-registered (err u4))
(define-constant err-invalid-parameters (err u5))

;; Data maps
(define-map registered-identities 
    principal 
    {verification-state: (string-ascii 20),
     registration-timestamp: uint,
     authenticator: principal,
     trust-tier: (string-ascii 10),
     is-suspended: bool})

(define-map authorized-authenticators principal bool)

(define-map identity-audit-trail
    { identity: principal, event-sequence: uint }
    { event-type: (string-ascii 20),
      event-timestamp: uint,
      authenticator: principal,
      event-description: (string-ascii 50) })

(define-map identity-event-counters principal uint)

;; Private functions
(define-private (is-valid-verification-state (state (string-ascii 20)))
    (or (is-eq state "AUTHENTICATED")
        (is-eq state "PENDING")
        (is-eq state "DECLINED")))

(define-private (is-valid-trust-tier (tier (string-ascii 10)))
    (or (is-eq tier "MINIMAL")
        (is-eq tier "STANDARD")
        (is-eq tier "PREMIUM")))

(define-private (is-valid-event-type (event-type (string-ascii 20)))
    (or (is-eq event-type "AUTHENTICATED")
        (is-eq event-type "MODIFIED")
        (is-eq event-type "DECLINED")
        (is-eq event-type "SUSPENDED")
        (is-eq event-type "REACTIVATED")))

;; Public functions
(define-public (authorize-authenticator (authenticator principal))
    (begin
        (asserts! (is-eq tx-sender contract-administrator) err-unauthorized-access)
        (asserts! (is-none (map-get? authorized-authenticators authenticator)) err-invalid-parameters)
        (ok (map-set authorized-authenticators authenticator true))))

(define-public (revoke-authenticator (authenticator principal))
    (begin
        (asserts! (is-eq tx-sender contract-administrator) err-unauthorized-access)
        (asserts! (is-some (map-get? authorized-authenticators authenticator)) err-invalid-parameters)
        (ok (map-delete authorized-authenticators authenticator))))

(define-public (register-identity (identity principal) (state (string-ascii 20)) (tier (string-ascii 10)))
    (let ((is-authorized (default-to false (map-get? authorized-authenticators tx-sender))))
        (begin
            (asserts! is-authorized err-unauthorized-access)
            (asserts! (is-none (map-get? registered-identities identity)) err-identity-exists)
            (asserts! (is-valid-verification-state state) err-invalid-verification-state)
            (asserts! (is-valid-trust-tier tier) err-invalid-parameters)
            (ok (map-set registered-identities 
                identity 
                {verification-state: state,
                 registration-timestamp: block-height,
                 authenticator: tx-sender,
                 trust-tier: tier,
                 is-suspended: false})))))

(define-public (modify-identity-state (identity principal) (new-state (string-ascii 20)))
    (let ((is-authorized (default-to false (map-get? authorized-authenticators tx-sender)))
          (identity-record (map-get? registered-identities identity)))
        (begin
            (asserts! is-authorized err-unauthorized-access)
            (asserts! (is-some identity-record) err-identity-not-registered)
            (asserts! (is-valid-verification-state new-state) err-invalid-verification-state)
            (ok (map-set registered-identities 
                identity 
                (merge (unwrap-panic identity-record) {verification-state: new-state}))))))

(define-public (batch-register-identities (identities (list 200 principal)) (state (string-ascii 20)))
    (let ((is-authorized (default-to false (map-get? authorized-authenticators tx-sender))))
        (begin
            (asserts! is-authorized err-unauthorized-access)
            (asserts! (is-valid-verification-state state) err-invalid-verification-state)
            (ok (map process-single-identity identities)))))

(define-private (process-single-identity (identity principal))
    (match (map-get? registered-identities identity)
        existing-record false
        (map-set registered-identities 
            identity 
            {verification-state: "AUTHENTICATED",
             registration-timestamp: block-height,
             authenticator: tx-sender,
             trust-tier: "STANDARD",
             is-suspended: false})))

(define-read-only (is-registration-expired (identity principal))
    (match (map-get? registered-identities identity)
        identity-record (> (- block-height (get registration-timestamp identity-record)) u365)
        false))

(define-private (get-next-event-sequence (identity principal))
    (let ((current-sequence (default-to u0 (map-get? identity-event-counters identity))))
        (begin
            (map-set identity-event-counters identity (+ current-sequence u1))
            (+ current-sequence u1))))

(define-public (log-identity-event 
    (identity principal) 
    (event-type (string-ascii 20)) 
    (description (string-ascii 50)))
    (let (
        (is-authorized (default-to false (map-get? authorized-authenticators tx-sender)))
        (event-sequence (get-next-event-sequence identity))
    )
        (begin
            (asserts! is-authorized err-unauthorized-access)
            (asserts! (is-some (map-get? registered-identities identity)) err-identity-not-registered)
            (asserts! (is-valid-event-type event-type) err-invalid-parameters)
            (asserts! (<= (len description) u50) err-invalid-parameters)
            (ok (map-set identity-audit-trail
                { identity: identity, event-sequence: event-sequence }
                { event-type: event-type,
                  event-timestamp: block-height,
                  authenticator: tx-sender,
                  event-description: description })))))

(define-public (set-suspension-status 
    (identity principal) 
    (suspend-status bool) 
    (justification (string-ascii 50)))
    (let ((is-authorized (default-to false (map-get? authorized-authenticators tx-sender)))
          (identity-record (map-get? registered-identities identity)))
        (begin
            (asserts! is-authorized err-unauthorized-access)
            (asserts! (is-some identity-record) err-identity-not-registered)
            (asserts! (<= (len justification) u50) err-invalid-parameters)
            (let ((updated-identity-record (merge (unwrap-panic identity-record) { is-suspended: suspend-status })))
                (ok (begin 
                    (map-set registered-identities identity updated-identity-record)
                    (log-identity-event identity 
                        (if suspend-status "SUSPENDED" "REACTIVATED") 
                        justification)))))))

;; Read-only functions
(define-read-only (get-identity-record (identity principal))
    (map-get? registered-identities identity))

(define-read-only (is-authorized-authenticator (address principal))
    (default-to false (map-get? authorized-authenticators address)))

(define-read-only (get-identity-audit-event (identity principal) (event-sequence uint))
    (map-get? identity-audit-trail { identity: identity, event-sequence: event-sequence }))

(define-read-only (get-latest-event-sequence (identity principal))
    (default-to u0 (map-get? identity-event-counters identity)))

(define-read-only (get-identity-analytics (identity principal))
    (let ((identity-record (map-get? registered-identities identity))
          (latest-event-sequence (default-to u0 (map-get? identity-event-counters identity))))
        (if (is-none identity-record)
            (err err-identity-not-registered)
            (ok {
                registration-age: (- block-height 
                    (get registration-timestamp (unwrap-panic identity-record))),
                total-events: latest-event-sequence,
                is-expired: (is-registration-expired identity),
                current-verification-state: (get verification-state (unwrap-panic identity-record)),
                current-trust-tier: (get trust-tier (unwrap-panic identity-record)),
                is-suspended: (get is-suspended (unwrap-panic identity-record))
            }))))

;; New function to update identity trust tier
(define-public (update-trust-tier 
    (identity principal) 
    (new-tier (string-ascii 10))
    (justification (string-ascii 50)))
    (let ((is-authorized (default-to false (map-get? authorized-authenticators tx-sender)))
          (identity-record (map-get? registered-identities identity)))
        (begin
            (asserts! is-authorized err-unauthorized-access)
            (asserts! (is-some identity-record) err-identity-not-registered)
            (asserts! (is-valid-trust-tier new-tier) err-invalid-parameters)
            (asserts! (<= (len justification) u50) err-invalid-parameters)
            (let ((updated-identity-record (merge (unwrap-panic identity-record) 
                    {trust-tier: new-tier})))
                (ok (begin 
                    (map-set registered-identities identity updated-identity-record)
                    (log-identity-event identity 
                        "MODIFIED"
                        justification)))))))