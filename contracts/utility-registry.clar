;; Billtag: Utility Registry Contract
;; Manages authorized utility providers and validates bill authenticity

;; Error constants
(define-constant ERR-NOT-AUTHORIZED (err u2001))
(define-constant ERR-PROVIDER-NOT-FOUND (err u2002))
(define-constant ERR-PROVIDER-ALREADY-EXISTS (err u2003))
(define-constant ERR-INVALID-PROVIDER-DATA (err u2004))
(define-constant ERR-PROVIDER-SUSPENDED (err u2005))
(define-constant ERR-INVALID-SERVICE-AREA (err u2006))
(define-constant ERR-REPUTATION-UPDATE-FAILED (err u2007))
(define-constant ERR-BILL-VALIDATION-FAILED (err u2008))

;; Contract owner (admin)
(define-data-var contract-owner principal tx-sender)

;; Provider ID counter
(define-data-var provider-id-counter uint u0)

;; Provider status constants
(define-constant PROVIDER-ACTIVE u1)
(define-constant PROVIDER-SUSPENDED u2)
(define-constant PROVIDER-PENDING u3)
(define-constant PROVIDER-REVOKED u4)

;; Provider registry structure
(define-map provider-registry principal {
  provider-id: uint,
  name: (string-ascii 100),
  service-type: (string-ascii 30),
  service-area: (string-ascii 100),
  license-number: (string-ascii 50),
  contact-info: (string-ascii 200),
  registration-date: uint,
  status: uint,
  reputation-score: uint,
  total-bills-issued: uint,
  total-disputes: uint,
  last-activity: uint
})

;; Provider verification documents
(define-map provider-documents principal {
  license-hash: (buff 32),
  certificate-hash: (buff 32),
  verification-status: bool,
  verification-date: (optional uint),
  verified-by: (optional principal)
})

;; Service area mapping (geographic coverage)
(define-map service-areas (string-ascii 100) (list 100 principal))

;; Provider lookup by ID
(define-map provider-id-to-address uint principal)

;; Provider performance metrics
(define-map provider-metrics principal {
  average-bill-amount: uint,
  on-time-payment-rate: uint,
  customer-satisfaction: uint,
  dispute-resolution-time: uint,
  api-uptime: uint
})

;; Utility type categories
(define-map utility-types (string-ascii 30) {
  category: (string-ascii 20),
  unit-of-measure: (string-ascii 10),
  base-rate: uint,
  is-regulated: bool
})

;; Bill validation patterns
(define-map bill-validation-rules principal {
  min-amount: uint,
  max-amount: uint,
  billing-cycle-days: uint,
  allowed-utility-types: (list 10 (string-ascii 30)),
  requires-usage-data: bool
})

;; Initialize utility types
(map-set utility-types "electricity" {category: "energy", unit-of-measure: "kWh", base-rate: u100, is-regulated: true})
(map-set utility-types "natural-gas" {category: "energy", unit-of-measure: "ccf", base-rate: u150, is-regulated: true})
(map-set utility-types "water" {category: "utility", unit-of-measure: "gal", base-rate: u50, is-regulated: true})
(map-set utility-types "sewage" {category: "utility", unit-of-measure: "gal", base-rate: u30, is-regulated: true})
(map-set utility-types "internet" {category: "telecom", unit-of-measure: "GB", base-rate: u200, is-regulated: false})

;; Read-only functions

;; Get contract owner
(define-read-only (get-contract-owner)
  (var-get contract-owner))

;; Get provider information
(define-read-only (get-provider-info (provider principal))
  (map-get? provider-registry provider))

;; Get provider documents
(define-read-only (get-provider-documents (provider principal))
  (map-get? provider-documents provider))

;; Get provider metrics
(define-read-only (get-provider-metrics (provider principal))
  (map-get? provider-metrics provider))

;; Get providers in service area
(define-read-only (get-providers-in-area (area (string-ascii 100)))
  (default-to (list) (map-get? service-areas area)))

;; Check if provider is active
(define-read-only (is-provider-active (provider principal))
  (match (map-get? provider-registry provider)
    provider-data (is-eq (get status provider-data) PROVIDER-ACTIVE)
    false))

;; Get provider by ID
(define-read-only (get-provider-by-id (provider-id uint))
  (map-get? provider-id-to-address provider-id))

;; Get utility type info
(define-read-only (get-utility-type-info (utility-type (string-ascii 30)))
  (map-get? utility-types utility-type))

;; Get bill validation rules
(define-read-only (get-bill-validation-rules (provider principal))
  (map-get? bill-validation-rules provider))

