;; Billtag: Bill NFT Contract
;; Tokenizes utility bills as NFTs with payment tracking and metadata

;; Define the NFT for utility bills
(define-non-fungible-token utility-bill uint)

;; Error constants
(define-constant ERR-NOT-OWNER (err u1001))
(define-constant ERR-NOT-AUTHORIZED (err u1002))
(define-constant ERR-BILL-NOT-FOUND (err u1003))
(define-constant ERR-ALREADY-PAID (err u1004))
(define-constant ERR-BILL-OVERDUE (err u1005))
(define-constant ERR-INVALID-AMOUNT (err u1006))
(define-constant ERR-PROVIDER-NOT-REGISTERED (err u1007))
(define-constant ERR-BILL-ALREADY-EXISTS (err u1008))

;; Contract owner (admin)
(define-data-var contract-owner principal tx-sender)

;; Bill counter for unique IDs
(define-data-var bill-id-counter uint u0)

;; Payment status constants
(define-constant PAYMENT-PENDING u0)
(define-constant PAYMENT-PAID u1)
(define-constant PAYMENT-OVERDUE u2)

;; Bill metadata structure
(define-map bill-metadata uint {
  provider: principal,
  customer: principal,
  bill-id: uint,
  amount: uint,
  due-date: uint,
  issue-date: uint,
  utility-type: (string-ascii 20),
  billing-period: (string-ascii 30),
  usage-amount: uint,
  payment-status: uint,
  payment-date: (optional uint),
  late-fee: uint,
  discount: uint
})

;; Utility provider registry (simplified - references main registry contract)
(define-map authorized-providers principal bool)

;; Bill hash to token ID mapping (prevents duplicate bills)
(define-map bill-hash-to-token (buff 32) uint)

;; Customer bill index for easy querying
(define-map customer-bills principal (list 1000 uint))

;; Provider bill index
(define-map provider-bills principal (list 1000 uint))

;; Payment history tracking
(define-map payment-history uint {
  paid-amount: uint,
  payment-method: (string-ascii 20),
  transaction-id: (optional (string-ascii 64)),
  processed-by: principal
})

;; Contract configuration
(define-map contract-config (string-ascii 20) uint)

;; Initialize contract configuration
(map-set contract-config "max-late-fee" u50000000) ;; 50 STX max late fee
(map-set contract-config "grace-period" u604800) ;; 7 days grace period

;; Get contract owner
(define-read-only (get-contract-owner)
  (var-get contract-owner))

;; Get next bill ID
(define-read-only (get-next-bill-id)
  (+ (var-get bill-id-counter) u1))

;; Get bill metadata
(define-read-only (get-bill-metadata (token-id uint))
  (map-get? bill-metadata token-id))

;; Get bill owner
(define-read-only (get-bill-owner (token-id uint))
  (nft-get-owner? utility-bill token-id))

;; Get payment history
(define-read-only (get-payment-history (token-id uint))
  (map-get? payment-history token-id))

;; Check if provider is authorized
(define-read-only (is-provider-authorized (provider principal))
  (default-to false (map-get? authorized-providers provider)))

;; Get customer bills
(define-read-only (get-customer-bills (customer principal))
  (default-to (list) (map-get? customer-bills customer)))

;; Get provider bills
(define-read-only (get-provider-bills (provider principal))
  (default-to (list) (map-get? provider-bills provider)))

;; Calculate late fee
(define-read-only (calculate-late-fee (token-id uint))
  (match (map-get? bill-metadata token-id)
    bill-data
    (let ((current-time stacks-block-height)
          (due-date (get due-date bill-data))
          (amount (get amount bill-data))
          (max-late-fee (default-to u50000000 (map-get? contract-config "max-late-fee")))
          (grace-period (default-to u604800 (map-get? contract-config "grace-period"))))
      (if (> current-time (+ due-date grace-period))
        (let ((days-late (/ (- current-time due-date) u86400))
              (calculated-fee (* amount (/ days-late u100))))
          (if (> calculated-fee max-late-fee)
            max-late-fee
            calculated-fee))
        u0))
    u0))

;; Check if bill is overdue
(define-read-only (is-bill-overdue (token-id uint))
  (match (map-get? bill-metadata token-id)
    bill-data
    (let ((current-time stacks-block-height)
          (due-date (get due-date bill-data))
          (grace-period (default-to u604800 (map-get? contract-config "grace-period"))))
      (> current-time (+ due-date grace-period)))
    false))

;; Generate bill hash for uniqueness
(define-private (generate-bill-hash (provider principal) (bill-id uint) (amount uint) (due-date uint))
  (keccak256 (concat (concat (concat 
    (unwrap-panic (to-consensus-buff? provider))
    (unwrap-panic (to-consensus-buff? bill-id)))
    (unwrap-panic (to-consensus-buff? amount)))
    (unwrap-panic (to-consensus-buff? due-date)))))

;; Add bill to customer index
(define-private (add-bill-to-customer-index (customer principal) (token-id uint))
  (let ((current-bills (default-to (list) (map-get? customer-bills customer))))
    (map-set customer-bills customer (unwrap-panic (as-max-len? (append current-bills token-id) u1000)))))

;; Add bill to provider index
(define-private (add-bill-to-provider-index (provider principal) (token-id uint))
  (let ((current-bills (default-to (list) (map-get? provider-bills provider))))
    (map-set provider-bills provider (unwrap-panic (as-max-len? (append current-bills token-id) u1000)))))

;; Update contract owner (admin only)
(define-public (set-contract-owner (new-owner principal))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
    (var-set contract-owner new-owner)
    (ok true)))

