;; VaxTrace - Vaccine Unit Tokenization and Cold Chain Integrity Contract
;; Tokenizes vaccine units and monitors cold chain integrity via decentralized oracles,
;; creating a verifiable pharmaceutical supply primitive on the Stacks blockchain.

;; ============================================================
;; CONSTANTS
;; ============================================================

(define-constant CONTRACT-OWNER tx-sender)

;; Error codes
(define-constant ERR-NOT-AUTHORIZED         (err u100))
(define-constant ERR-NOT-FOUND              (err u101))
(define-constant ERR-ALREADY-EXISTS         (err u102))
(define-constant ERR-INVALID-PARAMS         (err u103))
(define-constant ERR-BATCH-EXPIRED          (err u104))
(define-constant ERR-COLD-CHAIN-BREACH      (err u105))
(define-constant ERR-ALREADY-ADMINISTERED   (err u106))
(define-constant ERR-NOT-ORACLE             (err u107))
(define-constant ERR-ORACLE-ALREADY-EXISTS  (err u108))
(define-constant ERR-TRANSFER-FAILED        (err u109))
(define-constant ERR-QUARANTINED            (err u110))
(define-constant ERR-INSUFFICIENT-CONSENSUS (err u111))
(define-constant ERR-INVALID-TEMP           (err u112))

;; Vaccine unit status codes
(define-constant STATUS-MANUFACTURED  u1)
(define-constant STATUS-IN-TRANSIT    u2)
(define-constant STATUS-AT-FACILITY   u3)
(define-constant STATUS-ADMINISTERED  u4)
(define-constant STATUS-QUARANTINED   u5)
(define-constant STATUS-DESTROYED     u6)

;; Cold chain parameters (temperature stored as integer, unit = 0.1 degrees Celsius)
;; Standard cold chain: 2C to 8C => 20 to 80 in our units
(define-constant COLD-CHAIN-MIN-TEMP  20)   ;; 2.0 C
(define-constant COLD-CHAIN-MAX-TEMP  80)   ;; 8.0 C

;; Ultra-cold chain: -80C to -60C => -800 to -600
(define-constant ULTRA-COLD-MIN-TEMP  -800) ;; -80.0 C
(define-constant ULTRA-COLD-MAX-TEMP  -600) ;; -60.0 C

;; Minimum oracle consensus required (out of registered oracles)
(define-constant MIN-ORACLE-CONSENSUS u3)

;; Maximum temperature readings to store per shipment
(define-constant MAX-READINGS-PER-SHIPMENT u100)

;; Maximum vaccine units per batch (used for fold-based iteration)
(define-constant MAX-BATCH-UNITS u200)

;; Fixed index list u0..u199 for fold iteration over batch units
(define-constant BATCH-UNIT-INDICES
  (list u0 u1 u2 u3 u4 u5 u6 u7 u8 u9
        u10 u11 u12 u13 u14 u15 u16 u17 u18 u19
        u20 u21 u22 u23 u24 u25 u26 u27 u28 u29
        u30 u31 u32 u33 u34 u35 u36 u37 u38 u39
        u40 u41 u42 u43 u44 u45 u46 u47 u48 u49
        u50 u51 u52 u53 u54 u55 u56 u57 u58 u59
        u60 u61 u62 u63 u64 u65 u66 u67 u68 u69
        u70 u71 u72 u73 u74 u75 u76 u77 u78 u79
        u80 u81 u82 u83 u84 u85 u86 u87 u88 u89
        u90 u91 u92 u93 u94 u95 u96 u97 u98 u99
        u100 u101 u102 u103 u104 u105 u106 u107 u108 u109
        u110 u111 u112 u113 u114 u115 u116 u117 u118 u119
        u120 u121 u122 u123 u124 u125 u126 u127 u128 u129
        u130 u131 u132 u133 u134 u135 u136 u137 u138 u139
        u140 u141 u142 u143 u144 u145 u146 u147 u148 u149
        u150 u151 u152 u153 u154 u155 u156 u157 u158 u159
        u160 u161 u162 u163 u164 u165 u166 u167 u168 u169
        u170 u171 u172 u173 u174 u175 u176 u177 u178 u179
        u180 u181 u182 u183 u184 u185 u186 u187 u188 u189
        u190 u191 u192 u193 u194 u195 u196 u197 u198 u199)
)

