;; Content Registry Contract
;; Manages video content, creator channels, subscriptions, and community moderation

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-invalid-input (err u104))
(define-constant err-not-subscribed (err u105))
(define-constant err-channel-suspended (err u106))
(define-constant err-content-reported (err u107))
(define-constant err-insufficient-funds (err u108))

;; Data Variables
(define-data-var video-nonce uint u0)
(define-data-var channel-nonce uint u0)
(define-data-var total-videos uint u0)
(define-data-var total-channels uint u0)
(define-data-var total-views uint u0)

;; Data Maps
(define-map videos
  { video-id: uint }
  {
    creator: principal,
    title: (string-ascii 200),
    description: (string-utf8 1000),
    storage-reference: (string-ascii 100),
    storage-type: (string-ascii 20),
    duration: uint,
    upload-date: uint,
    view-count: uint,
    is-public: bool,
    category: (string-ascii 50),
    tags: (list 10 (string-ascii 30)),
    subscription-required: bool,
    content-hash: (string-ascii 64)
  }
)

(define-map channels
  { channel-id: uint }
  {
    owner: principal,
    name: (string-ascii 100),
    description: (string-utf8 500),
    avatar-url: (string-ascii 200),
    subscriber-count: uint,
    video-count: uint,
    created-at: uint,
    verified: bool,
    suspended: bool,
    total-earnings: uint
  }
)

(define-map creator-channels
  { creator: principal }
  { channel-id: uint }
)

(define-map subscriptions
  { subscriber: principal, channel-id: uint }
  {
    subscribed-at: uint,
    expires-at: uint,
    tier: uint,
    active: bool,
    total-paid: uint
  }
)

(define-map channel-subscribers
  { channel-id: uint }
  { subscribers: (list 1000 principal) }
)

(define-map video-reports
  { video-id: uint }
  {
    report-count: uint,
    reporters: (list 100 principal),
    reasons: (list 100 (string-ascii 100)),
    status: (string-ascii 20)
  }
)

(define-map content-moderation-votes
  { video-id: uint, voter: principal }
  {
    vote: bool,
    timestamp: uint
  }
)

(define-map video-tips
  { video-id: uint }
  {
    total-tips: uint,
    tip-count: uint
  }
)

(define-map creator-earnings
  { creator: principal }
  {
    total-earned: uint,
    subscription-revenue: uint,
    tip-revenue: uint,
    withdrawn: uint
  }
)

;; Read-only functions
(define-read-only (get-video (video-id uint))
  (map-get? videos { video-id: video-id })
)

(define-read-only (get-channel (channel-id uint))
  (map-get? channels { channel-id: channel-id })
)

(define-read-only (get-creator-channel (creator principal))
  (map-get? creator-channels { creator: creator })
)

(define-read-only (get-subscription (subscriber principal) (channel-id uint))
  (map-get? subscriptions { subscriber: subscriber, channel-id: channel-id })
)

(define-read-only (is-subscribed (subscriber principal) (channel-id uint))
  (match (map-get? subscriptions { subscriber: subscriber, channel-id: channel-id })
    sub-data (and 
      (get active sub-data)
      (> (get expires-at sub-data) stacks-block-height)
    )
    false
  )
)

(define-read-only (get-video-reports (video-id uint))
  (map-get? video-reports { video-id: video-id })
)

(define-read-only (get-platform-stats)
  {
    total-videos: (var-get total-videos),
    total-channels: (var-get total-channels),
    total-views: (var-get total-views)
  }
)

(define-read-only (get-creator-earnings (creator principal))
  (default-to
    { total-earned: u0, subscription-revenue: u0, tip-revenue: u0, withdrawn: u0 }
    (map-get? creator-earnings { creator: creator })
  )
)

(define-read-only (can-view-video (viewer principal) (video-id uint))
  (match (map-get? videos { video-id: video-id })
    video-data
      (if (get is-public video-data)
        (ok true)
        (if (get subscription-required video-data)
          (match (map-get? creator-channels { creator: (get creator video-data) })
            channel-data (ok (is-subscribed viewer (get channel-id channel-data)))
            (ok false)
          )
          (ok (is-eq viewer (get creator video-data)))
        )
      )
    err-not-found
  )
)

;; Private functions
(define-private (add-subscriber-to-channel (channel-id uint) (subscriber principal))
  (let
    (
      (current-data (default-to { subscribers: (list) } (map-get? channel-subscribers { channel-id: channel-id })))
      (current-subs (get subscribers current-data))
    )
    (map-set channel-subscribers
      { channel-id: channel-id }
      { subscribers: (unwrap-panic (as-max-len? (append current-subs subscriber) u1000)) }
    )
  )
)

;; Public functions
(define-public (create-channel 
    (name (string-ascii 100))
    (description (string-utf8 500))
    (avatar-url (string-ascii 200))
  )
  (let
    (
      (channel-id (+ (var-get channel-nonce) u1))
    )
    (asserts! (is-none (map-get? creator-channels { creator: tx-sender })) err-already-exists)
    
    (map-set channels
      { channel-id: channel-id }
      {
        owner: tx-sender,
        name: name,
        description: description,
        avatar-url: avatar-url,
        subscriber-count: u0,
        video-count: u0,
        created-at: stacks-block-height,
        verified: false,
        suspended: false,
        total-earnings: u0
      }
    )
    
    (map-set creator-channels
      { creator: tx-sender }
      { channel-id: channel-id }
    )
    
    (var-set channel-nonce channel-id)
    (var-set total-channels (+ (var-get total-channels) u1))
    (ok channel-id)
  )
)

