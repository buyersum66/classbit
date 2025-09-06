;; Classbit Attendance Registry Contract
;; On-chain classroom attendance management with teacher verification
;; Manages attendance records, teacher authentication, and student tracking

;; Data Variables
(define-data-var contract-admin principal tx-sender)
(define-data-var attendance-counter uint u0)
(define-data-var teacher-counter uint u0)
(define-data-var student-counter uint u0)
(define-data-var system-active bool true)

;; Data Maps
(define-map attendance-records uint {
  class-id: uint,
  student-hash: (string-ascii 64),
  teacher: principal,
  attendance-status: (string-ascii 10),
  session-date: uint,
  check-in-time: (optional uint),
  check-out-time: (optional uint),
  verification-block: uint,
  notes: (optional (string-ascii 200)),
  verified: bool
})

(define-map teachers principal {
  id: uint,
  name: (string-ascii 100),
  institution: (string-ascii 100),
  registration-block: uint,
  total-classes: uint,
  active: bool,
  verification-level: uint
})

(define-map students (string-ascii 64) {
  id: uint,
  enrollment-block: uint,
  total-classes: uint,
  total-present: uint,
  total-absent: uint,
  total-late: uint,
  active: bool
})

(define-map class-sessions uint {
  teacher: principal,
  class-name: (string-ascii 100),
  session-date: uint,
  start-time: uint,
  end-time: uint,
  total-enrolled: uint,
  total-attended: uint,
  session-active: bool
})

(define-map teacher-class-assignments principal (list 20 uint))

(define-map daily-attendance-stats { date: uint, teacher: principal } {
  total-students: uint,
  present-count: uint,
  absent-count: uint,
  late-count: uint,
  attendance-rate: uint
})

;; Error Codes
(define-constant err-admin-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-input (err u103))
(define-constant err-system-inactive (err u104))
(define-constant err-unauthorized (err u105))
(define-constant err-session-closed (err u106))
(define-constant err-duplicate-attendance (err u107))

;; Teacher Management Functions

(define-public (register-teacher (name (string-ascii 100)) (institution (string-ascii 100)))
  (let 
    (
      (teacher-id (+ (var-get teacher-counter) u1))
      (current-block stacks-block-height)
    )
    (asserts! (var-get system-active) err-system-inactive)
    (asserts! (is-none (map-get? teachers tx-sender)) err-already-exists)
    (asserts! (> (len name) u0) err-invalid-input)
    (asserts! (> (len institution) u0) err-invalid-input)
    
    (map-set teachers tx-sender {
      id: teacher-id,
      name: name,
      institution: institution,
      registration-block: current-block,
      total-classes: u0,
      active: true,
      verification-level: u1
    })
    
    (var-set teacher-counter teacher-id)
    (ok teacher-id)
  )
)

(define-public (update-teacher-verification (teacher principal) (level uint))
  (let 
    (
      (teacher-data (unwrap! (map-get? teachers teacher) err-not-found))
    )
    (asserts! (is-eq tx-sender (var-get contract-admin)) err-admin-only)
    (asserts! (and (>= level u1) (<= level u3)) err-invalid-input)
    
    (map-set teachers teacher 
      (merge teacher-data { verification-level: level })
    )
    (ok true)
  )
)

;; Student Management Functions

(define-public (register-student (student-hash (string-ascii 64)))
  (let 
    (
      (student-id (+ (var-get student-counter) u1))
      (current-block stacks-block-height)
    )
    (asserts! (var-get system-active) err-system-inactive)
    (asserts! (is-none (map-get? students student-hash)) err-already-exists)
    (asserts! (is-eq (len student-hash) u64) err-invalid-input)
    
    (map-set students student-hash {
      id: student-id,
      enrollment-block: current-block,
      total-classes: u0,
      total-present: u0,
      total-absent: u0,
      total-late: u0,
      active: true
    })
    
    (var-set student-counter student-id)
    (ok student-id)
  )
)

;; Attendance Management Functions