;; ============================================================
;; DATA MAPS AND VARS
;; ============================================================

;; Global counters
(define-data-var next-batch-id uint u1)
(define-data-var next-unit-id  uint u1)
(define-data-var next-shipment-id uint u1)
(define-data-var oracle-count uint u0)

;; Manufacturer registry
(define-map manufacturers
  { address: principal }
  {
    name:       (string-ascii 64),
    country:    (string-ascii 32),
    license-id: (string-ascii 32),
    active:     bool,
    registered-at: uint
  }
)

;; Oracle registry - trusted temperature sensors / data providers
(define-map oracles
  { address: principal }
  {
    name:       (string-ascii 64),
    endpoint:   (string-ascii 128),
    active:     bool,
    report-count: uint,
    registered-at: uint
  }
)

;; Facility registry (distributors, hospitals, clinics)
(define-map facilities
  { address: principal }
  {
    name:        (string-ascii 64),
    facility-type: (string-ascii 32),  ;; "distributor" | "hospital" | "clinic" | "warehouse"
    location:    (string-ascii 128),
    active:      bool,
    registered-at: uint
  }
)

;; Vaccine batch definition
(define-map vaccine-batches
  { batch-id: uint }
  {
    manufacturer:    principal,
    vaccine-name:    (string-ascii 64),
    lot-number:      (string-ascii 32),
    dose-count:      uint,
    manufactured-at: uint,     ;; block height
    expiry-block:    uint,     ;; block height representing expiry
    ultra-cold:      bool,     ;; true = ultra-cold chain required
    ipfs-cid:        (string-ascii 64),  ;; off-chain batch certificate
    active:          bool
  }
)

;; Individual vaccine unit token
(define-map vaccine-units
  { unit-id: uint }
  {
    batch-id:        uint,
    owner:           principal,
    status:          uint,
    current-location: principal,  ;; facility or manufacturer address
    cold-chain-ok:   bool,
    administered-to: (optional (string-ascii 64)),  ;; anonymised patient ref hash
    administered-at: (optional uint),              ;; block height
    created-at:      uint
  }
)

;; Index: batch -> list of unit IDs (stored as count for enumeration)
(define-map batch-unit-count
  { batch-id: uint }
  { count: uint }
)

;; Index: batch -> unit offset -> unit-id
(define-map batch-unit-index
  { batch-id: uint, offset: uint }
  { unit-id: uint }
)

;; Shipment record
(define-map shipments
  { shipment-id: uint }
  {
    batch-id:      uint,
    unit-count:    uint,
    from-location: principal,
    to-location:   principal,
    initiated-by:  principal,
    started-at:    uint,
    completed-at:  (optional uint),
    cold-chain-ok: bool,
    reading-count: uint,
    status:        (string-ascii 16)  ;; "in-transit" | "delivered" | "breached"
  }
)

;; Temperature readings attached to a shipment
(define-map temperature-readings
  { shipment-id: uint, reading-index: uint }
  {
    oracle:       principal,
    temperature:  int,    ;; in 0.1 C units
    recorded-at:  uint,   ;; block height
    is-breach:    bool
  }
)

;; Oracle votes for a temperature reading consensus
(define-map oracle-consensus
  { shipment-id: uint, round: uint }
  {
    votes:         uint,
    sum-temp:      int,
    finalized:     bool,
    final-temp:    int,
    breach-votes:  uint
  }
)

;; Per-oracle vote tracking (prevent double voting)
(define-map oracle-voted
  { shipment-id: uint, round: uint, oracle: principal }
  { voted: bool }
)

