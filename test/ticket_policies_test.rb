# frozen_string_literal: true

require "test_helper"

# Two desk settings that a blanket value is wrong for once a desk has more
# than one kind of requester: what writing into a closed case does, and
# whether the desk's replies are also mailed. Each takes a callable given the
# ticket; the symbols mean what they always meant.
class TicketPoliciesTest < ActiveSupport::TestCase
  setup do
    Chats.register_messager(Visitor)
    @lucia = create_agent(name: "Lucía")
    @alice = create_user(name: "Alice", email: "alice@example.com")
    @visitor = Visitor.create!(email: "typed@example.com")
  end

  GUESTS_START_AFRESH = ->(ticket) { ticket.requester.is_a?(Visitor) ? :locked : :reopen_on_reply }

  # --- closed_tickets ---------------------------------------------------------------

  test "the symbols are read per ticket exactly as they were read per desk" do
    ticket = ticket_for(@alice)

    assert_equal :reopen_on_reply, ticket.desk_config.closed_tickets
    assert_equal :reopen_on_reply, ticket.desk_config.closed_tickets_for(ticket)
    assert_predicate ticket, :reopens_on_reply?

    with_support_config(closed_tickets: :locked) do
      assert_equal :locked, ticket.desk_config.closed_tickets_for(ticket)
      assert_not_predicate ticket, :reopens_on_reply?
    end
  end

  test "a callable decides per ticket: a customer's case comes back, a visitor's stays closed" do
    with_support_config(closed_tickets: GUESTS_START_AFRESH) do
      theirs = ticket_for(@alice)
      ours = @visitor.ask_support!("Hi", via: :chat)
      [ theirs, ours ].each { |ticket| ticket.close!(by: @lucia) }

      assert_not_predicate theirs, :chat_locked?
      assert_predicate ours, :chat_locked?
      assert_equal I18n.t("support_desk.thread.closed_notice", **ours.desk_config.line_interpolations(ours)),
                   ours.chat_locked_notice

      travel 1.second do
        ask_again(theirs, "¿sigue abierto?")
      end
      assert_ticket_open theirs
      assert_predicate theirs, :reopened?

      # The visitor's next word is a new case; the closed one is left alone.
      again = @visitor.ask_support!("Me again", via: :chat)
      assert_not_equal ours, again
      assert_predicate ours.reload, :closed?
    end
  end

  test "a message that reaches a locked visitor case anyway does not reopen it" do
    with_support_config(closed_tickets: GUESTS_START_AFRESH) do
      ticket = @visitor.ask_support!("Hi", via: :chat)
      ticket.close!(by: @lucia)
      late = travel(1.second) { Chats::Message.new(conversation: ticket.conversation, sender: @visitor, body: "late") }
      late.save!(validate: false)

      ticket.register!(late)

      assert_predicate ticket.reload, :closed?
    end
  end

  test "asking for a person on a closed case follows the same per-ticket rule" do
    with_support_config(closed_tickets: GUESTS_START_AFRESH) do
      theirs = ticket_for(@alice)
      ours = @visitor.ask_support!("Hi", via: :chat)
      [ theirs, ours ].each { |ticket| ticket.close!(by: @lucia) }

      theirs.request_human!(by: @alice)
      assert_ticket_open theirs
      assert_raises(SupportDesk::Locked) { ours.request_human!(by: @visitor) }
    end
  end

  test "a callable that answers something else is a configuration error, said when it is asked" do
    with_support_config(closed_tickets: ->(_ticket) { :maybe }) do
      ticket = ticket_for(@alice)
      error = assert_raises(SupportDesk::ConfigurationError) { ticket.reopens_on_reply? }

      assert_match(/closed_tickets block's answer must be one of :reopen_on_reply, :locked, got :maybe/, error.message)
    end
  end

  test "a value that is neither a mode nor a callable is still refused on assignment" do
    assert_raises(SupportDesk::ConfigurationError) { SupportDesk.config.closed_tickets = :sometimes }
    assert_raises(SupportDesk::ConfigurationError) { SupportDesk.config.mirror_replies_by_email = :sometimes }
  end

  # --- mirror_replies_by_email ---------------------------------------------------------

  test "the mirror rule is the desk's, for somebody who has an address" do
    ticket = ticket_for(@alice)

    assert_equal :when_away, ticket.mirror_replies_by_email
    assert_equal :when_away, ticket.desk_config.mirror_replies_by_email_for(ticket)
    %i[always when_away never].each do |mode|
      with_support_config(mirror_replies_by_email: mode) { assert_equal mode, ticket.mirror_replies_by_email }
    end
  end

  test "somebody with no address is never to be mailed" do
    ticket = ticket_for(create_user(name: "No address"))

    with_support_config(mirror_replies_by_email: :always) do
      assert_equal :never, ticket.mirror_replies_by_email
      assert_equal :always, ticket.desk_config.mirror_replies_by_email_for(ticket), "the desk's rule itself is unchanged"
    end
  end

  test "a callable keeps :always from an address nobody verified until they write from it" do
    verified_only = lambda do |ticket|
      next :always unless ticket.requester.is_a?(Visitor)

      ticket.requester_channel == :email ? :always : :never
    end

    with_support_config(mirror_replies_by_email: verified_only) do
      theirs = ticket_for(@alice)
      ours = @visitor.ask_support!("Hi", via: :chat)

      assert_equal :always, theirs.mirror_replies_by_email
      assert_equal :never, ours.mirror_replies_by_email

      travel 1.second do
        ours.post_requester_message!("Answering from my inbox", via: :email, external_id: "<1@mail>")
      end
      assert_equal :always, ours.mirror_replies_by_email
    end
  end

  test "a mirror callable that answers something else is a configuration error" do
    with_support_config(mirror_replies_by_email: ->(_ticket) { true }) do
      error = assert_raises(SupportDesk::ConfigurationError) { ticket_for(@alice).mirror_replies_by_email }

      assert_match(/mirror_replies_by_email block's answer must be one of/, error.message)
    end
  end

  # --- From rows -------------------------------------------------------------------------

  test "desk_settings can hand a desk a callable, like any other value" do
    SupportDesk.config.desk_settings = lambda do |_desk|
      { closed_tickets: GUESTS_START_AFRESH, mirror_replies_by_email: ->(_ticket) { :never } }
    end
    SupportDesk.reset_desks!

    theirs = ticket_for(@alice)
    ours = @visitor.ask_support!("Hi", via: :chat)

    assert_predicate theirs, :reopens_on_reply?
    assert_not_predicate ours, :reopens_on_reply?
    assert_equal :never, theirs.mirror_replies_by_email
  end
end