(define-public (mark-attendance 
    (class-id uint)
    (student-hash (string-ascii 64))
    (attendance-status (string-ascii 10))
    (notes (optional (string-ascii 200)))
  )
  (let 
    (
      (attendance-id (+ (var-get attendance-counter) u1))
      (current-block stacks-block-height)
      (teacher-data (unwrap! (map-get? teachers tx-sender) err-unauthorized))
      (student-data (unwrap! (map-get? students student-hash) err-not-found))
      (session-data (unwrap! (map-get? class-sessions class-id) err-not-found))
    )
    (asserts! (var-get system-active) err-system-inactive)
    (asserts! (get active teacher-data) err-unauthorized)
    (asserts! (is-eq (get teacher session-data) tx-sender) err-unauthorized)
    (asserts! (get session-active session-data) err-session-closed)
    (asserts! (or (is-eq attendance-status "present") 
                  (is-eq attendance-status "absent")
                  (is-eq attendance-status "late")
                  (is-eq attendance-status "excused")) err-invalid-input)
    
    ;; Create attendance record
    (map-set attendance-records attendance-id {
      class-id: class-id,
      student-hash: student-hash,
      teacher: tx-sender,
      attendance-status: attendance-status,
      session-date: (get session-date session-data),
      check-in-time: (if (is-eq attendance-status "present") (some current-block) none),
      check-out-time: none,
      verification-block: current-block,
      notes: notes,
      verified: true
    })
    
    ;; Update student statistics
    (let 
      (
        (new-total-classes (+ (get total-classes student-data) u1))
        (new-present (if (is-eq attendance-status "present") 
                        (+ (get total-present student-data) u1)
                        (get total-present student-data)))
        (new-absent (if (is-eq attendance-status "absent")
                       (+ (get total-absent student-data) u1)
                       (get total-absent student-data)))
        (new-late (if (is-eq attendance-status "late")
                     (+ (get total-late student-data) u1)
                     (get total-late student-data)))
      )
      (map-set students student-hash 
        (merge student-data {
          total-classes: new-total-classes,
          total-present: new-present,
          total-absent: new-absent,
          total-late: new-late
        })
      )
    )
    
    ;; Update session statistics
    (let 
      (
        (new-attendance-count (if (is-eq attendance-status "present")
                                 (+ (get total-attended session-data) u1)
                                 (get total-attended session-data)))
      )
      (map-set class-sessions class-id 
        (merge session-data { total-attended: new-attendance-count })
      )
    )
    
    (var-set attendance-counter attendance-id)
    (ok attendance-id)
  )
)

(define-public (create-class-session 
    (class-name (string-ascii 100))
    (session-date uint)
    (start-time uint)
    (end-time uint)
  )
  (let 
    (
      (class-id (+ (var-get attendance-counter) u1))
      (teacher-data (unwrap! (map-get? teachers tx-sender) err-unauthorized))
    )
    (asserts! (var-get system-active) err-system-inactive)
    (asserts! (get active teacher-data) err-unauthorized)
    (asserts! (> (len class-name) u0) err-invalid-input)
    (asserts! (< start-time end-time) err-invalid-input)
    
    (map-set class-sessions class-id {
      teacher: tx-sender,
      class-name: class-name,
      session-date: session-date,
      start-time: start-time,
      end-time: end-time,
      total-enrolled: u0,
      total-attended: u0,
      session-active: true
    })
    
    ;; Update teacher's class count
    (map-set teachers tx-sender 
      (merge teacher-data { 
        total-classes: (+ (get total-classes teacher-data) u1) 
      })
    )
    
    (ok class-id)
  )
)

(define-public (close-class-session (class-id uint))
  (let 
    (
      (session-data (unwrap! (map-get? class-sessions class-id) err-not-found))
    )
    (asserts! (is-eq (get teacher session-data) tx-sender) err-unauthorized)
    (asserts! (get session-active session-data) err-session-closed)
    
    (map-set class-sessions class-id 
      (merge session-data { session-active: false })
    )
    (ok true)
  )
)

;; Administrative Functions

(define-public (toggle-system-status)
  (begin
    (asserts! (is-eq tx-sender (var-get contract-admin)) err-admin-only)
    (var-set system-active (not (var-get system-active)))
    (ok (var-get system-active))
  )
)

(define-public (transfer-admin (new-admin principal))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-admin)) err-admin-only)
    (var-set contract-admin new-admin)
    (ok true)
  )
)

;; Read-Only Functions

(define-read-only (get-attendance-record (attendance-id uint))
  (map-get? attendance-records attendance-id)
)

(define-read-only (get-teacher (teacher principal))
  (map-get? teachers teacher)
)

(define-read-only (get-student (student-hash (string-ascii 64)))
  (map-get? students student-hash)
)

(define-read-only (get-class-session (class-id uint))
  (map-get? class-sessions class-id)
)

(define-read-only (get-system-stats)
  {
    total-attendance-records: (var-get attendance-counter),
    total-teachers: (var-get teacher-counter),
    total-students: (var-get student-counter),
    system-active: (var-get system-active),
    contract-admin: (var-get contract-admin)
  }
)

(define-read-only (calculate-attendance-rate (student-hash (string-ascii 64)))
  (match (map-get? students student-hash)
    student-data 
      (let 
        (
          (total-classes (get total-classes student-data))
          (present-count (get total-present student-data))
        )
        (if (> total-classes u0)
          (* (/ present-count total-classes) u100)
          u0
        )
      )
    u0
  )
)

(define-read-only (get-class-attendance-rate (class-id uint))
  (match (map-get? class-sessions class-id)
    session-data 
      (let 
        (
          (enrolled (get total-enrolled session-data))
          (attended (get total-attended session-data))
        )
        (if (> enrolled u0)
          (* (/ attended enrolled) u100)
          u0
        )
      )
    u0
  )
)
