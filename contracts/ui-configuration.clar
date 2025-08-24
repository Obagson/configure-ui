;; ui-configuration
;; 
;; A flexible and secure configuration management contract for user interface settings
;; and access control. This contract enables fine-grained management of UI configurations,
;; providing a robust mechanism for storing, retrieving, and managing user-specific settings.
;;
;; The contract allows users to define, update, and control access to their interface
;; configurations across different platforms and applications.

;; Error codes for configuration management
(define-constant err-unauthorized u1)
(define-constant err-config-already-exists u2)
(define-constant err-config-not-found u3)
(define-constant err-namespace-already-registered u4)
(define-constant err-namespace-not-registered u5)
(define-constant err-permission-not-granted u6)
(define-constant err-configuration-already-verified u7)
(define-constant err-invalid-configuration-type u8)
(define-constant err-invalid-expiry u9)

;; Configuration types supported
(define-constant config-type-theme "theme")
(define-constant config-type-layout "layout")
(define-constant config-type-preferences "preferences")
(define-constant config-type-accessibility "accessibility")
(define-constant config-type-notifications "notifications")
(define-constant config-type-integrations "integrations")

;; Data maps

;; Stores registered namespaces for configuration management
(define-map namespaces 
  { namespace: (string-ascii 64) } 
  { registered: bool, registration-time: uint }
)

;; Maps configurations to their owners and settings
(define-map configurations 
  { owner: principal, namespace: (string-ascii 64), config-id: (string-ascii 64) } 
  { 
    config-type: (string-ascii 64), 
    config-data: (string-utf8 1024), 
    last-updated: uint, 
    public-access: bool 
  }
)

;; Tracks configuration access permissions
(define-map config-access-permissions
  { owner: principal, accessor: principal, namespace: (string-ascii 64) }
  { 
    granted: bool, 
    config-types: (list 10 (string-ascii 64)), 
    expiry: (optional uint), 
    grant-time: uint 
  }
)

;; Logs configuration modification history
(define-map config-modification-history
  { modification-id: uint }
  { 
    owner: principal, 
    namespace: (string-ascii 64), 
    config-id: (string-ascii 64), 
    modification-time: uint,
    modification-type: (string-ascii 64)
  }
)

;; Counter for modification history entries
(define-data-var modification-history-counter uint u0)

;; Private functions

;; Validates if a configuration type is supported
(define-private (is-valid-config-type (config-type (string-ascii 64)))
  (or
    (is-eq config-type config-type-theme)
    (is-eq config-type config-type-layout)
    (is-eq config-type config-type-preferences)
    (is-eq config-type config-type-accessibility)
    (is-eq config-type config-type-notifications)
    (is-eq config-type config-type-integrations)
  )
)

;; Checks if a namespace is registered
(define-private (is-namespace-registered (namespace (string-ascii 64)))
  (default-to false (get registered (map-get? namespaces { namespace: namespace })))
)

;; Checks if a specific configuration exists
(define-private (is-configuration-exists (owner principal) (namespace (string-ascii 64)) (config-id (string-ascii 64)))
  (is-some (map-get? configurations { owner: owner, namespace: namespace, config-id: config-id }))
)

;; Validates configuration access permissions
(define-private (has-config-access 
  (owner principal) 
  (accessor principal) 
  (namespace (string-ascii 64)) 
  (config-type (string-ascii 64))
)
  (let ((permission (map-get? config-access-permissions { 
    owner: owner, 
    accessor: accessor, 
    namespace: namespace 
  })))
    (if (is-none permission)
      false
      (let ((permission-value (unwrap-panic permission)))
        (if (not (get granted permission-value))
          false
          (if (is-none (index-of (get config-types permission-value) config-type))
            false
            (match (get expiry permission-value)
              expiry-time (< block-height expiry-time)
              true  ;; No expiry means permanent access
            )
          )
        )
      )
    )
  )
)

;; Increments and returns the next modification history ID
(define-private (next-modification-id)
  (let ((current (var-get modification-history-counter)))
    (var-set modification-history-counter (+ current u1))
    current
  )
)