;; Cold chain breach log
(define-map breach-log
  { unit-id: uint, breach-index: uint }
  {
    shipment-id:  uint,
    temperature:  int,
    reported-at:  uint,
    reported-by:  principal
  }
)

(define-map unit-breach-count
  { unit-id: uint }
  { count: uint }
)

;; ============================================================
;; PRIVATE HELPERS
;; ============================================================

(define-private (is-contract-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-registered-manufacturer (addr principal))
  (match (map-get? manufacturers { address: addr })
    mfr (get active mfr)
    false
  )
)

(define-private (is-registered-oracle (addr principal))
  (match (map-get? oracles { address: addr })
    oracle (get active oracle)
    false
  )
)

(define-private (is-registered-facility (addr principal))
  (match (map-get? facilities { address: addr })
    fac (get active fac)
    false
  )
)

(define-private (is-authorized-custodian (addr principal))
  (or
    (is-registered-manufacturer addr)
    (is-registered-facility addr)
  )
)

(define-private (in-cold-chain-range (temp int) (ultra-cold bool))
  (if ultra-cold
    (and (>= temp ULTRA-COLD-MIN-TEMP) (<= temp ULTRA-COLD-MAX-TEMP))
    (and (>= temp COLD-CHAIN-MIN-TEMP) (<= temp COLD-CHAIN-MAX-TEMP))
  )
)

(define-private (get-next-batch-id)
  (let ((id (var-get next-batch-id)))
    (var-set next-batch-id (+ id u1))
    id
  )
)

(define-private (get-next-unit-id)
  (let ((id (var-get next-unit-id)))
    (var-set next-unit-id (+ id u1))
    id
  )
)

(define-private (get-next-shipment-id)
  (let ((id (var-get next-shipment-id)))
    (var-set next-shipment-id (+ id u1))
    id
  )
)

;; ============================================================
;; ADMIN: MANUFACTURER MANAGEMENT
;; ============================================================

(define-public (register-manufacturer
    (addr    principal)
    (name    (string-ascii 64))
    (country (string-ascii 32))
    (license (string-ascii 32)))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (map-get? manufacturers { address: addr })) ERR-ALREADY-EXISTS)
    (asserts! (> (len name) u0) ERR-INVALID-PARAMS)
    (map-set manufacturers
      { address: addr }
      {
        name:          name,
        country:       country,
        license-id:    license,
        active:        true,
        registered-at: stacks-block-height
      }
    )
    (ok addr)
  )
)

(define-public (deactivate-manufacturer (addr principal))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (match (map-get? manufacturers { address: addr })
      mfr (begin
        (map-set manufacturers { address: addr }
          (merge mfr { active: false }))
        (ok true))
      ERR-NOT-FOUND
    )
  )
)

;; ============================================================
;; ADMIN: ORACLE MANAGEMENT
;; ============================================================

(define-public (register-oracle
    (addr     principal)
    (name     (string-ascii 64))
    (endpoint (string-ascii 128)))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (map-get? oracles { address: addr })) ERR-ORACLE-ALREADY-EXISTS)
    (asserts! (> (len name) u0) ERR-INVALID-PARAMS)
    (map-set oracles
      { address: addr }
      {
        name:         name,
        endpoint:     endpoint,
        active:       true,
        report-count: u0,
        registered-at: stacks-block-height
      }
    )
    (var-set oracle-count (+ (var-get oracle-count) u1))
    (ok addr)
  )
)

(define-public (deactivate-oracle (addr principal))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (match (map-get? oracles { address: addr })
      oracle (begin
        (map-set oracles { address: addr }
          (merge oracle { active: false }))
        (var-set oracle-count (- (var-get oracle-count) u1))
        (ok true))
      ERR-NOT-FOUND
    )
  )
)

;; ============================================================
;; ADMIN: FACILITY MANAGEMENT
;; ============================================================