;; Calculate reputation score
(define-read-only (calculate-reputation-score (provider principal))
  (match (map-get? provider-registry provider)
    provider-data
    (let ((bills-issued (get total-bills-issued provider-data))
          (disputes (get total-disputes provider-data))
          (current-score (get reputation-score provider-data)))
      (if (> bills-issued u0)
        (let ((dispute-rate (/ (* disputes u100) bills-issued)))
          (if (< dispute-rate u5) ;; Less than 5% dispute rate
            (+ current-score u10)
            (if (> current-score u10)
              (- current-score u10)
              u0)))
        current-score))
    u0))

;; Validate bill data
(define-read-only (validate-bill-data 
  (provider principal)
  (amount uint)
  (utility-type (string-ascii 30))
  (usage-amount uint))
  (match (map-get? bill-validation-rules provider)
    rules
    (and
      (>= amount (get min-amount rules))
      (<= amount (get max-amount rules))
      (is-some (index-of (get allowed-utility-types rules) utility-type))
      (or (not (get requires-usage-data rules)) (> usage-amount u0)))
    false))

;; Private functions

;; Add provider to service area index
(define-private (add-to-service-area (area (string-ascii 100)) (provider principal))
  (let ((current-providers (default-to (list) (map-get? service-areas area))))
    (map-set service-areas area (unwrap-panic (as-max-len? (append current-providers provider) u100)))))

;; Remove provider from service area index (simplified)
(define-private (remove-from-service-area (area (string-ascii 100)) (provider principal))
  (map-delete service-areas area))


;; Update provider activity timestamp
(define-private (update-provider-activity (provider principal))
  (match (map-get? provider-registry provider)
    provider-data
    (map-set provider-registry provider (merge provider-data {
      last-activity: stacks-block-height
    }))
    false))

;; Public functions

;; Update contract owner (admin only)
(define-public (set-contract-owner (new-owner principal))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
    (var-set contract-owner new-owner)
    (ok true)))

;; Register new utility provider
(define-public (register-provider 
  (name (string-ascii 100))
  (service-type (string-ascii 30))
  (service-area (string-ascii 100))
  (license-number (string-ascii 50))
  (contact-info (string-ascii 200))
  (license-hash (buff 32))
  (certificate-hash (buff 32)))
  (let ((provider-id (+ (var-get provider-id-counter) u1))
        (current-time stacks-block-height))
    (begin
      ;; Validate inputs
      (asserts! (is-none (map-get? provider-registry tx-sender)) ERR-PROVIDER-ALREADY-EXISTS)
      (asserts! (> (len name) u0) ERR-INVALID-PROVIDER-DATA)
      (asserts! (is-some (map-get? utility-types service-type)) ERR-INVALID-PROVIDER-DATA)
      
      ;; Register provider
      (map-set provider-registry tx-sender {
        provider-id: provider-id,
        name: name,
        service-type: service-type,
        service-area: service-area,
        license-number: license-number,
        contact-info: contact-info,
        registration-date: current-time,
        status: PROVIDER-PENDING,
        reputation-score: u100,
        total-bills-issued: u0,
        total-disputes: u0,
        last-activity: current-time
      })
      
      ;; Store verification documents
      (map-set provider-documents tx-sender {
        license-hash: license-hash,
        certificate-hash: certificate-hash,
        verification-status: false,
        verification-date: none,
        verified-by: none
      })
      
      ;; Set up ID mapping
      (map-set provider-id-to-address provider-id tx-sender)
      
      ;; Initialize validation rules with defaults
      (map-set bill-validation-rules tx-sender {
        min-amount: u1000000, ;; 1 STX minimum
        max-amount: u1000000000000, ;; 1M STX maximum
        billing-cycle-days: u30,
        allowed-utility-types: (list service-type),
        requires-usage-data: true
      })
      
      ;; Initialize metrics
      (map-set provider-metrics tx-sender {
        average-bill-amount: u0,
        on-time-payment-rate: u100,
        customer-satisfaction: u100,
        dispute-resolution-time: u0,
        api-uptime: u100
      })
      
      ;; Update counter
      (var-set provider-id-counter provider-id)
      
      (ok provider-id))))