;; Record a configuration modification event
(define-private (record-config-modification 
  (owner principal) 
  (namespace (string-ascii 64)) 
  (config-id (string-ascii 64)) 
  (modification-type (string-ascii 64))
)
  (let ((modification-id (next-modification-id)))
    (map-set config-modification-history
      { modification-id: modification-id }
      {
        owner: owner,
        namespace: namespace,
        config-id: config-id,
        modification-time: block-height,
        modification-type: modification-type
      }
    )
    (ok modification-id)
  )
)

;; Read-only functions focusing on configuration management

;; Check if a user is registered
(define-read-only (check-user-registration (user principal))
  (ok (is-user-registered user))
)

;; Check if a consumer is verified
(define-read-only (check-consumer-verification (consumer principal))
  (ok (is-consumer-verified consumer))
;; Check if a namespace is registered
(define-read-only (check-namespace-registration (namespace (string-ascii 64)))
  (ok (is-namespace-registered namespace))
)

;; Check if configuration access is granted
(define-read-only (check-config-access 
  (owner principal) 
  (accessor principal) 
  (namespace (string-ascii 64)) 
  (config-type (string-ascii 64))
)
  (ok (has-config-access owner accessor namespace config-type))
)

;; Get configuration details
(define-read-only (get-configuration-details 
;; Register a configuration namespace
(define-public (register-namespace (namespace (string-ascii 64)))
  (let ((sender tx-sender))
    (asserts! (not (is-namespace-registered namespace)) (err err-namespace-already-registered))
    
    (map-set namespaces
      { namespace: namespace }
      { registered: true, registration-time: block-height }
    )
    
    (ok true)
  )
)

;; Create or update a configuration
(define-public (set-configuration 
  (namespace (string-ascii 64)) 
  (config-id (string-ascii 64)) 
  (config-type (string-ascii 64)) 
  (config-data (string-utf8 1024))
  (public-access bool)
)
  (let ((sender tx-sender))
    (asserts! (is-namespace-registered namespace) (err err-namespace-not-registered))
    (asserts! (is-valid-config-type config-type) (err err-invalid-configuration-type))
    
    (map-set configurations
      { owner: sender, namespace: namespace, config-id: config-id }
      { 
        config-type: config-type, 
        config-data: config-data, 
        last-updated: block-height, 
        public-access: public-access 
      }
    )
    
    (try! (record-config-modification sender namespace config-id "set"))
    (ok true)
  )
)

;; Grant configuration access
(define-public (grant-config-access 
  (namespace (string-ascii 64)) 
  (accessor principal) 
  (config-types (list 10 (string-ascii 64))) 
  (expiry (optional uint))
)
  (let ((sender tx-sender))
    (asserts! (is-namespace-registered namespace) (err err-namespace-not-registered))
    
    ;; Validate that all config types are valid
    (asserts! 
      (fold 
        (lambda (config-type result) 
          (and result (is-valid-config-type config-type))
        ) 
        config-types 
        true
      ) 
      (err err-invalid-configuration-type)
    )
    
    ;; If expiry is provided, ensure it's in the future
    (match expiry
      expiry-time (asserts! (> expiry-time block-height) (err err-invalid-expiry))
      true
    )
    
    (map-set config-access-permissions
      { owner: sender, accessor: accessor, namespace: namespace }
      { 
        granted: true, 
        config-types: config-types, 
        expiry: expiry, 
        grant-time: block-height 
      }
    )
    
    (ok true)
  )
)

;; Revoke configuration access
(define-public (revoke-config-access 
  (namespace (string-ascii 64)) 
  (accessor principal)
)
  (let ((sender tx-sender))
    (asserts! (is-namespace-registered namespace) (err err-namespace-not-registered))
    
    (map-set config-access-permissions
      { owner: sender, accessor: accessor, namespace: namespace }
      { 
        granted: false, 
        config-types: (list), 
        expiry: none, 
        grant-time: block-height 
      }
    )
    
    (ok true)
  )
)
  (owner principal) 
  (namespace (string-ascii 64)) 
  (config-id (string-ascii 64))
)
  (ok (map-get? configurations { 
    owner: owner, 
    namespace: namespace, 
    config-id: config-id 
  }))
)

;; Get modification history details
(define-read-only (get-config-modification-history (modification-id uint))
  (ok (map-get? config-modification-history { modification-id: modification-id }))
)

;; Get total number of configuration modifications
(define-read-only (get-config-modification-count)
  (ok (var-get modification-history-counter))
)
)