(define-public (register-facility
    (addr          principal)
    (name          (string-ascii 64))
    (facility-type (string-ascii 32))
    (location      (string-ascii 128)))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (map-get? facilities { address: addr })) ERR-ALREADY-EXISTS)
    (asserts! (> (len name) u0) ERR-INVALID-PARAMS)
    (map-set facilities
      { address: addr }
      {
        name:          name,
        facility-type: facility-type,
        location:      location,
        active:        true,
        registered-at: stacks-block-height
      }
    )
    (ok addr)
  )
)

(define-public (deactivate-facility (addr principal))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (match (map-get? facilities { address: addr })
      fac (begin
        (map-set facilities { address: addr }
          (merge fac { active: false }))
        (ok true))
      ERR-NOT-FOUND
    )
  )
)

;; ============================================================
;; MANUFACTURER: BATCH CREATION
;; ============================================================

;; Create a new vaccine batch and mint unit tokens
(define-public (create-batch
    (vaccine-name (string-ascii 64))
    (lot-number   (string-ascii 32))
    (dose-count   uint)
    (expiry-block uint)
    (ultra-cold   bool)
    (ipfs-cid     (string-ascii 64)))
  (let (
    (batch-id  (get-next-batch-id))
    (caller    tx-sender)
  )
    (asserts! (is-registered-manufacturer caller) ERR-NOT-AUTHORIZED)
    (asserts! (> (len vaccine-name) u0) ERR-INVALID-PARAMS)
    (asserts! (> (len lot-number) u0) ERR-INVALID-PARAMS)
    (asserts! (> dose-count u0) ERR-INVALID-PARAMS)
    (asserts! (<= dose-count MAX-BATCH-UNITS) ERR-INVALID-PARAMS)
    (asserts! (> expiry-block stacks-block-height) ERR-INVALID-PARAMS)

    ;; Record batch metadata
    (map-set vaccine-batches
      { batch-id: batch-id }
      {
        manufacturer:    caller,
        vaccine-name:    vaccine-name,
        lot-number:      lot-number,
        dose-count:      dose-count,
        manufactured-at: stacks-block-height,
        expiry-block:    expiry-block,
        ultra-cold:      ultra-cold,
        ipfs-cid:        ipfs-cid,
        active:          true
      }
    )
    (map-set batch-unit-count { batch-id: batch-id } { count: u0 })

    ;; Mint individual unit tokens via fold (no recursion)
    (fold mint-single-unit BATCH-UNIT-INDICES
      { batch-id: batch-id, owner: caller, remaining: dose-count })

    (ok batch-id)
  )
)

;; Fold helper: mint one unit per iteration until `remaining` reaches zero
(define-private (mint-single-unit
    (offset uint)
    (state  { batch-id: uint, owner: principal, remaining: uint }))
  (if (is-eq (get remaining state) u0)
    state
    (let (
      (batch-id      (get batch-id state))
      (owner         (get owner state))
      (unit-id       (get-next-unit-id))
      (current-count (default-to u0
                       (get count (map-get? batch-unit-count { batch-id: batch-id }))))
    )
      (map-set vaccine-units
        { unit-id: unit-id }
        {
          batch-id:         batch-id,
          owner:            owner,
          status:           STATUS-MANUFACTURED,
          current-location: owner,
          cold-chain-ok:    true,
          administered-to:  none,
          administered-at:  none,
          created-at:       stacks-block-height
        }
      )
      (map-set batch-unit-index
        { batch-id: batch-id, offset: current-count }
        { unit-id: unit-id }
      )
      (map-set batch-unit-count
        { batch-id: batch-id }
        { count: (+ current-count u1) }
      )
      { batch-id: batch-id, owner: owner, remaining: (- (get remaining state) u1) }
    )
  )
)

;; ============================================================
;; SHIPMENT: INITIATE TRANSIT
;; ============================================================