;; Authorize utility provider (admin only)
(define-public (authorize-provider (provider principal))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
    (map-set authorized-providers provider true)
    (ok true)))

;; Revoke provider authorization (admin only)
(define-public (revoke-provider-authorization (provider principal))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
    (map-delete authorized-providers provider)
    (ok true)))

;; Update contract configuration (admin only)
(define-public (update-contract-config (key (string-ascii 20)) (value uint))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
    (map-set contract-config key value)
    (ok true)))

;; Mint new bill NFT (authorized providers only)
(define-public (mint-bill 
  (customer principal)
  (external-bill-id uint)
  (amount uint)
  (due-date uint)
  (utility-type (string-ascii 20))
  (billing-period (string-ascii 30))
  (usage-amount uint)
  (discount uint))
  (let ((token-id (+ (var-get bill-id-counter) u1))
        (current-time stacks-block-height)
        (bill-hash (generate-bill-hash tx-sender external-bill-id amount due-date)))
    (begin
      ;; Validate inputs
      (asserts! (is-provider-authorized tx-sender) ERR-PROVIDER-NOT-REGISTERED)
      (asserts! (> amount u0) ERR-INVALID-AMOUNT)
      (asserts! (is-none (map-get? bill-hash-to-token bill-hash)) ERR-BILL-ALREADY-EXISTS)
      
      ;; Mint NFT
      (try! (nft-mint? utility-bill token-id customer))
      
      ;; Store metadata
      (map-set bill-metadata token-id {
        provider: tx-sender,
        customer: customer,
        bill-id: external-bill-id,
        amount: amount,
        due-date: due-date,
        issue-date: current-time,
        utility-type: utility-type,
        billing-period: billing-period,
        usage-amount: usage-amount,
        payment-status: PAYMENT-PENDING,
        payment-date: none,
        late-fee: u0,
        discount: discount
      })
      
      ;; Update mappings
      (map-set bill-hash-to-token bill-hash token-id)
      (add-bill-to-customer-index customer token-id)
      (add-bill-to-provider-index tx-sender token-id)
      
      ;; Increment counter
      (var-set bill-id-counter token-id)
      
      (ok token-id))))

;; Transfer bill NFT
(define-public (transfer-bill (token-id uint) (new-owner principal))
  (let ((current-owner (unwrap! (nft-get-owner? utility-bill token-id) ERR-BILL-NOT-FOUND)))
    (begin
      (asserts! (is-eq tx-sender current-owner) ERR-NOT-OWNER)
      (nft-transfer? utility-bill token-id tx-sender new-owner))))

;; Record payment (provider or bill owner only)
(define-public (record-payment 
  (token-id uint)
  (paid-amount uint)
  (payment-method (string-ascii 20))
  (transaction-id (optional (string-ascii 64))))
  (let ((bill-data (unwrap! (map-get? bill-metadata token-id) ERR-BILL-NOT-FOUND))
        (current-time stacks-block-height)
        (bill-owner (unwrap! (nft-get-owner? utility-bill token-id) ERR-BILL-NOT-FOUND))
        (late-fee (calculate-late-fee token-id))
        (total-due (+ (get amount bill-data) late-fee)))
    (begin
      ;; Authorization check
      (asserts! (or (is-eq tx-sender bill-owner) 
                   (is-eq tx-sender (get provider bill-data))
                   (is-eq tx-sender (var-get contract-owner))) ERR-NOT-AUTHORIZED)
      
      ;; Validate payment
      (asserts! (is-eq (get payment-status bill-data) PAYMENT-PENDING) ERR-ALREADY-PAID)
      (asserts! (>= paid-amount total-due) ERR-INVALID-AMOUNT)
      
      ;; Update bill metadata
      (map-set bill-metadata token-id (merge bill-data {
        payment-status: PAYMENT-PAID,
        payment-date: (some current-time),
        late-fee: late-fee
      }))
      
      ;; Store payment history
      (map-set payment-history token-id {
        paid-amount: paid-amount,
        payment-method: payment-method,
        transaction-id: transaction-id,
        processed-by: tx-sender
      })
      
      (ok true))))

;; Update bill status to overdue (automated or admin)
(define-public (mark-bill-overdue (token-id uint))
  (let ((bill-data (unwrap! (map-get? bill-metadata token-id) ERR-BILL-NOT-FOUND)))
    (begin
      (asserts! (or (is-eq tx-sender (get provider bill-data))
                   (is-eq tx-sender (var-get contract-owner))) ERR-NOT-AUTHORIZED)
      (asserts! (is-bill-overdue token-id) ERR-BILL-OVERDUE)
      (asserts! (is-eq (get payment-status bill-data) PAYMENT-PENDING) ERR-ALREADY-PAID)
      
      ;; Update status and calculate late fee
      (map-set bill-metadata token-id (merge bill-data {
        payment-status: PAYMENT-OVERDUE,
        late-fee: (calculate-late-fee token-id)
      }))
      
      (ok true))))

;; Dispute bill (bill owner only)
(define-public (dispute-bill (token-id uint) (dispute-reason (string-ascii 200)))
  (let ((bill-owner (unwrap! (nft-get-owner? utility-bill token-id) ERR-BILL-NOT-FOUND))
        (bill-data (unwrap! (map-get? bill-metadata token-id) ERR-BILL-NOT-FOUND)))
    (begin
      (asserts! (is-eq tx-sender bill-owner) ERR-NOT-OWNER)
      ;; In a full implementation, this would create a dispute record
      ;; For now, we'll just emit an event by returning the dispute info
      (ok {token-id: token-id, dispute-reason: dispute-reason, disputed-by: tx-sender}))))


