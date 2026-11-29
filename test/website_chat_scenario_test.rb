# frozen_string_literal: true

require "test_helper"

# A website chat on a desk, end to end, the way a multi-tenant host wires
# it (ReplyBrain's widget connector is the model): the visitor is a guest
# requester class of its own, every message carries the frame's id, and the
# desk's rule for mailing replies knows that an address somebody typed into
# a chat box is not an address anybody verified.
#
# Nothing here reaches around the gem: no prepended module, no
# `messages.create!`, no `update_column`, no `:in_app` standing in for a
# channel that did not exist.
class WebsiteChatScenarioTest < ActiveSupport::TestCase
  # The host's rule: customers are mailed every reply; a visitor only once
  # they have written from their inbox, which is what proves the address.
  MIRROR = lambda do |ticket|
    next :always unless ticket.requester.is_a?(Visitor)

    ticket.requester_channel == :email ? :always : :never
  end

  setup do
    Chats.register_messager(Visitor)
    SupportDesk.config.mirror_replies_by_email = MIRROR
    @lucia = create_agent(name: "Lucía")
    @pedro = create_agent(name: "Pedro")
    @visitor = Visitor.create!(locale: "pt")
    @mailed = []
    # The host's mirror: the gem says whether, the host sends.
    SupportDesk.on(:agent_replied) do |ticket, message|
      @mailed << [ ticket.requester_email, message.body ] if ticket.mirror_replies_by_email == :always
    end
  end

  # What the host's connector does with one frame from the widget: the
  # visitor's open case, else the one the team closed (their message reopens
  # it where the desk reopens on reply), else a new one; then the message,
  # once per frame id, folded in under the case's lock.
  def land(visitor, text, id:, at: nil)
    cases = visitor.support_tickets.oldest_first
    ticket = cases.not_closed.last || cases.last
    ticket = nil if ticket&.chat_locked?
    ticket ||= SupportDesk::Ticket.open!(requester: visitor, via: :chat, title: text.truncate(80))

    ticket.with_lock(requires_new: true) do
      seen = ticket.messages.find { |message| message.metadata.to_h.dig("support_desk", "external_id") == id }
      next [ ticket, seen ] if seen

      message = ticket.post_requester_message!(text, via: :chat, external_id: id, at: at,
                                                     metadata: { "widget" => { "page" => "/pricing" } })
      ticket.register!(message)
      [ ticket, message ]
    end
  end

  test "a visitor with no address chats, is answered, noted, assigned and closed, and writes again" do
    opened = capture_support_events(:ticket_opened, :ticket_reopened, :requester_replied) do
      # --- They write ---------------------------------------------------------
      ticket, first = land(@visitor, "Do you ship to Portugal?", id: "f-1")

      assert_equal :chat, ticket.opened_via
      assert_equal "Do you ship to Portugal?", ticket.label
      assert_equal @visitor, ticket.requester
      assert_equal({ "support_desk" => { "via" => "chat", "external_id" => "f-1" }, "widget" => { "page" => "/pricing" } },
                   first.metadata)
      assert_awaiting_reply ticket
      assert_equal first.id, ticket.last_requester_message_id
      assert_predicate ticket, :unassigned?

      # The same frame again (a retried send) is one message: the connector looks the id up.
      land(@visitor, "Do you ship to Portugal?", id: "f-1")
      assert_equal 1, ticket.messages.where(kind: "text").count

      # --- The desk works it ---------------------------------------------------
      ticket.assign!(to: @lucia, by: @lucia)
      reply = ticket.reply!("We do, in three days", by: @lucia)
      ticket.note!("Came from the pricing page", by: @lucia)
      ticket.hand_off!(to: @pedro, note: "yours from here", by: @lucia)
      ticket.close!(by: @pedro)

      assert_equal @lucia, reply.author
      assert_ticket_closed ticket
      assert_equal %w[opened assigned note handed_off closed], ticket.events.history.chronological.map(&:kind)
      # No address: nothing was to be mailed, and the rule was never even asked.
      assert_nil ticket.requester_email
      assert_equal :never, ticket.mirror_replies_by_email
      assert_empty @mailed

      # What the widget shows them: what people wrote, never a note or a system line.
      shown = ticket.messages.where(kind: "text").oldest_first.pluck(:body)
      assert_equal [ "Do you ship to Portugal?", "We do, in three days" ], shown

      # --- They write again: the case comes back, to whoever had it ---------------
      travel 1.minute do
        again, second = land(@visitor, "And to Madeira?", id: "f-2")

        assert_equal ticket, again
        assert_equal "f-2", second.metadata.dig("support_desk", "external_id")
        assert_ticket_open ticket
        assert_predicate ticket, :reopened?
        assert_awaiting_reply ticket
        assert_equal @pedro, ticket.assignee
      end
    end

    assert_equal %i[ticket_opened ticket_reopened requester_replied], opened.map(&:first)
  end

  test "an address a visitor typed is not mailed until they write from it" do
    ticket, = land(@visitor, "Do you ship to Portugal?", id: "f-1")
    @visitor.update!(email: "ana@example.com")
    ticket.reload

    ticket.reply!("We do", by: @lucia)
    assert_equal "ana@example.com", ticket.requester_email
    assert_equal :never, ticket.mirror_replies_by_email
    assert_empty @mailed, "an unverified address was mailed"

    # Their answer arrives by mail, from that address: the host's inbound
    # connector lands it as theirs, stamped.
    travel 1.minute do
      mail = ticket.post_requester_message!("Great, and how much?", via: :email, external_id: "<a1@mail.example>",
                                                                    at: Time.current)
      ticket.register!(mail)
    end

    assert_equal :email, ticket.requester_channel
    assert_equal :always, ticket.mirror_replies_by_email

    travel 2.minutes do
      ticket.reply!("Five euros", by: @lucia)
    end
    assert_equal [ [ "ana@example.com", "Five euros" ] ], @mailed

    # Back in the widget, they are a chat visitor again.
    travel 3.minutes do
      land(@visitor, "Thanks!", id: "f-3")
      ticket.reply!("You're welcome", by: @lucia)
    end
    assert_equal 1, @mailed.size
  end

  test "a customer with an account is mailed from the first reply" do
    alice = create_user(name: "Alice", email: "alice@example.com")
    ticket = alice.ask_support!("Hola")

    ticket.reply!("Dime", by: @lucia)

    assert_equal [ [ "alice@example.com", "Dime" ] ], @mailed
  end

  test "a desk that starts visitors afresh opens a new case instead of reopening" do
    SupportDesk.config.closed_tickets = ->(ticket) { ticket.requester.is_a?(Visitor) ? :locked : :reopen_on_reply }
    first, = land(@visitor, "Do you ship to Portugal?", id: "f-1")
    first.close!(by: @lucia)

    second, = travel(1.minute) { land(@visitor, "Another question", id: "f-2") }

    assert_not_equal first, second
    assert_predicate first.reload, :closed?
    assert_equal :chat, second.opened_via
    assert_equal 2, @visitor.support_tickets.count
  end

  test "history comes over with its own times, and the visitor signs up" do
    sent = 3.days.ago.change(usec: 0)
    ticket, message = land(@visitor, "An old question", id: "f-0", at: sent)
    answered = ticket.post_agent_message!("An old answer", by: @lucia, at: sent + 1.hour,
                                                           metadata: { "support_desk" => { "external_id" => "r-0" } })
    ticket.register!(answered)

    assert_equal sent, message.created_at
    assert_equal sent, ticket.reload.last_requester_message_at
    assert_equal sent + 1.hour, ticket.first_agent_reply_at
    assert_awaiting_requester ticket

    alice = create_user(name: "Alice", email: "alice@example.com")
    @visitor.transfer_support_tickets_to!(alice)

    assert_equal alice, ticket.reload.requester
    assert_equal :always, ticket.mirror_replies_by_email, "an account's address is the host's to trust"
    assert @visitor.reload.destroy, "the visitor row has nothing left to take with it"
    assert SupportDesk::Ticket.exists?(ticket.id)
  end
end
