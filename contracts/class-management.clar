;; Classbit Class Management Contract
;; Manages class creation, enrollment, teacher assignments, and academic scheduling
;; Provides institutional management and class organization capabilities

;; Data Variables
(define-data-var contract-admin principal tx-sender)
(define-data-var class-counter uint u0)
(define-data-var enrollment-counter uint u0)
(define-data-var institution-counter uint u0)
(define-data-var semester-counter uint u0)
(define-data-var system-active bool true)

;; Data Maps
(define-map classes uint {
  class-code: (string-ascii 20),
  class-name: (string-ascii 100),
  instructor: principal,
  institution-id: uint,
  semester-id: uint,
  max-capacity: uint,
  current-enrollment: uint,
  schedule: (string-ascii 200),
  location: (string-ascii 100),
  credits: uint,
  status: (string-ascii 20),
  created-block: uint
})

(define-map enrollments uint {
  class-id: uint,
  student-hash: (string-ascii 64),
  enrollment-date: uint,
  enrollment-status: (string-ascii 20),
  grade: (optional (string-ascii 5)),
  attendance-percentage: uint,
  enrollment-block: uint
})

(define-map institutions uint {
  name: (string-ascii 100),
  admin: principal,
  total-classes: uint,
  total-students: uint,
  registration-block: uint,
  active: bool,
  accreditation: (string-ascii 50)
})

(define-map semesters uint {
  semester-name: (string-ascii 50),
  start-date: uint,
  end-date: uint,
  institution-id: uint,
  total-classes: uint,
  active: bool,
  created-block: uint
})

(define-map class-enrollments uint (list 200 (string-ascii 64)))

(define-map student-enrollments (string-ascii 64) (list 10 uint))

(define-map instructor-classes principal (list 20 uint))

(define-map class-schedules uint {
  days-of-week: (list 7 bool),
  start-time: uint,
  end-time: uint,
  room-number: (string-ascii 20),
  building: (string-ascii 50)
})

;; Error Codes
(define-constant err-admin-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-already-exists (err u202))
(define-constant err-invalid-input (err u203))
(define-constant err-system-inactive (err u204))
(define-constant err-unauthorized (err u205))
(define-constant err-class-full (err u206))
(define-constant err-enrollment-closed (err u207))
(define-constant err-already-enrolled (err u208))
(define-constant err-invalid-capacity (err u209))

;; Institution Management Functions

(define-public (register-institution 
    (name (string-ascii 100))
    (admin principal)
    (accreditation (string-ascii 50))
  )
  (let 
    (
      (institution-id (+ (var-get institution-counter) u1))
      (current-block stacks-block-height)
    )
    (asserts! (is-eq tx-sender (var-get contract-admin)) err-admin-only)
    (asserts! (var-get system-active) err-system-inactive)
    (asserts! (> (len name) u0) err-invalid-input)
    (asserts! (> (len accreditation) u0) err-invalid-input)
    
    (map-set institutions institution-id {
      name: name,
      admin: admin,
      total-classes: u0,
      total-students: u0,
      registration-block: current-block,
      active: true,
      accreditation: accreditation
    })
    
    (var-set institution-counter institution-id)
    (ok institution-id)
  )
)

(define-public (create-semester 
    (semester-name (string-ascii 50))
    (start-date uint)
    (end-date uint)
    (institution-id uint)
  )
  (let 
    (
      (semester-id (+ (var-get semester-counter) u1))
      (current-block stacks-block-height)
      (institution-data (unwrap! (map-get? institutions institution-id) err-not-found))
    )
    (asserts! (var-get system-active) err-system-inactive)
    (asserts! (or (is-eq tx-sender (get admin institution-data)) 
                  (is-eq tx-sender (var-get contract-admin))) err-unauthorized)
    (asserts! (> (len semester-name) u0) err-invalid-input)
    (asserts! (< start-date end-date) err-invalid-input)
    
    (map-set semesters semester-id {
      semester-name: semester-name,
      start-date: start-date,
      end-date: end-date,
      institution-id: institution-id,
      total-classes: u0,
      active: true,
      created-block: current-block
    })
    
    (var-set semester-counter semester-id)
    (ok semester-id)
  )
)