(define-public (initiate-shipment
    (batch-id     uint)
    (unit-count   uint)
    (to-location  principal))
  (let (
    (caller      tx-sender)
    (shipment-id (get-next-shipment-id))
  )
    (asserts! (is-authorized-custodian caller) ERR-NOT-AUTHORIZED)
    (asserts! (is-authorized-custodian to-location) ERR-NOT-AUTHORIZED)
    (asserts! (> unit-count u0) ERR-INVALID-PARAMS)

    ;; Verify batch exists and is not expired
    (match (map-get? vaccine-batches { batch-id: batch-id })
      batch (begin
        (asserts! (get active batch) ERR-NOT-FOUND)
        (asserts! (< stacks-block-height (get expiry-block batch)) ERR-BATCH-EXPIRED)

        (map-set shipments
          { shipment-id: shipment-id }
          {
            batch-id:      batch-id,
            unit-count:    unit-count,
            from-location: caller,
            to-location:   to-location,
            initiated-by:  caller,
            started-at:    stacks-block-height,
            completed-at:  none,
            cold-chain-ok: true,
            reading-count: u0,
            status:        "in-transit"
          }
        )
        (ok shipment-id)
      )
      ERR-NOT-FOUND
    )
  )
)

;; ============================================================
;; ORACLES: TEMPERATURE REPORTING
;; ============================================================

;; Oracle submits a temperature reading for a shipment
(define-public (submit-temperature-reading
    (shipment-id uint)
    (temperature int))
  (let (
    (caller tx-sender)
  )
    (asserts! (is-registered-oracle caller) ERR-NOT-ORACLE)

    (match (map-get? shipments { shipment-id: shipment-id })
      shipment (begin
        (asserts! (is-eq (get status shipment) "in-transit") ERR-INVALID-PARAMS)

        ;; Get the batch to determine cold chain type
        (match (map-get? vaccine-batches { batch-id: (get batch-id shipment) })
          batch (let (
            (ultra-cold  (get ultra-cold batch))
            (is-breach   (not (in-cold-chain-range temperature ultra-cold)))
            (round       (get reading-count shipment))
          )
            ;; Check oracle hasn't already voted this round
            (asserts!
              (is-none (map-get? oracle-voted { shipment-id: shipment-id, round: round, oracle: caller }))
              ERR-ALREADY-EXISTS
            )
            ;; Record vote
            (map-set oracle-voted
              { shipment-id: shipment-id, round: round, oracle: caller }
              { voted: true }
            )
            ;; Update consensus record
            (let (
              (existing-consensus
                (default-to
                  { votes: u0, sum-temp: 0, finalized: false, final-temp: 0, breach-votes: u0 }
                  (map-get? oracle-consensus { shipment-id: shipment-id, round: round })
                ))
              (new-votes  (+ (get votes existing-consensus) u1))
              (new-sum    (+ (get sum-temp existing-consensus) temperature))
              (new-breach (if is-breach
                            (+ (get breach-votes existing-consensus) u1)
                            (get breach-votes existing-consensus)))
            )
              (map-set oracle-consensus
                { shipment-id: shipment-id, round: round }
                {
                  votes:        new-votes,
                  sum-temp:     new-sum,
                  finalized:    false,
                  final-temp:   0,
                  breach-votes: new-breach
                }
              )
              ;; Update oracle report count
              (match (map-get? oracles { address: caller })
                oracle-rec (map-set oracles { address: caller }
                  (merge oracle-rec { report-count: (+ (get report-count oracle-rec) u1) }))
                true
              )
              (ok { shipment-id: shipment-id, round: round, is-breach: is-breach })
            )
          )
          ERR-NOT-FOUND
        )
      )
      ERR-NOT-FOUND
    )
  )
)