;; Verify provider (admin only)
(define-public (verify-provider (provider principal))
  (let ((current-time stacks-block-height))
    (begin
      (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
      (asserts! (is-some (map-get? provider-registry provider)) ERR-PROVIDER-NOT-FOUND)
      
      ;; Update provider status
      (match (map-get? provider-registry provider)
        provider-data
        (map-set provider-registry provider (merge provider-data {
          status: PROVIDER-ACTIVE
        }))
        false)
      
      ;; Update verification documents
      (match (map-get? provider-documents provider)
        doc-data
        (map-set provider-documents provider (merge doc-data {
          verification-status: true,
          verification-date: (some current-time),
          verified-by: (some tx-sender)
        }))
        false)
      
      ;; Add to service area
      (match (map-get? provider-registry provider)
        provider-data
        (add-to-service-area (get service-area provider-data) provider)
        false)
      
      (ok true))))

;; Suspend provider (admin only)
(define-public (suspend-provider (provider principal) (reason (string-ascii 200)))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
    (asserts! (is-some (map-get? provider-registry provider)) ERR-PROVIDER-NOT-FOUND)
    
    ;; Update status
    (match (map-get? provider-registry provider)
      provider-data
      (map-set provider-registry provider (merge provider-data {
        status: PROVIDER-SUSPENDED
      }))
      false)
    
    (ok true)))

;; Update provider information (provider only)
(define-public (update-provider-info 
  (contact-info (string-ascii 200))
  (service-area (string-ascii 100)))
  (begin
    (asserts! (is-some (map-get? provider-registry tx-sender)) ERR-PROVIDER-NOT-FOUND)
    
    ;; Update provider data
    (match (map-get? provider-registry tx-sender)
      provider-data
      (let ((old-area (get service-area provider-data)))
        (begin
          (map-set provider-registry tx-sender (merge provider-data {
            contact-info: contact-info,
            service-area: service-area
          }))
          ;; Update service area mapping if changed
          (if (not (is-eq old-area service-area))
            (begin
              (remove-from-service-area old-area tx-sender)
              (add-to-service-area service-area tx-sender))
            true)
          (update-provider-activity tx-sender)))
      false)
    
    (ok true)))

;; Update bill validation rules (provider only)
(define-public (update-validation-rules 
  (min-amount uint)
  (max-amount uint)
  (billing-cycle-days uint)
  (allowed-utility-types (list 10 (string-ascii 30)))
  (requires-usage-data bool))
  (begin
    (asserts! (is-some (map-get? provider-registry tx-sender)) ERR-PROVIDER-NOT-FOUND)
    (asserts! (< min-amount max-amount) ERR-INVALID-PROVIDER-DATA)
    
    (map-set bill-validation-rules tx-sender {
      min-amount: min-amount,
      max-amount: max-amount,
      billing-cycle-days: billing-cycle-days,
      allowed-utility-types: allowed-utility-types,
      requires-usage-data: requires-usage-data
    })
    
    (update-provider-activity tx-sender)
    (ok true)))

;; Record bill issuance (for metrics)
(define-public (record-bill-issued (provider principal) (amount uint))
  (begin
    (asserts! (is-provider-active provider) ERR-PROVIDER-NOT-FOUND)
    
    ;; Update provider stats
    (match (map-get? provider-registry provider)
      provider-data
      (map-set provider-registry provider (merge provider-data {
        total-bills-issued: (+ (get total-bills-issued provider-data) u1)
      }))
      false)
    
    ;; Update metrics
    (match (map-get? provider-metrics provider)
      metrics-data
      (let ((total-bills (get total-bills-issued (unwrap-panic (map-get? provider-registry provider))))
            (current-avg (get average-bill-amount metrics-data)))
        (map-set provider-metrics provider (merge metrics-data {
          average-bill-amount: (/ (+ (* current-avg (- total-bills u1)) amount) total-bills)
        })))
      false)
    
    (update-provider-activity provider)
    (ok true)))

;; Record dispute (for reputation tracking)
(define-public (record-dispute (provider principal))
  (begin
    (asserts! (is-provider-active provider) ERR-PROVIDER-NOT-FOUND)
    
    ;; Update dispute count
    (match (map-get? provider-registry provider)
      provider-data
      (map-set provider-registry provider (merge provider-data {
        total-disputes: (+ (get total-disputes provider-data) u1),
        reputation-score: (calculate-reputation-score provider)
      }))
      false)
    
    (ok true)))

;; Update provider performance metrics (admin only)
(define-public (update-provider-metrics 
  (provider principal)
  (on-time-payment-rate uint)
  (customer-satisfaction uint)
  (dispute-resolution-time uint)
  (api-uptime uint))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
    (asserts! (is-provider-active provider) ERR-PROVIDER-NOT-FOUND)
    
    (match (map-get? provider-metrics provider)
      metrics-data
      (map-set provider-metrics provider (merge metrics-data {
        on-time-payment-rate: on-time-payment-rate,
        customer-satisfaction: customer-satisfaction,
        dispute-resolution-time: dispute-resolution-time,
        api-uptime: api-uptime
      }))
      false)
    
    (ok true)))