;; Class Management Functions

(define-public (create-class 
    (class-code (string-ascii 20))
    (class-name (string-ascii 100))
    (institution-id uint)
    (semester-id uint)
    (max-capacity uint)
    (schedule (string-ascii 200))
    (location (string-ascii 100))
    (credits uint)
  )
  (let 
    (
      (class-id (+ (var-get class-counter) u1))
      (current-block stacks-block-height)
      (institution-data (unwrap! (map-get? institutions institution-id) err-not-found))
      (semester-data (unwrap! (map-get? semesters semester-id) err-not-found))
    )
    (asserts! (var-get system-active) err-system-inactive)
    (asserts! (or (is-eq tx-sender (get admin institution-data))
                  (is-eq tx-sender (var-get contract-admin))) err-unauthorized)
    (asserts! (> (len class-code) u0) err-invalid-input)
    (asserts! (> (len class-name) u0) err-invalid-input)
    (asserts! (> max-capacity u0) err-invalid-capacity)
    (asserts! (get active semester-data) err-enrollment-closed)
    
    (map-set classes class-id {
      class-code: class-code,
      class-name: class-name,
      instructor: tx-sender,
      institution-id: institution-id,
      semester-id: semester-id,
      max-capacity: max-capacity,
      current-enrollment: u0,
      schedule: schedule,
      location: location,
      credits: credits,
      status: "open",
      created-block: current-block
    })
    
    ;; Update institution statistics
    (map-set institutions institution-id 
      (merge institution-data { 
        total-classes: (+ (get total-classes institution-data) u1) 
      })
    )
    
    ;; Update semester statistics
    (map-set semesters semester-id 
      (merge semester-data { 
        total-classes: (+ (get total-classes semester-data) u1) 
      })
    )
    
    ;; Initialize empty enrollment list
    (map-set class-enrollments class-id (list))
    
    ;; Update instructor's class list
    (let 
      (
        (current-classes (default-to (list) (map-get? instructor-classes tx-sender)))
        (updated-classes (unwrap! (as-max-len? (append current-classes class-id) u20) (ok class-id)))
      )
      (map-set instructor-classes tx-sender updated-classes)
    )
    
    (var-set class-counter class-id)
    (ok class-id)
  )
)

;; Enrollment Management Functions

(define-public (enroll-student 
    (class-id uint)
    (student-hash (string-ascii 64))
  )
  (let 
    (
      (enrollment-id (+ (var-get enrollment-counter) u1))
      (current-block stacks-block-height)
      (class-data (unwrap! (map-get? classes class-id) err-not-found))
      (institution-data (unwrap! (map-get? institutions (get institution-id class-data)) err-not-found))
      (current-enrollments (default-to (list) (map-get? class-enrollments class-id)))
      (student-classes (default-to (list) (map-get? student-enrollments student-hash)))
    )
    (asserts! (var-get system-active) err-system-inactive)
    (asserts! (or (is-eq tx-sender (get admin institution-data))
                  (is-eq tx-sender (get instructor class-data))
                  (is-eq tx-sender (var-get contract-admin))) err-unauthorized)
    (asserts! (is-eq (get status class-data) "open") err-enrollment-closed)
    (asserts! (< (get current-enrollment class-data) (get max-capacity class-data)) err-class-full)
    (asserts! (is-eq (len student-hash) u64) err-invalid-input)
    
    ;; Check if student is already enrolled
    (asserts! (is-none (index-of current-enrollments student-hash)) err-already-enrolled)
    
    ;; Create enrollment record
    (map-set enrollments enrollment-id {
      class-id: class-id,
      student-hash: student-hash,
      enrollment-date: current-block,
      enrollment-status: "active",
      grade: none,
      attendance-percentage: u0,
      enrollment-block: current-block
    })
    
    ;; Update class enrollment
    (let 
      (
        (updated-enrollments (unwrap! (as-max-len? (append current-enrollments student-hash) u200) (ok enrollment-id)))
      )
      (map-set class-enrollments class-id updated-enrollments)
    )
    
    ;; Update class statistics
    (map-set classes class-id 
      (merge class-data { 
        current-enrollment: (+ (get current-enrollment class-data) u1) 
      })
    )
    
    ;; Update student enrollments
    (let 
      (
        (updated-student-classes (unwrap! (as-max-len? (append student-classes class-id) u10) (ok enrollment-id)))
      )
      (map-set student-enrollments student-hash updated-student-classes)
    )
    
    ;; Update institution statistics
    (map-set institutions (get institution-id class-data)
      (merge institution-data { 
        total-students: (+ (get total-students institution-data) u1) 
      })
    )
    
    (var-set enrollment-counter enrollment-id)
    (ok enrollment-id)
  )
)