;; Finalize a consensus round - anyone can call once MIN-ORACLE-CONSENSUS votes are in
(define-public (finalize-temperature-round
    (shipment-id uint)
    (round       uint))
  (match (map-get? oracle-consensus { shipment-id: shipment-id, round: round })
    consensus (begin
      (asserts! (not (get finalized consensus)) ERR-ALREADY-EXISTS)
      (asserts! (>= (get votes consensus) MIN-ORACLE-CONSENSUS) ERR-INSUFFICIENT-CONSENSUS)

      (let (
        (avg-temp   (/ (get sum-temp consensus) (to-int (get votes consensus))))
        (breach     (>= (get breach-votes consensus) MIN-ORACLE-CONSENSUS))
      )
        (map-set oracle-consensus
          { shipment-id: shipment-id, round: round }
          (merge consensus {
            finalized:  true,
            final-temp: avg-temp
          })
        )

        ;; Store the finalized reading
        (match (map-get? shipments { shipment-id: shipment-id })
          shipment (let (
            (new-count   (+ (get reading-count shipment) u1))
            (new-ok      (and (get cold-chain-ok shipment) (not breach)))
            (new-status  (if breach "breached" (get status shipment)))
          )
            (map-set temperature-readings
              { shipment-id: shipment-id, reading-index: round }
              {
                oracle:      tx-sender,
                temperature: avg-temp,
                recorded-at: stacks-block-height,
                is-breach:   breach
              }
            )
            (map-set shipments { shipment-id: shipment-id }
              (merge shipment {
                reading-count: new-count,
                cold-chain-ok: new-ok,
                status:        new-status
              })
            )
            (ok { avg-temp: avg-temp, breach: breach, round: round })
          )
          ERR-NOT-FOUND
        )
      )
    )
    ERR-NOT-FOUND
  )
)

;; ============================================================
;; SHIPMENT: COMPLETE DELIVERY AND TRANSFER CUSTODY
;; ============================================================

(define-public (complete-shipment (shipment-id uint))
  (let ((caller tx-sender))
    (match (map-get? shipments { shipment-id: shipment-id })
      shipment (begin
        (asserts! (is-eq caller (get to-location shipment)) ERR-NOT-AUTHORIZED)
        (asserts!
          (or
            (is-eq (get status shipment) "in-transit")
            (is-eq (get status shipment) "breached")
          )
          ERR-INVALID-PARAMS
        )

        (let (
          (final-status (if (get cold-chain-ok shipment) "delivered" "breached"))
        )
          (map-set shipments { shipment-id: shipment-id }
            (merge shipment {
              completed-at: (some stacks-block-height),
              status:       final-status
            })
          )

          ;; Mark cold chain breach on units in batch if breached
          (if (not (get cold-chain-ok shipment))
            (flag-batch-units-breached (get batch-id shipment))
            true
          )
          (ok { shipment-id: shipment-id, status: final-status })
        )
      )
      ERR-NOT-FOUND
    )
  )
)

;; Fold helper: quarantine one unit per iteration (skips indices beyond batch total)
(define-private (flag-single-unit
    (idx   uint)
    (state { batch-id: uint, total: uint }))
  (if (>= idx (get total state))
    state
    (begin
      (match (map-get? batch-unit-index { batch-id: (get batch-id state), offset: idx })
        unit-ref
          (match (map-get? vaccine-units { unit-id: (get unit-id unit-ref) })
            unit
              (begin
                (if (get cold-chain-ok unit)
                  (map-set vaccine-units
                    { unit-id: (get unit-id unit-ref) }
                    (merge unit { cold-chain-ok: false, status: STATUS-QUARANTINED }))
                  true)
                state)
            state)
        state)
    )
  )
)

;; Flag all units in a batch as cold-chain-breached
(define-private (flag-batch-units-breached (batch-id uint))
  (let ((unit-count (default-to u0 (get count (map-get? batch-unit-count { batch-id: batch-id })))))
    (fold flag-single-unit BATCH-UNIT-INDICES { batch-id: batch-id, total: unit-count })
    true
  )
)

;; ============================================================
;; UNIT TRANSFER (between authorized custodians)
;; ============================================================

