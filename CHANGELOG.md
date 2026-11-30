# Changelog

All notable changes to this project are documented here.
The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

A website chat on the desk, and requesters who are nobody yet. No migration.
Every addition is opt-in: with the configuration you have, nothing changes.

### Added

- **A `:chat` channel.** `Ticket::CHANNELS` is now `in_app chat email
  intercom api`: a website chat with a visitor who may be anonymous.
  `open!(via: :chat)`, `ask_support!(…, via: :chat)` and
  `post_requester_message!(…, via: :chat)` stamp it, `Ticket.opened_via(:chat)`
  finds it, and both locales name it (`support_desk.channels.chat`).
- **`Ticket#requester_channel`**: the channel the requester last wrote
  through (their latest message's `via` stamp, `:in_app` for a message with
  none, the channel the case opened through while they have written
  nothing).
- **Message provenance on every post.** `post_requester_message!` takes
  `metadata:` (merged into the message's; a `via:` or `external_id:` passed
  wins inside `"support_desk"`, `via: :in_app` included), `at:` (when it was
  written, for imported history; the clocks read it, the message is stamped
  `received_at`, and one older than the desk's last answer leaves the case
  awaiting the requester) and `author:` (somebody else writing on the
  requester's side, who stays the sender). `post_agent_message!` takes
  `at:`. `Ticket.open!` and `open_or_reply!` take `message_metadata:` and
  `message_at:` for the message they post, whoever posts it and whether the
  case is new or reused; `external_id:` is recorded, not enforced, so
  de-duplicating a retried send is the caller's; on the assistant's message a host's metadata is
  nested under `"host"`, as on `respond!`. A host that prepended a module to
  pass these can delete it.
- **Guests, as a contract.** A class other than `config.requester_class`
  that declares `has_support_tickets` (and `acts_as_messager`) is a
  requester like any other; the README's "Website chat and guests" says what
  it must be and what it does not have to have (a name, an `email`, a
  locale), and the suite runs every path against a dummy `Visitor` with
  none of them.
- **`has_support_tickets dependent:`**: `:restrict_with_error` (the default,
  as before), `:restrict_with_exception`, or `:destroy`, which erases a
  requester's cases with them: timeline, assignments, proposals and the
  conversation behind each. Anything else is a `ConfigurationError` at boot.
  `support_desk_requester_options` gains the `:dependent` key.
- **A guest who signs up.** `ticket.change_requester!(to:, by:)` and
  `requester.transfer_support_tickets_to!(other, by: :system)` give a case,
  or all of somebody's cases in one transaction, to another requester: the
  conversation seat is reseated (chats' `Participant#reseat!`), what the old
  requester wrote becomes the new one's, and one `requester_changed` event
  row (internal, not in the requester's export) records who it was. A new
  `:requester_changed` event (`ticket, from:, to:, by:`) and an event kind of
  the same name, labelled in both console locales.
- **One rule per case.** `closed_tickets` and `mirror_replies_by_email` also
  take a callable given the ticket and returning one of their modes, from
  the initializer or from `config.desk_settings`. `Ticket#reopens_on_reply?`
  and `Ticket#mirror_replies_by_email` are the answers for one case
  (`DeskConfiguration#closed_tickets_for(ticket)` and
  `#mirror_replies_by_email_for(ticket)` underneath); the gem reads the
  first everywhere it read `desk_config.closed_tickets`.
  `Ticket#mirror_replies_by_email` is `:never` whenever
  `Ticket#requester_email` is blank, so a mirror that asks it never mails a
  requester with no address. A callable that answers anything else raises
  `ConfigurationError` where it is asked.
- **`SupportDesk::Events.replay(owner:)`** reads one owner's desks only
  (`owner: nil`: the ownerless ones), filtered in the query. Without it,
  every row, as before.

### Changed

- `desk_config.closed_tickets` and `desk_config.mirror_replies_by_email`
  return the setting as written, which is the callable for a host that set
  one. Code that compares them to a symbol keeps working until it does; then
  it should ask the ticket.
- The comment on `Ticket#channels` no longer says the email channel "adds to
  this list in 0.2": the method returns the channel the case was opened
  through, and says so.

## [0.7.0] - 2026-11-03

### Added

- **Per-message disclosure.** `respond!`, `reply!` (by the assistant),
  `Ticket.open!`, `Ticket.open_or_reply!` and
  `open_support_conversation_with!` take `disclosure:` (one of
  `AssistantConfiguration::DISCLOSURE_MODES`). The notice, the signature and
  the message's `metadata["support_desk"]` (`disclosure`, `signed`,
  `display_name`) follow that mode for that message, so a host that records
  the disclosure it decided has exactly that rendered. Without it, the
  assistant's configured mode, as before. An unknown mode, or `disclosure:`
  on a person's reply, raises `ArgumentError` before anything is written.
  `Assistant#disclosure_as(mode)` returns the `Assistant::Disclosure` used.

## [0.6.0] - 2026-10-25

A desk per customer, a record you can replay, and two kinds of provenance.
Two additive migrations (`rails g support_desk:upgrade`); without an owner,
nothing about an existing install changes.

**Turning owners on is staged**: migrate, deploy 0.6 to every process and
retire every 0.5 one, and only then set `SupportDesk::Current.owner`. A 0.5
process looks desks and assistants up by key alone and, once owned rows
exist, can pick another owner's. See "Upgrading to 0.6" in the README.

### Added

- **Owners.** Desks and assistants gain an optional polymorphic `owner`
  (migration `add_owners_to_support_desk`): keys are unique per owner, and
  the old unique key stays, as a partial index, for rows with no owner.
  `SupportDesk::Current.owner` says whose desks a request or job means;
  `SupportDesk.desk`, `SupportDesk.assistant`, `Ticket.for_desk`, the SLA
  scopes (`overdue`, `at_risk`, `past_sla`), `find_topic` and the console's
  default desk list read that owner's rows. Both readers take `owner:` to
  name one explicitly. A desk's assistant is its owner's assistant, whatever
  `Current.owner` says, so another owner's assistant is a `NotAnAssistant`.
  Owned records are cached per request or job (in `Current`); ownerless ones
  stay memoised per process, as before.
- **Settings from rows.** `config.desk_settings = ->(desk) { … }` and
  `config.assistant_settings = ->(assistant) { … }` return a Hash overlaid on
  the initializer, through the same validating setters (`topics:` takes a
  block). `Desk#config` and `Assistant#config` are the overlaid settings.
- **Durable replay** (PostgreSQL 13+, migration `add_replay_to_support_desk`).
  Read uncached: under the query cache every request and job runs with, a
  repeated snapshot query would freeze the horizon.
  `support_desk_events` and `support_desk_message_registrations` gain
  `xact_id` (the writing transaction, `pg_current_xact_id()`, stored as
  bigint so `schema.rb` can dump it) and `position` (one sequence for both
  tables). `SupportDesk::Events.replay(horizon:, resume: nil, batch_size: 500)`
  yields every row below the oldest running transaction in `(xact_id,
  position)` order and returns the next horizon once the range is drained; a
  cursor yielded with each row resumes a range that raised. See "Replaying
  what was written down" in the README for the schedule a position
  checkpoint loses.
- **`assistant_turn` and `draft_proposed` event rows.** Both signals are now
  written down in the transaction that produced them (new `Event::KINDS`,
  internal, and `Event::SIGNAL_KINDS`, kept out of the timeline by the new
  `Event.history` scope). `redispatch_assistant_turns!` re-emits without
  writing another row.
- **Conditional human replies.** `reply!(…, turn:)` and `note!(…, turn:)` by
  a person raise `StaleTurn` and write nothing when the case moved on since
  the turn was read. Without `turn:` they are unchanged.
- **Message provenance.** `post_requester_message!(body, files:, via:,
  external_id:)` is public and stamps `metadata["support_desk"]` with `via`
  (never for `:in_app`) and `external_id`; `open!(via:)` stamps the opening
  message.

### Changed

- **Everything a requester sees is the current owner's.** The engine's list,
  case lookup (by reference and id) and limit wall, `conversations_of` /
  `requester_conversation` (and so chats' lookup through
  `SupportDesk::ConversationAccess`), `awaiting_support_reply?`,
  `unread_support_count`, the inbox door and `open_support_ticket_about` read
  `support_tickets.on_current_desks` (new scopes `Ticket.owned_by(owner)` and
  `Ticket.on_current_desks`). The brief's and context card's open-case counts
  are the case owner's.
- **The launcher badge streams per owner** (`SupportDesk::Launcher.stream`,
  `[requester, :support_desk, owner]` when there is one) and the broadcast job
  counts under the case's owner.
- The console's queue badge is cached per desk ROW, not per key.
- The generated turn job resolves the case's own assistant
  (`ticket.assistant`, its desk owner's) and acts only if her key is the one
  queued. A worker has no `Current.owner`; a lookup by key named the ownerless
  assistant. Regenerate, or make the same two-line change in yours.
- A note with a `turn:` locks the conversation and folds in unregistered
  requester messages before comparing it, as a reply does.
- `release_silent_assistants!` and `redispatch_assistant_turns!` iterate
  assistant and desk rows rather than configured keys, so one run covers
  every owner.
- The requester views' desk name, promise and inbox door read the current
  owner's desk (`support_desk_config`), still without creating it.

## [0.5.0] - 2026-10-19

Intended as **0.5.0**: "Need help?" in the corner. **Requires chats >= 0.7.1**
(its tray and its `:unread_changed` event). No migration; nothing changes
until you render the launcher.

### Added

- **The launcher.** `support_launcher` puts a "Need help?" tab in the
  bottom-right corner: in chats' messaging dock's tray, beside its bar
  (`chats_dock { support_launcher }`), or in a corner of its own when there is
  no dock. Its panel is this engine's own screens in a frame — their open
  cases, a new case (the wizard, with the promise under the form), a case's
  thread — so nobody leaves the page they are on. chats draws and runs the
  chrome (one menu open at a time, the windows giving it room, Escape,
  memory, the phone's round button and full-screen sheet); this engine ships
  no JavaScript for it. `show_for: :everyone` shows it to visitors who are
  signed out too, whose panel says how to reach the desk (sign in through
  `/support`, the desk's `config.email`, the host's `help_url:`).
- **The panel is the pages.** A request from the panel's frame
  (`Turbo-Frame: support_desk_panel`, `SupportDesk::Launcher.panel_request?`)
  is answered with the screen's panel template (`support_desk/panel/home`,
  `new`, `case`, and the limit wall) inside `layouts/support_desk/panel`;
  every other request renders exactly as before. In the panel a new case
  opens in the panel, and so does any case, whatever `thread_page` says. A
  case there is chats' compact thread body (`window: true`), which reads
  itself once the panel is open (the server never reads a panel render: a
  frame loading behind a closed panel must not put the badge out). The limit
  wall has its own panel screen (`support_desk/panel/rate_limited`, the
  page's content from `tickets/_limit_wall`).
- **A live badge.** `unread_support_count` on the requester's
  `[requester, :support_desk]` stream, replaced wherever chats says an unread
  count in a case may have moved (`Chats.on(:unread_changed)`), the case's own
  notices included, and asked again from `GET /support/tickets/badge` when the
  stream missed one. The Messages badge never counts it. One small job per
  message in a case, counting as it renders, whether or not the host renders
  a launcher: a job cannot tell whether anybody listens, and a switch would
  let a launcher's badge silently never move.
- `support_panel?`, `support_desk_top_frame` (the frame a link that leaves a
  step targets: `"_top"` on a page, the panel in the panel), and
  `support_desk_slot` with two slots, `panel_top` and `panel_footer`.
- `support_desk.launcher.*` in en and es; `rails g support_desk:views` ejects
  the launcher and its panel's screens too (`--views launcher`).

### Changed

- The requester partials that targeted `_top` (`_pick_topic`, `_pick_thing`,
  `_write`, `_wizard_header`) use `support_desk_top_frame`, and
  `support_thread_path` leads to the ticket page in the panel. **If you
  ejected them and use the launcher**, make the same change in your copies,
  or their links leave the panel for the page.
- The dummy app loads Turbo and Stimulus for real (its importmap pinned
  neither, so the browser tests ran on plain HTML), and two tests that leaned
  on that were corrected: the console's refused send is rendered in place by
  Turbo, and the thread page under chats 0.6's two panes shows the inbox's
  badged desk row beside the thread.

## [0.4.0] - 2026-10-18

### Added

- **Support apart from the inbox.** `config.thread_page = :support` reads a
  case on the engine's own page, `/support/tickets/T-AB12CD`, which renders
  chats' thread template (same bubbles, composer and realtime) with its way
  back leading to the support list. `support_thread_path`, the list rows and
  the redirect after opening a case follow the setting. The default,
  `:chats`, is unchanged. A third Hotwire Native rule pushes the ticket page
  under `:support`.
- **A requester's own case always opens through chats.** chats finds every
  thread and composer request through `viewer.chats`, which applies the
  host's `inbox_scope`; a host keeping support out of its inbox would 404 its
  requesters inside their own cases. The engine adds the viewer's own cases
  to chats' `conversation_lookup_scopes` (`SupportDesk::ConversationAccess`,
  `SupportDesk::Ticket.conversations_of`): by participation and blocks,
  without the listing scope, each a direct conversation whose subject is that
  very case. Nothing else the scope hides becomes reachable.
- **`acknowledgement`**, a desk setting: the system line posted right under a
  requester's first message, in the same transaction, and read for them as
  it is posted (a receipt for their own words is never news). Same values and
  interpolations as `opening_line`; nil by default, and the gem ships
  `support_desk.thread.acknowledgement` to opt into.
- An I18n key given as a line reads its `<key>_with_promise` variant when the
  desk promises a time and the variant exists (the assistant lines already
  did): the shipped acknowledgement is "Thanks, we got it." on a desk with
  `reply_within = nil`, and adds the promise otherwise.
- `SupportDesk.humanize_promise` and `DeskConfiguration#reply_promise`: the
  promise in the unit the desk wrote it in, from the new
  `support_desk.durations.*` keys.
- `support_desk.thread.closed_notice` can interpolate `%{reply_within}`,
  `%{desk}` and `%{label}`.

### Changed

- The answer promise (`support_reply_promise`, the wizard's line, and
  `%{reply_within}` in every line) is now said in the unit `reply_within`
  was configured in: `24.hours` reads "24 hours" where it read "1 day", and
  `8.hours` reads "8 hours" where it read "about 8 hours". A duration of more
  than one unit, or a fractional one, reads as before. Waits in the console
  are unchanged.

### Fixed

- `SupportDesk::ConversationAccess` adds a requester's own cases as a lookup
  scope (`conversation_lookup_scopes`, chats 0.5.1) instead of rescuing chats'
  404: no exception is inspected, and a host's own `find_conversation` that
  refuses a case is final. It only ever adds a scope beside the host's: a host
  that returns no scopes for a viewer (a suspended account) opens nothing for
  them, their cases included.
- The ticket page resolves its conversation through chats' own
  `find_conversation` (a chats controller bound to the request), so whatever
  refuses a case at the chats URL refuses it on the ticket page too.
- The access fallback and the ticket page require the case and its
  conversation to point at each other (a direct conversation whose subject is
  that case): a ticket mislinked to a group or to another conversation opens
  nothing.
- The ticket page resolves its conversation through chats' participation and
  block rules: owning the case is no longer enough once the seat is gone.
- The support list's "showing the N most recent" line under a long closed
  section (`support_desk.tickets.closed_capped`) had no copy in English or
  Spanish, so a requester with more than 20 closed cases read "translation
  missing".

### Compatibility

- Requires chats >= 0.5.1; take both from GitHub by tag until they are on
  rubygems. (The old `~> 0.3, >= 0.3.2` already admitted 0.4 and 0.5: `~> 0.3`
  is `>= 0.3, < 1.0`.) 0.5.1 brings the lookup seam the access to a
  requester's own case is built on. The whole suite runs on chats 0.5.1, the
  reviewed package in `vendor/cache` built from tag v0.5.1 (6159ea1). The
  chats 0.4.2 CI leg is gone: the constraint no longer admits it. Every CI job
  asserts the chats it resolved (`CHATS_VERSION_UNDER_TEST`), so a later chats
  release never silently becomes what CI tests. The dummy app's chats
  migration is chats' current install template.

## [0.3.2] - Unreleased

### Fixed

- Persist message-registration receipts atomically with clocks and turn revisions.
  A new message with an earlier timestamp or smaller UUID is no longer dropped
  as a replay. It invalidates the turn and triggers requester notifications and
  handoff detection once, without rewinding clocks. This also fixes human-only
  desks; no assistant configuration is needed to encounter the old defect.
- Recovery discovers unregistered replies on closed cases and honors the desk's
  reopen/locked policy. Repair also runs when the assistant is disabled; only
  actual assistant dispatch requires one to be configured.
- Public assistant assignment, release and reply refuse `turn: :current`.
  Internal outreach and seat-taking use private paths and actual tokens.
- Default Chats signatures render assistant messages using per-message
  disclosure snapshots, including old 0.3.0 messages with provenance but no
  assistant-row snapshot. Rename, mode change and flag-off do not erase old
  disclosure. Human replies and approved drafts keep human signatures, and host
  signature overrides remain authoritative. Transcript names are snapshotted
  for new messages; older ones use their stored display name.
- Correct the README signature override to preserve the human fallback.

### Upgrade

Run `rails generate support_desk:upgrade` and migrate **with support writes paused
and all old web/jobs drained**. The new receipt table follows the existing ticket
and message ID types and seeds historical messages up to the old role clocks.
Old clocks cannot reveal lost callbacks behind that baseline: review suspect
historical cases before resuming. Only 0.3.2 processes may write after cutover.
See README for recovery, rollback limitations and the unchanged SQLite caveat.
No gem publication or deployment is performed by this change.

## [0.3.1] - 2026-09-19

**Hardening the assistant, after an adversarial review of 0.3.0.** Nine
defects, every one of them in the concurrency, recovery and kill-switch
guarantees the release advertised rather than in what a green suite
covered. Nothing here changes what an assistant may do; it changes what
can happen to a case while she is doing it. `assign!` and `release!` take
a `turn:` when `by:` is an assistant — the one API change — and a host
with no assistant is untouched.

### Fixed

- **A customer's next question can no longer be answered around (R1).**
  Reconciliation is a `SELECT`, and a requester never takes the case's row
  lock, so a question could commit between the answer reading the case and
  the answer writing to it: she replied to the previous one, and a human
  approved a proposal from a page that predated the new one — `seen_turn`
  was not evidence that the reviewer had seen the last committed message.
  Every speaking path now takes the ticket's row lock and then the
  conversation row chats updates inside every message insert, before
  reconciling. The lock order is ticket → conversation everywhere, and it
  is written down. **The guarantee is a row lock, so it holds on PostgreSQL
  and MySQL and not on SQLite**, which has no row locks and whose WAL
  snapshot reads straight through an open write transaction: a desk with an
  assistant belongs on PostgreSQL or MySQL, and `doctor` now warns when it
  is not.
- **A seat is decided under the lock (R2).** `assign!` asked whether
  anybody held the case, and whether she could hold it, *before* the
  transition acquired the row. No threads were needed to break it: load an
  unassigned case into one instance, give it to a person through another,
  and the first instance took the seat from them. A topic cap or a pause
  committed while a take waited for the lock was read too late in the same
  way.
- **A lost registration is repairable (R3).** A requester message that
  committed while the process that should have registered it died left a
  turn nothing could ever consume: reconciliation happened inside the
  candidate answer's savepoint, the bumped revision made that very answer
  stale, and the `StaleTurn` rolled the repair back with it — for ever,
  while the clocks said `awaiting_requester` so no idle query could see the
  case. The fold is now its own committed step, and
  `redispatch_assistant_turns!` looks for unregistered messages before it
  looks at clocks.
- **Messages that share an instant no longer deadlock the turn (R4).** The
  unseen-message test was "its id is not the one the clock was set from",
  so every other message on that timestamp read as new: reconciliation
  folded an already-registered one in again, bumped the revision, and made
  the answer that discovered it stale. The retry did the same thing. "Seen"
  is now the pair `(created_at, id)` compared in chats' own transcript
  order, by the same rule in Ruby and in SQL.
- **The silent sweep rechecks before it escalates (R5).** Its predicates
  were true when it SELECTED its candidates. A person who answered, took
  the case or reset the clock in between lost anyway: the case was marked
  human-required, its priority went up, and the customer was told a person
  was coming — on a case that already had one.
- **Stranded seats come back (R6).** `deactivate!` promised the sweep would
  release her cases; the sweep only ever visited configured assistants with
  a `responds_within`, and only cases already overdue. An assistant with no
  promise kept her seat for ever, and one removed by the documented kill
  switch — which takes her configuration away — was not visited at all,
  while the doctor's assistant checks returned early on exactly that state.
  `SupportDesk.reclaim_assistant_seats!` (and `rake
  support_desk:reclaim_assistant_seats`) reads the seats that exist.
- **Running out of turns tells the host (R7).** The budget branch wrote the
  `escalated` event, released her seat and posted the public hand-off line,
  but only the outer `escalate!` published `:ticket_escalated` — so a
  host's "a person is needed here" notifier never heard about a
  conversation that ran out of turns. One private method now publishes it
  for every hand-off.
- **Disclosure on old messages stops moving (R8).** The requester-facing
  signature resolved live configuration, so taking her out of the
  initializer rewrote "— Rose · asistente virtual" into "— Rose" on
  messages nobody had touched. Her name and mode are snapshotted onto her
  own row and read back from it when nothing declares her any more. A
  rename still renames history, deliberately; the README shows the
  `Chats.config.message_signature` lambda for hosts that want each bubble
  frozen.
- **The kill switch is read after the wait (R9).** Eligibility was checked
  before the case's row lock, and the policy then read `active?` off that
  same stale copy, so an already-seated assistant whose job queued behind a
  busy case could still speak after `deactivate!` had committed. Every verb
  resolves her under the lock now, from the row. The ordinary in-flight
  window — a switch that commits after that read — is documented rather
  than claimed away.

### Changed

- `Ticket#assign!` and `Ticket#release!` take `turn:`. It is REQUIRED when
  `by:` is an assistant (`ArgumentError` when omitted, `StaleTurn` when
  stale) and ignored for a person, whose calls are unchanged.
- `SupportDesk.release_silent_assistants!` runs
  `reclaim_assistant_seats!` first, and its count includes what that
  reclaimed.
- The doctor's assistant invariants run whenever an assistant ROW exists,
  not only while one is configured.
- `Ticket.with_unregistered_requester_messages` — the scope behind the
  repair half of redispatch.

## [0.3.0] - 2026-09-19

**A machine can answer, and a person still owns every word it sends.** An
assistant is an agent with a policy: she has a seat, a name, a turn budget
and a level that says what she may produce here — and at the default level
that is a proposal a human reads and sends. Nothing in this release turns
itself on. Without `config.assistant` the gem behaves exactly as 0.2 did.

### Added

- `config.assistant :rose do |rose| … end` — one block per assistant, with `name`, `avatar`, `autonomy`, `disclosure`, `max_turns`, `responds_within`, `may_open_conversations`, the three system lines (`hand_off_line`, `human_requested_line`, `disclosure_line`) and the two hooks (`hand_off_when`, `cap`). `config.assistants`, `config.assistant?(key)`, `config.default_assistant`, and `desk.assistant = :rose` (an explicit `nil` disables one desk rather than inheriting).
- **`disclosure` is required and has no default.** Four modes — `:signature_and_notice`, `:signature`, `:notice`, `:none` — and boot fails until one is chosen. Whether a customer is told they are talking to a machine is a legal decision in a jurisdiction the gem knows nothing about.
- `SupportDesk::AssistantPolicy` — what she may do on ONE case, right now, and why. `LEVELS` (`off observe draft reply resolve`), `VERBS_BY_LEVEL`, `level` / `because` / `ceilings` / `floors`, `may?` / `may_observe?` / `may_draft?` / `may_reply?` / `may_hold?` / `may_close?`, `allowed_verbs` / `forbidden_verbs` / `to_h`. Ceilings lower what she may ever produce (her autonomy, the topic's cap, the host's `cap` block, the case's cap, a pause); floors lower it because of the case's state. `because` names the one rule that decided it.
- `topic :payments, assistant: :draft` — a topic cap, and it only ever tightens: `Topic#assistant_cap` is the minimum over the node and every ancestor.
- `SupportDesk::Assistant` — the record a message can be authored by, an assignment can point at and an audit log can name. `SupportDesk.assistant(key = nil)`, `SupportDesk.reset_assistants!`, `SupportDesk.ai_actor?(record)`; `deactivate!(by:)` / `activate!(by:)` is the cross-process kill switch, read fresh from the row before every write.
- `Ticket#respond!(body, by:, turn:, …)` — the one verb a harness needs. Policy decides whether it is sent, proposed as a draft, or withheld with the reason on the record; the answer is a `SupportDesk::Outcome` (`sent?` / `drafted?` / `withheld?` / `escalated?` / `turn`).
- `Ticket#draft!`, `Ticket#escalate!(reason:, summary:)`, `Ticket#request_human!(by: requester)`, `Ticket#pause_assistant!` / `#resume_assistant!`.
- **The turn.** `assistant_revision` is an integer bumped by every registered message and every transition; `ticket.assistant_turn` spells it, and EVERY assistant action requires it and consumes it. A late, retried or redelivered action raises `SupportDesk::StaleTurn` and writes nothing — which is why this gem has no idempotency keys, claim rows or leases.
- `SupportDesk::Draft` — a reply she proposes and a person sends. `send!(by:, seen_turn:, body:)` posts it as the HUMAN's message (they read it, they own it, the requester sees their signature) and keeps the original; `reject!(by:, reason:)` records why, which is the number that tells you whether she is ready for a higher level. `stale?`, `edited?`, `final_body`, `confidence_percent`, and the `reviewed` / `verbatim` / `edited` scopes.
- `SupportDesk::Transcript` — the conversation as ordered turns (`role`, `name`, `body`, `at`, `attachments`, `assisted`), with four roles rather than the clocks' three. `to_a` / `to_h` / `to_text` / `last(n)` / `since(message)` / `size`, and `ticket.transcript(limit:)`.
- `SupportDesk::Brief` — everything a machine needs to answer one case, as versioned data. `ticket.brief(include_internal: false, transcript_limit: 50)`, `to_h` / `to_text` / `policy`. Facts only: `may` / `may_not` are the authorization, and there is not one imperative sentence in it.
- `Requester#support_context` — key/value pairs about the PERSON, the way `Supportable#support_context` is pairs about the thing they are asking about. Empty by default; rendered by `ContextCard#requester_pairs` and included in the brief.
- Readers and scopes for the new state: `Ticket#assistant`, `#assistant_policy`, `#assistant_turn`, `#assistant_in_play?`, `#held_by_assistant?`, `#human_required?`, `#assistant_paused?`, `#assistant_turns_left`, `#assistant_message?(message)`, `#drafts` / `#pending_draft`; and `held_by_assistants`, `held_by_humans`, `needs_human`, `assistant_paused`, `assistant_capped`, `resolved_by_assistant`, `with_pending_draft`, `assistant_idle_since(time)`. `Desk#assistant` / `#assistant?` name the one that works a desk.
- Console: `send_draft`, `reject_draft`, `pause_assistant`, `resume_assistant`, the proposal card (Enviar / Editar / Descartar) with the confidence pill, the sources and a staleness warning, the helpers `support_pending_draft` and `support_assistant`, `"no_pending_draft"` as an `unavailable_reason`, and the `needs_human` queue tab (`Queue#needs_human`, `#visible_tabs`).
- Requester engine: `POST /tickets/:id/request_human`, the `support_desk/tickets/_human_door` partial and the `support_human_door(ticket)` helper. The door is offered whenever an assistant is or has been in play on the case — history counts, so it can never vanish because somebody edited an initializer after she answered.
- Events: `assistant_turn` (the only one a harness subscribes to; it carries the turn), `draft_proposed`, `draft_sent`, `draft_rejected`, `assistant_withheld`, `ticket_escalated`, `human_requested`, `assistant_paused`, `assistant_resumed`. The matching `Event::KINDS` are new too; the five internal ones join `note` and `drop_in` in `Event::INTERNAL_KINDS`, which is what `Event.requester_visible` excludes, and `Event#summary` reads the paragraph an escalation left.
- Spanish and English copy for all of it — the system lines, the console's proposal card and flashes, the queue's new tab and the requester's door — with the suite asserting both files carry the same keys.
- Errors: `SupportDesk::NotAnAssistant`, `SupportDesk::AssistantNotAllowed` (carrying the `policy` and the `verb`), `SupportDesk::StaleTurn`.
- `rake support_desk:release_silent_assistants` (every minute) and `rake support_desk:redispatch_assistant_turns` (every five) — the net under a dead harness and the at-least-once retry of a dropped turn. `rake support_desk:assistant_status` reads and writes nothing.
- Doctor: `assistants (config)`, `assistant turn subscriber`, `assistant authorship`, `assistant silence`, `assistant seats`, `assistant idle turns`, `drafts`, `ai agents without policy`.
- `SupportDesk::TestHelpers`: `support_assistant`, `respond_as`, `draft_as`, `assert_pending_draft` / `refute_pending_draft`, `assert_needs_human` / `refute_needs_human`, `assert_held_by_assistant`, `refute_assistant_spoke`, `assert_assistant_policy`, `with_assistant_config`, `with_topic_assistant_cap`.
- Generators: `rails g support_desk:assistant Rose --disclosure MODE [--desk KEY] [--autonomy LEVEL]` writes the turn job, the service and a job test, and PRINTS the initializer stanza, the subscription and the two scheduler lines. It never edits an initializer, never overwrites a file and copies no locales. `install` and `upgrade` both copy the additive assistants migration.

### Changed — regardless of configuration

These land whether or not you declare an assistant:

- **A host model declared `acts_as_support_agent kind: :ai` is now refused for every support write, by it or to it** (`NotAnAssistant`). It used to be treated as a human. `kind:` is validated at declaration (`:human` or `:ai`), and `SupportDesk.doctor` warns about such classes. Only the desk's own `SupportDesk::Assistant` has machine authority.
- **Console picker values are `SupportDesk.actor_key(agent)`**, not bare ids — an assistant and a user can share an integer id. A bare id is still accepted for one release, and only when exactly one pool member matches it.
- `Queue::TABS` gains `:needs_human`. It is hidden unless the desk has an assistant or the count is non-zero, so no existing queue grows a tab it has no use for.
- Every registration and every transition writes `assistant_revision`. Additive; a 0.2 process reading those rows is unaffected.
- The schema adds `support_desk_assistants` and `support_desk_drafts`, and nine columns on `support_desk_tickets` — two defaulted integers (`assistant_revision`, `assistant_turns_count`), the rest nullable.

### Changed — only when an assistant is configured

- `Desk#agents` is now an **Array** (humans plus her), and `Desk#humans` is the human-only pool. Page people with `ticket.agents_to_notify` or `desk.humans`: notifying a machine is notifying nobody.
- `announce_assignments` never announces her — "Rose is taking care of your request" is not a thing to say.
- **A human reply on a case she holds takes it over under every `reply_policy`**, and supersedes the pending proposal. `:assignee_only` exists so two people don't answer at once, and she is not one.
- `close!` expires pending proposals; reopening a case she closed leaves it unassigned and caps her at `:draft` for the rest of its life.
- `Ticket#reply!` and `post_agent_message!` accept `metadata:` (provenance) and `turn:`.

### Upgrading from 0.2

Additive and rolling-safe — unlike the 0.2 cutover, no drain is needed.

1. `bundle update support_desk` (0.3.0).
2. `rails generate support_desk:upgrade` then `rails db:migrate`. The migration only adds tables and nullable columns.
3. **Deploy every process to 0.3.0 before adding `config.assistant`.** A 0.2 worker cannot honour a turn it does not know about.
4. `rails g support_desk:assistant Rose --disclosure …`, paste the printed stanza, wire the job to `:assistant_turn`, schedule the two rake tasks, and subscribe your notifiers to `draft_proposed`, `ticket_escalated` and `human_requested`.
5. Render `support_desk/tickets/_human_door` in your thread.
6. `SupportDesk.doctor` green.
7. **Start at `:draft`.** Every word goes through a person until the acceptance rate on reviewed proposals says otherwise, and keep topic caps on money and identity when you raise it.

Rolling back: `rose.deactivate!` is the kill switch and needs no deploy. A
code rollback to 0.2 keeps the schema — the columns are nullable and the two
tables are ignored — but loses the provenance rendering of her messages, so
do it only if 0.3 itself is broken.

## [0.2.0] - 2026-09-17

**The desk can write first.** Until now a case could only start with somebody
asking; now it can start with you, through the same seam and the same
algorithm.

### Added

- `agent.open_support_conversation_with!(requester, message, about:, topic:, files:, via:, desk:)` — write first, as the desk: the message is the desk's, signed by the agent, and it lands in the requester's inbox as the desk. The only agent-side verb in the gem, because it is the only action with no ticket yet.
- `SupportDesk::Ticket.open!(…, by: an_agent)` — the seam under it. `by:` defaults to the requester; an agent there is the desk writing first. A Symbol (`by: :system`) is refused with `NotAnAgent`: automation is deferred (docs 12, Q17).
- `opened_by` on every case — a polymorphic record, exactly like `closed_by` — with `opened_by_requester?` / `opened_by_support?` and the `opened_by_requester` / `opened_by_support` scopes, which partition the table.
- `config.opening_line` and `config.opening_line_from_support`: the system line a thread opens with, posted inside the opening transaction. A String (with `%{label}`, `%{desk}`, `%{reply_within}`), an I18n key, a block, or nil. The first defaults to nil; the second to the gem's own copy, because a message from a desk somebody never wrote to has to explain itself.
- `config.find_requester`: how a console turns something an agent typed into the person they meant. Without it the console accepts only a GlobalID from one of your own pages.
- `has_support_tickets if:` — who may ask, and who may be written to — with `support_requester?` and `support_desk` on the requester model.
- Console: `new` (the form) and `open_conversation` (the send) as collection actions, with the "Write to someone" door in the mounted console and the generated one. `SupportDesk::Console::COLLECTION_VERBS` is the table the router reads.
- Generators: `rails g support_desk:upgrade` copies the additive `opened_by` migration (the same file a fresh install runs), and `rake support_desk:backfill_opened_by` runs its catch-up after draining old processes and before admitting 0.2 traffic.
- `SupportDesk::NotARequester`, and `SupportDesk.humanize_duration` (moved off `Wizard`, which keeps a delegation).

### Changed

Behaviour changes, not refactors. Read them before upgrading:

- **System messages are never folded into the clocks.** They never reached the clocks through chats anyway; now a hand-written `register!` ignores them too, and so does a message from somebody who is neither the requester nor the desk. Neither moves `awaiting`, an SLA clock or the last-registered marker.
- **`first_agent_reply_at` is only set when a requester message came first.** An agent writing into a case with nothing in it is not answering anything, and an out-of-order replay whose requester clock is later is not evidence either.
- **`:agent_replied` is not emitted for the desk's own opening message** on a case the desk opened. An agent's first message into an old empty case the REQUESTER opened is still a reply, and still emits.
- **The asking limits count only requester-opened cases.** `open_rate_limit` and `max_open_tickets` limit asking, not being asked, so cases you opened no longer spend somebody's allowance.
- **Requester eligibility is checked at every message write.** `chat_locked?` is now "the requester can't be written to, or the case is closed on a desk that locks closed cases", re-read from the database rather than taken from a cached association. The thread, the queue row, the notes and the close are all unchanged; only new messages stop, and `actions_for` stops offering `:reply`.
- **`reply!` registers its message inside its own lock**, in a savepoint that owns the whole operation — so a caller who rescues its failure and commits their own transaction commits none of ours. `open!` does the same for opening and for the reply a reused case turns into.
- **The opening line is the gem's, and it is posted inside the opening transaction**, pinned one database tick above the message it introduces. Hosts that posted their own line after commit can delete that code.
- **`Console::ERROR_KEYS` is gone**, replaced by the error's own name (`NotTheAssignee` → `not_the_assignee`) with a generic fallback. Every key the table listed is a name it derives to, so a host that overrode one keeps its wording.
- `Console::TRANSITIONS` and `ConsoleRoutes::MEMBER_VERBS` are aliases of `Console::MEMBER_VERBS` for one release.
- `Chats::Error` is rescued into a console flash; `Chats::ConfigurationError` is deliberately not.

### Fixed

- Stale revoked/deleted agents are refused using an uncached eligibility read, shared by opening and ordinary ticket transitions.
- Malformed attachment inputs return the compose form with 422; signed blob failures do not discard the draft. Invalid explicit desks cannot silently change the sender, and host finder errors are not hidden as bad GlobalIDs.
- Legacy NULL provenance remains requester-originated for quotas and reply metrics. The documented upgrade drains old web/workers before the catch-up and new traffic.
- Rake tasks are discovered once across the two engines; migration collision guidance preserves existing provenance.
- Valid draft fields survive malformed sibling fields, and unavailable recipients are explained before offering send.
- `Ticket.open!` no longer reloads the case it just opened. The clocks are folded in on the same instance, inside the transaction, so the row that commits is already true.

### Upgrading from 0.1

**This upgrade requires a drained cutover, not a rolling deployment.** Old
processes cannot release assignments with the new `opened` reason.

1. Copy the upgrade migration with `rails generate support_desk:upgrade` and migrate before 0.2 serves traffic. The additive, nullable columns are compatible with 0.1.
2. Pause incoming support writes and background producers. Stop and drain **all old web requests and workers**, including jobs already running; verify none remain. Keep support traffic paused. Do not start serving 0.2 alongside 0.1.
3. With the 0.2 artifact available but traffic still paused, run `rake support_desk:backfill_opened_by`. Verify `SupportDesk::Ticket.where(opened_by_id: nil).count` is zero and inspect `SupportDesk.doctor`. The task is idempotent; repeating it is safe in this release because automation openers are not supported.
4. Start only 0.2 web/workers, then resume support traffic. Writing-first may now be used. Add `new` to console routes and regenerate/customize views as needed.

NULL-provenance cases are treated as requester-opened even before the backfill,
so quotas, labels and reply metrics stay correct. This read compatibility does
**not** make old assignment writers compatible with 0.2; the drain is still required.

Rolling back is a host code rollback, not a Gemfile pin: 0.1 does not know the new settings, routes or predicates. Keep the columns and the provenance already written — but note that 0.1's `Assignment#release!` revalidates `reason` and rejects `opened`, so closing, releasing or handing off a case the desk opened will fail under 0.1 until a compatibility patch accepts that reason. Prefer disabling the entry point (drop `new`/`open_conversation` from your routes) over downgrading with active desk-opened cases.

## [0.1.3] - 2026-09-17

### Fixed

- Opening a case and its first message is atomic; rejected uploads render validation errors with the draft preserved.
- Reopening historical cases preserves both conversations when a newer case already exists; new submissions still reuse an open case.
- Assignment authorizes its actor, and assignment, hand-off, release and reply policy check current state under the row lock.
- Delayed message registration derives whose turn it is from both clocks and cannot reopen a case closed after the message.
- Reading an authorized console transcript marks the desk's read horizon through the last displayed message.
- Topics resolve within their ticket's desk; wizard routing and response promises honor nondefault desks.
- The requester upload form uses multipart encoding, and its send budget is shared with chats.
- Requires chats >= 0.3.2, whose authors need no messaging capabilities of
  their own, so staff sign a desk reply without becoming messagers.

## [0.1.2] - 2026-09-16

### Fixed
- **0.1.1 shipped without the thing it was released for.** The gem published
  to rubygems as 0.1.1 was built from a tree that predated the merge, so
  `SupportDesk::Desk` never declared `verified: true` and no desk was ever
  badged — while the release notes said it was. The repository was correct
  the whole time; only the package was wrong, which is the worst shape for
  this kind of mistake because nothing in git looks off.

  `SupportDesk::Desk.chat_verified?` now returns true, and a test asserts it
  against the loaded class rather than the source file, so a package built
  from the wrong tree fails instead of shipping quietly.

## [0.1.1] - 2026-09-16

### Changed

- **The desk is an official account.** `SupportDesk::Desk` now declares
  `acts_as_messager verified: true` (chats 0.3.0), so chats badges it
  wherever it names a messager: the grouped inbox row and the case thread's
  header. A requester can tell the real desk from anyone who simply called
  themselves "Soporte" without reading the name carefully — which matters
  more here than anywhere else in a product, because the desk is the one
  counterpart that legitimately asks people for account details. The badge
  is chats' own; recolour it with the `--chats-verified` CSS variable or
  replace it with `Chats.configure { |c| c.verified_badge = … }`.
- **The inbox door is badged too.** The door that stands in for the desk's
  inbox row before a requester has written now carries the same mark, so the
  badge reads as a property of the account rather than of having already
  written to us. It still never INSERTs a desk (`support_desk_record` is a
  find-or-stand-in, never `SupportDesk.desk`, whose first call in a process
  creates the row), and it costs no query of its own: the door's avatar and
  its badge share one memoised lookup per render, pinned by a query-count
  test.

## [0.1.0] - 2026-09-16

First release: the whole core of a support desk, on top of `chats` 0.2.

### Added

- **Tickets that are conversations.** `SupportDesk::Ticket` is a case with
  exactly one `Chats::Conversation` behind it. Transitions (`reply!`,
  `note!`, `assign!`, `hand_off!`, `release!`, `close!`, `reopen!`,
  `change_topic!`, `attach_subject!`) each take `by:`, run under the
  ticket's row lock, write one append-only event row, and emit after the
  transaction commits. Repeating one that already happened returns `self`
  and writes nothing; one that can't happen from here raises
  `SupportDesk::InvalidTransition`.
- **Three macros.** `has_support_tickets` adds exactly four methods to
  whoever asks for help; `supportable topic: :order` makes a domain record
  something to ask about, with a working default for every method;
  `acts_as_support_agent if: :admin?` makes someone able to answer, and
  adds no verbs — the ticket is the subject of every sentence.
- **Topics as a tree of value objects.** Defined in code, frozen at boot,
  stored on the ticket as a stable path (`"billing/invoice"`).
  `ticket.topic` is a `SupportDesk::Topic`, not a string, and a path no tree
  knows reads as a null object that still renders.
- **Assignment as a history.** Who held the case, when, why they stopped,
  with `ticket.assignee` as the denormalised pointer to the one open row.
  Reopening gives the case back to whoever handled it.
- **`awaiting` and the SLA clocks**, maintained by a single subscriber to
  chats' `:message_created` and idempotent on the message id — so a message
  typed in the app, mirrored in by email or posted by a bot all move the
  same clock, and a redelivered event never double-counts.
- **Reply policies**: `:anyone` (the first agent to answer an unheld ticket
  takes it; a drop-in on someone else's is recorded), `:take_over`,
  `:assignee_only`.
- **`SupportDesk::Wizard`** — the three-step "what do you need help with?"
  machine as a PORO, so the views are replaceable and a native app or an API
  can drive the same steps. Subjects travel as signed GlobalIDs and are
  re-checked against `supportable_by?` anyway.
- **A requester-facing engine you just mount.** `mount SupportDesk::Engine
  => "/support"` and the user side is done: their list of cases (open ones
  as chats rows, closed ones folded away), the three wizard frames at one
  URL, and a stable `/support/tickets/:id` that redirects into the
  conversation. Every step is a real URL, so the back gesture, a bookmark
  and a cold-boot deep link all work; `data-turbo-action="advance"` is what
  lets them also re-render in place. Limits (`max_open_tickets`,
  `open_rate_limit`) render a wall with the cases they already have listed
  on it, never a 500.
- **`link_to_support(about:, text:, **html)` and `support_unread_badge`.**
  The door renders nothing for a record that is not supportable or not
  theirs, so it is safe in shared partials, and leads to the conversation
  they already have rather than opening a second one.
- **Two rows on chats’ own screens**, through its view slots: the
  "¿Necesitas ayuda? Escríbenos" door above the inbox for somebody who has
  never written (`config.inbox_entry`), and a way out of a case closed on a
  desk configured `closed_tickets: :locked`.
- **`SupportDesk.native_path_rules(mount:, title:)`** — the Hotwire Native
  path-configuration rules for both surfaces, as pushed screens.
- **`config.authenticate_method`** so the engine runs the host’s own
  authentication filter, and `rails g support_desk:views` to eject every
  requester-facing template.
- **Queues and presenters**
 — `Queue#counts` in one grouped query, a badge
  cached 30s per agent, `ContextCard`, `Summary`, `Timeline` and
  `actions_for(agent)`, all with no view dependency.
- **The agent console, in three layers** — the query objects above, then a
  routing concern and a controller concern, then a generator. The generated
  madmin console and the turnkey `SupportDesk::ConsoleEngine` use nothing
  the concerns don't expose, which is what makes "bring your own UI" a
  promise rather than a hope.
  - `concerns: :support_console` in any route set draws member `reply`,
    `take`, `assign`, `hand_off`, `release`, `close`, `reopen`, `note` and
    `change_topic`, plus collection `next`.
  - `SupportDesk::Console` scopes everything it reaches through
    `config.visible_desks_for` — the ticket, the queue, the tab counts, the
    badge and `next`, with `?desk=` able to name only a desk already on that
    list. A case on a desk you may not work is a **404**; no desks at all is
    a **403**. It asks `config.authorize_console` before every action (a
    hook that raises denies, and is reported through `Rails.error`), checks
    `actions_for` so it never accepts a verb it wouldn't have offered, sets
    `SupportDesk::Current.actor`, and turns every domain refusal into a
    translated flash — a policy never 500s.
    `SupportDesk::Console::Index` is the optional `@queue` / `@scope` /
    `@tickets`, preloading everything a row renders including the subject.
  - `rails g support_desk:console madmin` writes a host-owned controller, a
    madmin resource, and the view set: queue tabs, waiting chips coloured by
    `at_risk_after` / `reply_within`, context card, transcript, timeline,
    a "Reply"/"Internal note" composer, the hand-off picker, and a nav badge.
    Idempotent, `--force` to take new defaults.
  - `mount SupportDesk::ConsoleEngine => "/admin/support"` for hosts with no
    admin framework, rendering those same views through
    `config.console_parent_controller`.
- **Events out, policy in.** `SupportDesk.on(:ticket_opened) { … }`,
  multi-subscriber, isolated with `Rails.error.report`, mirrored on
  `ActiveSupport::Notifications`.
- **Multi-desk configuration** where every desk inherits what it doesn't
  state, with setters that validate on assignment and boot-time
  `ConfigurationError`s that carry the fix. `config.visible_desks_for` and
  `config.authorize_console` are the console's two hooks into it.
- **`SupportDesk.doctor`** — configuration, the chats seams, and the data
  invariants, with an `ok?` for CI.
- **`SupportDesk::TestHelpers`** for host suites.
- Install generator (migration + annotated initializer), Spanish and
  English locales, and a mountable engine.

### Notes

- **The desk registers itself with chats at boot.** `acts_as_messager`
  registers a class when it loads, and `Chats::Inbox` folds support threads
  into one row only for registered grouped messagers, so under lazy
  autoloading the inbox showed every support conversation as its own row
  until something happened to reference `SupportDesk::Desk`. The engine's
  `to_prepare` now touches the desk the way it already touches the helper
  (#2). Eager-loading production hosts never saw it; development did.
- **`jsonb` on PostGIS.** The install migration decides jsonb-or-json by
  adapter name, and activerecord-postgis-adapter answers `"PostGIS"`, not
  `"PostgreSQL"` — the first cut matched the full word and silently gave
  PostGIS hosts plain `json` columns. Caught while integrating with a PostGIS host, before
  the gem shipped; the template now matches the prefix (`/\Apostg/i`).
- `SupportDesk::OffDuty` is NOT part of 0.1.0. Duty is a seam this release
  only asks about (`agent.on_duty?` decides who is notified and what
  `actions_for` offers); nothing in it assigns work, so nothing can
  honestly refuse on those grounds yet. It arrives with the duty table in
  0.3. `SupportDesk::Locked` IS raised — writing into a closed ticket on a
  desk configured `closed_tickets: :locked` — and subclasses
  `InvalidTransition`, so either name catches it.

### Credits

The wizard copy, the console screens and the Spanish strings began life in
carhey#309, and were lifted into the gem with the author's blessing.
