# frozen_string_literal: true

module SupportDesk
  # View helpers, available BOTH inside the engine's own views and in the
  # HOST app's views (mixed into ActionView via the on_load hook at the
  # bottom of this file — the same pattern chats and moderate use).
  #
  # Two of them are the public API (PRD §4.6):
  #
  #   <%= link_to_support about: @ride %>
  #   <%= support_unread_badge %>
  #
  # The rest are what the bundled views render with, and they stay available
  # after `rails g support_desk:views` so an ejected copy keeps working.
  module EngineHelper
    # Which frame the wizard renders on each of its three steps.
    WIZARD_PARTIALS = { topic: "pick_topic", subject: "pick_thing", compose: "write" }.freeze

    # Who sees the launcher.
    LAUNCHER_AUDIENCES = %i[signed_in everyone].freeze

    # The launcher panel's slots: a host drops
    # `app/views/support_desk/slots/_<name>.html.erb` in and it renders there
    # (gets `requester:`, nil for a visitor who is signed out).
    SLOTS = %w[panel_top panel_footer].freeze

    # The door: "¿Necesitas ayuda con esto?" next to a record, or "Contactar
    # con soporte" on its own.
    #
    #   <%= link_to_support about: @ride %>
    #   <%= link_to_support about: @withdrawal, text: "Reportar un problema", class: "btn" %>
    #   <%= link_to_support text: "Contactar con soporte" %>
    #
    # Renders NOTHING when there is no requester, when the record isn't
    # supportable, or when it isn't this requester's to ask about — so it is
    # safe to drop into a shared partial unconditionally. When they already
    # have a case open about it, the door leads to that conversation instead
    # of opening a second one.
    def link_to_support(about: nil, text: nil, **html_options)
      requester = support_desk_requester
      return if requester.nil?
      return if about && !support_subject_available?(about, requester)

      ticket = about && open_support_ticket_about(about, requester)
      if ticket
        link_to text || t("support_desk.doors.existing"), support_thread_path(ticket), **html_options
      else
        link_to text || support_door_text(about), support_desk_routes.new_ticket_path(**support_door_params(about)),
                **html_options
      end
    end

    # The number for a nav item or a tab dock: unread messages across every
    # support conversation this requester has. Renders nothing at zero, so
    # an empty badge never sits in a layout.
    def support_unread_badge(requester = support_desk_requester, css_class: "chats-badge")
      return if requester.nil? || !requester.respond_to?(:unread_support_count)

      count = requester.unread_support_count
      return if count.zero?

      tag.span(count > 99 ? "99+" : count, class: css_class)
    end

    # The door out of a machine, for a thread: "Prefiero hablar con una
    # persona", the promise once somebody has asked, or nothing.
    #
    #   <%= support_human_door(ticket) %>
    #
    # It is a helper rather than a partial hosts render by path because the
    # thread is CHATS' screen, not this engine's: a host that has ejected
    # chats' views drops this one line into their own and the door works,
    # wherever their copy lives and whatever they renamed around it.
    # Renders nothing when there is no case, so it is safe unconditionally.
    def support_human_door(ticket)
      return if ticket.nil?

      render partial: "support_desk/tickets/human_door", locals: { ticket: ticket }
    end

    # The "Need help?" launcher: an item of chats' tray (chats >= 0.7.0),
    # bottom-right, whose panel is this engine's own screens — their cases,
    # a new one (the wizard, with the promise), a case's thread — in a frame.
    #
    #   <%= chats_dock do %>                    <%# beside the messaging dock's bar %>
    #     <%= support_launcher %>
    #   <% end %>
    #
    #   <%= support_launcher %>                 <%# no dock: a corner of its own %>
    #
    #   show_for:  :signed_in (default) shows it to requesters only;
    #              :everyone also to visitors who are signed out, whose panel
    #              says how to reach the desk (sign in, its address, help_url)
    #   help_url:  the host's public help centre, linked from the panel
    #
    # Renders nothing for a visitor who is signed out under :signed_in. The
    # /support pages stay what they are; the panel is a window onto them.
    def support_launcher(show_for: :signed_in, help_url: nil)
      unless LAUNCHER_AUDIENCES.include?(show_for)
        raise ArgumentError, "support_launcher(show_for:) is one of #{LAUNCHER_AUDIENCES.inspect}, not #{show_for.inspect}"
      end

      requester = support_desk_requester
      return if requester.nil? && show_for == :signed_in

      chats_tray { render("support_desk/launcher/launcher", requester: requester, help_url: help_url) }
    end

    # Whether this render answers the launcher's panel (its frame asked):
    # the screens then render their panel templates, and links stay inside.
    def support_panel?
      SupportDesk::Launcher.panel_request?(respond_to?(:request) ? request : nil)
    end

    # The frame a link that leaves the current screen targets: the whole page
    # ("_top"), or, in the launcher's panel, the panel itself (nil: the
    # nearest frame).
    #
    #   link_to "Back", root_path, data: { turbo_frame: support_desk_top_frame }
    def support_desk_top_frame
      support_panel? ? nil : "_top"
    end

    # Render a host's slot partial when it exists (see SLOTS). Absent slots
    # cost one memoized lookup and render nothing; a name outside SLOTS is
    # never looked up.
    def support_desk_slot(name, **locals)
      key = name.to_s
      return unless SLOTS.include?(key)

      @support_desk_slots ||= {}
      @support_desk_slots[key] = lookup_context.exists?("support_desk/slots/#{key}", [], true) unless
        @support_desk_slots.key?(key)
      render(partial: "support_desk/slots/#{key}", locals: locals) if @support_desk_slots[key]
    end

    # --- What the bundled views render with -----------------------------------

    # The gem's bundled stylesheet, into the host layout's <head> — where a
    # stylesheet belongs, where `data-turbo-track` means something, and where
    # it loads before the page paints instead of after.
    #
    # Requires `<%= yield :head %>` in the host layout (every Rails app
    # generated this decade has one; add it if yours doesn't). Rendering a
    # <link> mid-body instead would be invalid markup, an inert turbo-track
    # attribute, and a flash of unstyled support screen.
    def support_desk_styles
      content_for(:head) { stylesheet_link_tag "support_desk", "data-turbo-track": "reload" }
    end

    # "Normalmente respondemos en menos de 24 horas" for a desk, or nil when
    # the desk promises nothing. The same `config.reply_within` the SLA
    # breaches on — one setting, one truth.
    def support_reply_promise(desk_key = :default)
      support_desk_config(desk_key).reply_promise
    end

    # The status line under a case in the requester's list: who owes the next
    # word, or that it's over.
    def support_ticket_state(ticket)
      return t("support_desk.tickets.state.closed") if ticket.closed?
      # A conversation the desk started, before they have said anything back:
      # "we replied" would be a lie about a thread they never opened, and
      # "we're on it" is worse — there is nothing of theirs to be on.
      if ticket.opened_by_support? && ticket.last_requester_message_at.nil?
        return t("support_desk.tickets.state.opened_by_support")
      end

      ticket.awaiting_reply? ? t("support_desk.tickets.state.awaiting_reply") : t("support_desk.tickets.state.answered")
    end

    # The partial for the step this wizard is on. The wizard decides which
    # step that is; this only says where the template lives.
    def support_wizard_partial(wizard)
      "support_desk/tickets/#{WIZARD_PARTIALS.fetch(wizard.step)}"
    end

    # Whether the chats inbox should show the "¿Necesitas ayuda? Escríbenos"
    # door for +viewer+: only under `inbox_entry: :always`, and only until
    # they have a case, because from then on chats renders the desk's own
    # grouped row and two entries would be one too many.
    def support_inbox_door?(viewer)
      return false unless viewer.respond_to?(:ask_support!)

      key = viewer.class.try(:support_desk_key) || :default
      return false unless support_desk_config(key).inbox_entry == :always

      !viewer.support_tickets.on_current_desks.exists?
    end

    # The desk RECORD for +desk_key+, resolved WITHOUT ever creating one.
    #
    # `SupportDesk.desk` is memoised for the life of the process, but its
    # first call in that process INSERTs (`Desk.for` is find-or-create), and
    # this renders on an inbox that may have nothing to do with support: a
    # page view is not a reason to write a row.
    #
    # Before anybody has ever written there is no row, so this hands back an
    # UNSAVED stand-in carrying the key. `name`, `display_name` and `avatar`
    # all answer from configuration, so it renders exactly like the real
    # thing — the same "null object that still renders" the topic tree uses.
    # That keeps the door's badge a property of the ACCOUNT rather than of
    # whether the table happens to have a row yet, and it means
    # `Chats.config.verified_badge` is always handed a SupportDesk::Desk and
    # never a Class.
    #
    # Memoised per view instance, so the door's avatar and its badge cost ONE
    # query between them rather than one each. SupportDesk::Current.owner's
    # desk, like everything else that names a desk by key.
    def support_desk_record(desk_key = :default)
      support_desk_by_key(desk_key)
    end

    # The lookup behind `support_desk_record`, under a name nothing else
    # defines. A console page's view also carries the CONSOLE's
    # `support_desk_record` (the desk being worked: no arguments, and it wins
    # there), so the helpers below ask through this one — or the launcher in
    # a layout the console shares would raise on every console page.
    def support_desk_by_key(desk_key = :default) # :nodoc:
      key = desk_key.to_s
      @support_desk_records ||= {}
      @support_desk_records[key] ||= begin
        desks = SupportDesk::Desk.owned_by(SupportDesk::Current.owner)
        desks.find_by(key: key) || desks.new(key: key)
      end
    end

    # The settings that desk works under — its own, when
    # `config.desk_settings` gives it some — without creating it either.
    def support_desk_config(desk_key = :default)
      support_desk_by_key(desk_key).config
    end

    # The desk's face. Once the desk has a row it is just another chats
    # messager, so chats draws it; before that (nobody has ever written to
    # it) an initials disc from `config.name`.
    #
    # It never CREATES the desk — see support_desk_record.
    def support_desk_avatar(desk_key = :default, css_class: "chats-avatar")
      desk = support_desk_by_key(desk_key)
      return chats_messager_avatar(desk, css_class: css_class) if desk.persisted?

      name = support_desk_config(desk_key).name
      initials = name.to_s.split.first(2).filter_map { |word| word[0] }.join.upcase
      tag.span(initials.presence || "?", class: "#{css_class} chats-avatar--initials", "aria-hidden": true)
    end

    # The desk's official-account badge (chats' `verified:` option), for the
    # door — the entry that stands in for the desk's own inbox row before the
    # requester has written.
    #
    # chats badges that real row from the moment it exists, so without this
    # somebody would see an unbadged "Soporte" before their first case and a
    # badged one after, which makes the mark read as a property of having
    # written to us rather than of the account. Renders nothing if a host
    # ever declares its desk unverified.
    def support_desk_badge(desk_key = :default)
      chats_verified_badge(support_desk_by_key(desk_key))
    end

    # Where a case is read and answered: its chats conversation, or the
    # engine's own ticket page under `thread_page = :support` (by reference:
    # the URL people read back from a screen) and in the launcher's panel,
    # whose ticket page is the case inside the panel. Falls back to the
    # ticket URL (which redirects to the same place) for the one case that
    # has no conversation yet, so a link is never dead.
    def support_thread_path(ticket)
      return support_desk_routes.ticket_path(ticket.reference) if support_panel? || SupportDesk.config.support_thread_page?
      return support_desk_routes.ticket_path(ticket) if ticket.conversation.nil? || !respond_to?(:chats_routes)

      chats_routes.conversation_path(ticket.conversation)
    end

    # Engine URL helpers that work from EVERY render context: the mounted
    # proxy (`support_desk.`) inside host views and broadcasts, and the
    # engine's own helpers when the host hasn't mounted it under the default
    # name. Same reasoning as chats' `chats_routes`.
    def support_desk_routes
      respond_to?(:support_desk) ? support_desk : SupportDesk::Engine.routes.url_helpers
    end

    private

    # The current requester in whatever context the helper runs (host page or
    # engine view), resolved through the configured controller method.
    def support_desk_requester
      method_name = SupportDesk.config.current_requester_method
      requester = respond_to?(method_name) ? send(method_name) : nil
      requester if requester.respond_to?(:ask_support!)
    end

    # The requester's open cases, keyed by what they are about, loaded ONCE
    # per request however many doors the page draws. A list screen with a
    # door on every card (CarHey's trip cards) would otherwise pay a query
    # per card, which is the kind of N+1 that only shows up in production.
    #
    # Memoised on the view instance, which is the render's own scope — the
    # same place chats caches its slot lookups.
    def open_support_ticket_about(record, requester)
      @support_open_tickets ||= SupportDesk::Ticket.on_current_desks.not_closed
                                                   .where(requester: requester)
                                                   .where.not(subject_id: nil)
                                                   .index_by { |t| [ t.subject_type, t.subject_id.to_s ] }

      @support_open_tickets[[ record.class.polymorphic_name, record.id.to_s ]]
    end

    # Supportable, and theirs to ask about.
    def support_subject_available?(record, requester)
      return false unless record.respond_to?(:supportable?) && record.supportable?

      record.supportable_by?(requester)
    end

    def support_door_text(about)
      return t("support_desk.doors.new") if about.nil?

      t("support_desk.doors.about", subject: about.support_label)
    end

    def support_door_params(about)
      return {} if about.nil?

      { about: SupportDesk::Wizard.sign_subject(about) }
    end
  end
end

# Expose the helpers to the HOST app's views (isolated engines don't share
# helpers automatically). The hook lives HERE, at the bottom of the file that
# defines the constant — not in an engine initializer — so it is
# self-resolving: whenever this file loads, the constant already exists by
# the time the hook can run. See the same note in Chats::EngineHelper.
if defined?(ActiveSupport)
  ActiveSupport.on_load(:action_view) do
    include SupportDesk::EngineHelper
  end
end