(define-public (transfer-unit
    (unit-id     uint)
    (to-location principal))
  (let ((caller tx-sender))
    (asserts! (is-authorized-custodian to-location) ERR-NOT-AUTHORIZED)
    (match (map-get? vaccine-units { unit-id: unit-id })
      unit (begin
        (asserts! (is-eq (get owner unit) caller) ERR-NOT-AUTHORIZED)
        (asserts! (not (is-eq (get status unit) STATUS-ADMINISTERED)) ERR-ALREADY-ADMINISTERED)
        (asserts! (not (is-eq (get status unit) STATUS-DESTROYED)) ERR-INVALID-PARAMS)
        (asserts! (get cold-chain-ok unit) ERR-COLD-CHAIN-BREACH)

        ;; Verify batch not expired
        (match (map-get? vaccine-batches { batch-id: (get batch-id unit) })
          batch (begin
            (asserts! (< stacks-block-height (get expiry-block batch)) ERR-BATCH-EXPIRED)
            (map-set vaccine-units { unit-id: unit-id }
              (merge unit {
                owner:            to-location,
                current-location: to-location,
                status:           STATUS-IN-TRANSIT
              })
            )
            (ok unit-id)
          )
          ERR-NOT-FOUND
        )
      )
      ERR-NOT-FOUND
    )
  )
)

;; Mark a unit as received at a facility
(define-public (receive-unit (unit-id uint))
  (let ((caller tx-sender))
    (asserts! (is-registered-facility caller) ERR-NOT-AUTHORIZED)
    (match (map-get? vaccine-units { unit-id: unit-id })
      unit (begin
        (asserts! (is-eq (get owner unit) caller) ERR-NOT-AUTHORIZED)
        (asserts! (is-eq (get status unit) STATUS-IN-TRANSIT) ERR-INVALID-PARAMS)
        (map-set vaccine-units { unit-id: unit-id }
          (merge unit { status: STATUS-AT-FACILITY })
        )
        (ok unit-id)
      )
      ERR-NOT-FOUND
    )
  )
)

;; ============================================================
;; ADMINISTRATION: RECORD VACCINE DOSE GIVEN
;; ============================================================

(define-public (administer-unit
    (unit-id    uint)
    (patient-ref (string-ascii 64)))
  (let ((caller tx-sender))
    (asserts! (is-registered-facility caller) ERR-NOT-AUTHORIZED)
    (match (map-get? vaccine-units { unit-id: unit-id })
      unit (begin
        (asserts! (is-eq (get owner unit) caller) ERR-NOT-AUTHORIZED)
        (asserts! (is-eq (get status unit) STATUS-AT-FACILITY) ERR-INVALID-PARAMS)
        (asserts! (not (is-eq (get status unit) STATUS-ADMINISTERED)) ERR-ALREADY-ADMINISTERED)
        (asserts! (get cold-chain-ok unit) ERR-COLD-CHAIN-BREACH)
        (asserts! (not (is-eq (get status unit) STATUS-QUARANTINED)) ERR-QUARANTINED)

        ;; Verify batch not expired
        (match (map-get? vaccine-batches { batch-id: (get batch-id unit) })
          batch (begin
            (asserts! (< stacks-block-height (get expiry-block batch)) ERR-BATCH-EXPIRED)
            (map-set vaccine-units { unit-id: unit-id }
              (merge unit {
                status:          STATUS-ADMINISTERED,
                administered-to: (some patient-ref),
                administered-at: (some stacks-block-height)
              })
            )
            (ok unit-id)
          )
          ERR-NOT-FOUND
        )
      )
      ERR-NOT-FOUND
    )
  )
)

;; ============================================================
;; QUARANTINE AND DESTRUCTION
;; ============================================================

(define-public (quarantine-unit (unit-id uint))
  (let ((caller tx-sender))
    (asserts! (is-authorized-custodian caller) ERR-NOT-AUTHORIZED)
    (match (map-get? vaccine-units { unit-id: unit-id })
      unit (begin
        (asserts! (is-eq (get owner unit) caller) ERR-NOT-AUTHORIZED)
        (asserts! (not (is-eq (get status unit) STATUS-ADMINISTERED)) ERR-ALREADY-ADMINISTERED)
        (map-set vaccine-units { unit-id: unit-id }
          (merge unit {
            status:        STATUS-QUARANTINED,
            cold-chain-ok: false
          })
        )
        (ok unit-id)
      )
      ERR-NOT-FOUND
    )
  )
)