(define-public (register-video
    (title (string-ascii 200))
    (description (string-utf8 1000))
    (storage-reference (string-ascii 100))
    (storage-type (string-ascii 20))
    (duration uint)
    (is-public bool)
    (category (string-ascii 50))
    (tags (list 10 (string-ascii 30)))
    (subscription-required bool)
    (content-hash (string-ascii 64))
  )
  (let
    (
      (video-id (+ (var-get video-nonce) u1))
      (channel-data (unwrap! (map-get? creator-channels { creator: tx-sender }) err-unauthorized))
      (channel-id (get channel-id channel-data))
      (channel-info (unwrap! (map-get? channels { channel-id: channel-id }) err-not-found))
    )
    (asserts! (not (get suspended channel-info)) err-channel-suspended)
    (asserts! (> duration u0) err-invalid-input)
    
    (map-set videos
      { video-id: video-id }
      {
        creator: tx-sender,
        title: title,
        description: description,
        storage-reference: storage-reference,
        storage-type: storage-type,
        duration: duration,
        upload-date: stacks-block-height,
        view-count: u0,
        is-public: is-public,
        category: category,
        tags: tags,
        subscription-required: subscription-required,
        content-hash: content-hash
      }
    )
    
    (map-set channels
      { channel-id: channel-id }
      (merge channel-info { video-count: (+ (get video-count channel-info) u1) })
    )
    
    (var-set video-nonce video-id)
    (var-set total-videos (+ (var-get total-videos) u1))
    (ok video-id)
  )
)

(define-public (subscribe-to-channel (channel-id uint) (tier uint) (duration-blocks uint))
  (let
    (
      (channel-info (unwrap! (map-get? channels { channel-id: channel-id }) err-not-found))
      (expires-at (+ stacks-block-height duration-blocks))
    )
    (asserts! (not (get suspended channel-info)) err-channel-suspended)
    
    (map-set subscriptions
      { subscriber: tx-sender, channel-id: channel-id }
      {
        subscribed-at: stacks-block-height,
        expires-at: expires-at,
        tier: tier,
        active: true,
        total-paid: u0
      }
    )
    
    (add-subscriber-to-channel channel-id tx-sender)
    
    (map-set channels
      { channel-id: channel-id }
      (merge channel-info { subscriber-count: (+ (get subscriber-count channel-info) u1) })
    )
    
    (ok true)
  )
)

(define-public (increment-view-count (video-id uint))
  (let
    (
      (video-data (unwrap! (map-get? videos { video-id: video-id }) err-not-found))
    )
    (map-set videos
      { video-id: video-id }
      (merge video-data { view-count: (+ (get view-count video-data) u1) })
    )
    
    (var-set total-views (+ (var-get total-views) u1))
    (ok true)
  )
)

(define-public (report-content 
    (video-id uint) 
    (reason (string-ascii 100))
  )
  (let
    (
      (video-data (unwrap! (map-get? videos { video-id: video-id }) err-not-found))
      (report-data (default-to 
        { report-count: u0, reporters: (list), reasons: (list), status: "pending" }
        (map-get? video-reports { video-id: video-id })
      ))
      (current-count (get report-count report-data))
      (current-reporters (get reporters report-data))
      (current-reasons (get reasons report-data))
    )
    (map-set video-reports
      { video-id: video-id }
      {
        report-count: (+ current-count u1),
        reporters: (unwrap-panic (as-max-len? (append current-reporters tx-sender) u100)),
        reasons: (unwrap-panic (as-max-len? (append current-reasons reason) u100)),
        status: "under-review"
      }
    )
    (ok true)
  )
)

(define-public (vote-on-content (video-id uint) (keep-content bool))
  (let
    (
      (video-data (unwrap! (map-get? videos { video-id: video-id }) err-not-found))
    )
    (map-set content-moderation-votes
      { video-id: video-id, voter: tx-sender }
      {
        vote: keep-content,
        timestamp: stacks-block-height
      }
    )
    (ok true)
  )
)

(define-public (record-tip (video-id uint) (amount uint))
  (let
    (
      (video-data (unwrap! (map-get? videos { video-id: video-id }) err-not-found))
      (creator (get creator video-data))
      (tip-data (default-to { total-tips: u0, tip-count: u0 } (map-get? video-tips { video-id: video-id })))
      (earnings-data (get-creator-earnings creator))
    )
    (asserts! (> amount u0) err-invalid-input)
    
    (map-set video-tips
      { video-id: video-id }
      {
        total-tips: (+ (get total-tips tip-data) amount),
        tip-count: (+ (get tip-count tip-data) u1)
      }
    )
    
    (map-set creator-earnings
      { creator: creator }
      {
        total-earned: (+ (get total-earned earnings-data) amount),
        subscription-revenue: (get subscription-revenue earnings-data),
        tip-revenue: (+ (get tip-revenue earnings-data) amount),
        withdrawn: (get withdrawn earnings-data)
      }
    )
    (ok true)
  )
)

(define-public (suspend-channel (channel-id uint))
  (let
    (
      (channel-info (unwrap! (map-get? channels { channel-id: channel-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set channels
      { channel-id: channel-id }
      (merge channel-info { suspended: true })
    )
    (ok true)
  )
)

(define-public (verify-channel (channel-id uint))
  (let
    (
      (channel-info (unwrap! (map-get? channels { channel-id: channel-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set channels
      { channel-id: channel-id }
      (merge channel-info { verified: true })
    )
    (ok true)
  )
)

;; title: content-registry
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