;; Check if consumer has access to user's data
(define-read-only (check-data-access (user principal) (consumer principal) (data-type (string-ascii 64)))
  (ok (has-access user consumer data-type))
)

;; Get access details for audit
(define-read-only (get-access-details (access-id uint))
  (ok (map-get? access-history { access-id: access-id }))
)

;; Get access history for a user
(define-read-only (get-user-access-history (user principal))
  ;; In a real implementation, this would use an indexer or return filtered results
  ;; Simplification for clarity: returns most recent access ID
  (ok (var-get access-history-counter))
)

;; Public functions

;; Register as a user in the PulseLink system
(define-public (register-user)
  (let ((sender tx-sender))
    (asserts! (not (is-user-registered sender)) (err err-user-already-exists))
    
    (map-set users
      { user: sender }
      { registered: true, registration-time: block-height }
    )
    
    (ok true)
  )
)

;; Register a device for a user
(define-public (register-device (device-id (string-ascii 64)) (device-type (string-ascii 64)))
  (let ((sender tx-sender))
    (asserts! (is-user-registered sender) (err err-user-does-not-exist))
    (asserts! (not (is-device-registered sender device-id)) (err err-device-already-registered))
    
    (map-set user-devices
      { user: sender, device-id: device-id }
      { registered: true, device-type: device-type, registration-time: block-height }
    )
    
    (ok true)
  )
)

;; Remove a device for a user
(define-public (remove-device (device-id (string-ascii 64)))
  (let ((sender tx-sender))
    (asserts! (is-user-registered sender) (err err-user-does-not-exist))
    (asserts! (is-device-registered sender device-id) (err err-device-not-registered))
    
    (map-set user-devices
      { user: sender, device-id: device-id }
      { registered: false, device-type: "", registration-time: u0 }
    )
    
    (ok true)
  )
)

;; Register as a verified data consumer (this would typically involve an off-chain verification process)
(define-public (register-consumer (consumer principal) (consumer-type (string-ascii 64)))
  (let ((sender tx-sender))
    ;; In a production environment, this would require administrative privileges
    ;; This is a simplification for the purpose of this implementation
    (asserts! (is-eq sender (as-contract tx-sender)) (err err-unauthorized))
    (asserts! (not (is-consumer-verified consumer)) (err err-consumer-already-verified))
    
    (map-set verified-consumers
      { consumer: consumer }
      { verified: true, consumer-type: consumer-type, verification-time: block-height }
    )
    
    (ok true)
  )
)

;; Grant data access to a verified consumer
(define-public (grant-data-access 
  (consumer principal) 
  (data-type (string-ascii 64)) 
  (expiry (optional uint)))
  (let ((sender tx-sender))
    (asserts! (is-user-registered sender) (err err-user-does-not-exist))
    (asserts! (is-consumer-verified consumer) (err err-consumer-not-verified))
    (asserts! (is-valid-data-type data-type) (err err-invalid-data-type))
    
    ;; If expiry is provided, ensure it's in the future
    (match expiry
      expiry-time (asserts! (> expiry-time block-height) (err err-invalid-expiry))
      true
    )
    
    (map-set data-access-permissions
      { user: sender, consumer: consumer, data-type: data-type }
      { granted: true, expiry: expiry, grant-time: block-height }
    )
    
    (ok true)
  )
)

;; Revoke data access from a consumer
(define-public (revoke-data-access (consumer principal) (data-type (string-ascii 64)))
  (let ((sender tx-sender))
    (asserts! (is-user-registered sender) (err err-user-does-not-exist))
    (asserts! (is-valid-data-type data-type) (err err-invalid-data-type))
    
    (map-set data-access-permissions
      { user: sender, consumer: consumer, data-type: data-type }
      { granted: false, expiry: none, grant-time: block-height }
    )
    
    (ok true)
  )
)