(define-public (update-class-status (class-id uint) (new-status (string-ascii 20)))
  (let 
    (
      (class-data (unwrap! (map-get? classes class-id) err-not-found))
      (institution-data (unwrap! (map-get? institutions (get institution-id class-data)) err-not-found))
    )
    (asserts! (or (is-eq tx-sender (get instructor class-data))
                  (is-eq tx-sender (get admin institution-data))
                  (is-eq tx-sender (var-get contract-admin))) err-unauthorized)
    (asserts! (or (is-eq new-status "open")
                  (is-eq new-status "closed")
                  (is-eq new-status "cancelled")
                  (is-eq new-status "completed")) err-invalid-input)
    
    (map-set classes class-id 
      (merge class-data { status: new-status })
    )
    (ok true)
  )
)

(define-public (assign-instructor (class-id uint) (new-instructor principal))
  (let 
    (
      (class-data (unwrap! (map-get? classes class-id) err-not-found))
      (institution-data (unwrap! (map-get? institutions (get institution-id class-data)) err-not-found))
    )
    (asserts! (or (is-eq tx-sender (get admin institution-data))
                  (is-eq tx-sender (var-get contract-admin))) err-unauthorized)
    
    (map-set classes class-id 
      (merge class-data { instructor: new-instructor })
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

(define-read-only (get-class (class-id uint))
  (map-get? classes class-id)
)

(define-read-only (get-enrollment (enrollment-id uint))
  (map-get? enrollments enrollment-id)
)

(define-read-only (get-institution (institution-id uint))
  (map-get? institutions institution-id)
)

(define-read-only (get-semester (semester-id uint))
  (map-get? semesters semester-id)
)

(define-read-only (get-class-enrollments (class-id uint))
  (map-get? class-enrollments class-id)
)

(define-read-only (get-student-classes (student-hash (string-ascii 64)))
  (map-get? student-enrollments student-hash)
)

(define-read-only (get-instructor-classes (instructor principal))
  (map-get? instructor-classes instructor)
)

(define-read-only (get-system-stats)
  {
    total-classes: (var-get class-counter),
    total-enrollments: (var-get enrollment-counter),
    total-institutions: (var-get institution-counter),
    total-semesters: (var-get semester-counter),
    system-active: (var-get system-active),
    contract-admin: (var-get contract-admin)
  }
)

(define-read-only (calculate-class-capacity-utilization (class-id uint))
  (match (map-get? classes class-id)
    class-data 
      (let 
        (
          (current-enrollment (get current-enrollment class-data))
          (max-capacity (get max-capacity class-data))
        )
        (if (> max-capacity u0)
          (* (/ current-enrollment max-capacity) u100)
          u0
        )
      )
    u0
  )
)