(define-public (destroy-unit (unit-id uint))
  (let ((caller tx-sender))
    (asserts! (is-authorized-custodian caller) ERR-NOT-AUTHORIZED)
    (match (map-get? vaccine-units { unit-id: unit-id })
      unit (begin
        (asserts! (is-eq (get owner unit) caller) ERR-NOT-AUTHORIZED)
        (asserts! (is-eq (get status unit) STATUS-QUARANTINED) ERR-INVALID-PARAMS)
        (map-set vaccine-units { unit-id: unit-id }
          (merge unit { status: STATUS-DESTROYED })
        )
        (ok unit-id)
      )
      ERR-NOT-FOUND
    )
  )
)

;; ============================================================
;; READ-ONLY QUERIES
;; ============================================================

(define-read-only (get-batch (batch-id uint))
  (map-get? vaccine-batches { batch-id: batch-id })
)

(define-read-only (get-unit (unit-id uint))
  (map-get? vaccine-units { unit-id: unit-id })
)

(define-read-only (get-shipment (shipment-id uint))
  (map-get? shipments { shipment-id: shipment-id })
)

(define-read-only (get-temperature-reading (shipment-id uint) (reading-index uint))
  (map-get? temperature-readings { shipment-id: shipment-id, reading-index: reading-index })
)

(define-read-only (get-oracle-consensus (shipment-id uint) (round uint))
  (map-get? oracle-consensus { shipment-id: shipment-id, round: round })
)

(define-read-only (get-manufacturer (addr principal))
  (map-get? manufacturers { address: addr })
)

(define-read-only (get-oracle (addr principal))
  (map-get? oracles { address: addr })
)

(define-read-only (get-facility (addr principal))
  (map-get? facilities { address: addr })
)

(define-read-only (get-batch-unit-count (batch-id uint))
  (default-to u0 (get count (map-get? batch-unit-count { batch-id: batch-id })))
)

(define-read-only (get-batch-unit-at-index (batch-id uint) (offset uint))
  (map-get? batch-unit-index { batch-id: batch-id, offset: offset })
)

(define-read-only (get-total-oracle-count)
  (var-get oracle-count)
)

(define-read-only (get-next-ids)
  {
    next-batch-id:    (var-get next-batch-id),
    next-unit-id:     (var-get next-unit-id),
    next-shipment-id: (var-get next-shipment-id)
  }
)

(define-read-only (is-batch-expired (batch-id uint))
  (match (map-get? vaccine-batches { batch-id: batch-id })
    batch (>= stacks-block-height (get expiry-block batch))
    true
  )
)

(define-read-only (is-unit-safe-to-administer (unit-id uint))
  (match (map-get? vaccine-units { unit-id: unit-id })
    unit (and
      (get cold-chain-ok unit)
      (is-eq (get status unit) STATUS-AT-FACILITY)
      (not (is-batch-expired (get batch-id unit)))
    )
    false
  )
)

(define-read-only (get-unit-provenance (unit-id uint))
  (match (map-get? vaccine-units { unit-id: unit-id })
    unit (match (map-get? vaccine-batches { batch-id: (get batch-id unit) })
      batch (some {
        unit-id:          unit-id,
        batch-id:         (get batch-id unit),
        vaccine-name:     (get vaccine-name batch),
        lot-number:       (get lot-number batch),
        manufacturer:     (get manufacturer batch),
        manufactured-at:  (get manufactured-at batch),
        expiry-block:     (get expiry-block batch),
        ultra-cold:       (get ultra-cold batch),
        ipfs-cid:         (get ipfs-cid batch),
        owner:            (get owner unit),
        status:           (get status unit),
        cold-chain-ok:    (get cold-chain-ok unit),
        administered-to:  (get administered-to unit),
        administered-at:  (get administered-at unit)
      })
      none
    )
    none
  )
)
