# frozen_string_literal: true

require "test_helper"

# Four edges of the guest and provenance API, each written down as the case
# that used to go wrong.
class ReviewFixesTest < ActiveSupport::TestCase
  setup do
    Chats.register_messager(Visitor)
    @alice = create_user(name: "Alice")
    @lucia = create_agent(name: "Lucía")
  end

  test "a transferred case is usable as returned, once the guest is gone" do
    visitor = Visitor.create!
    visitor.ask_support!("Hi", via: :chat)

    ticket = visitor.transfer_support_tickets_to!(@alice).sole
    visitor.reload.destroy!

    message = ticket.post_requester_message!("It's me, with an account now")
    assert_equal @alice, message.sender
    assert_not_predicate ticket, :chat_locked?
  end

  test "a backdated requester message does not put an answered case back in the queue" do
    ticket = ticket_for(@alice, message: "Hola")
    travel(1.minute) { ticket.reply!("Dime", by: @lucia) }
    answered = ticket.reload.last_agent_message_at

    travel 2.minutes do
      old = ticket.post_requester_message!("de la semana pasada", via: :email, at: 1.week.ago)
      ticket.register!(old)
    end

    ticket.reload
    assert_predicate ticket, :awaiting_requester?
    assert_equal answered, ticket.waiting_since
    assert_empty SupportDesk::Ticket.awaiting_reply.where(id: ticket.id)
  end

  test "a requester message newer than the last answer still makes it the desk's turn" do
    ticket = ticket_for(@alice, message: "Hola")
    travel(1.minute) { ticket.reply!("Dime", by: @lucia) }

    travel 2.minutes do
      ticket.register!(ticket.post_requester_message!("otra cosa", at: Time.current))
    end

    assert_awaiting_reply ticket
  end

  test "an explicit via: wins over the metadata's, in_app included" do
    ticket = ticket_for(@alice, message: "Hola")

    message = travel(1.minute) do
      ticket.post_requester_message!("desde la app", via: :in_app, external_id: "x1",
                                                     metadata: { support_desk: { via: "email", from_name: "Alice" } })
    end

    assert_equal({ "from_name" => "Alice", "external_id" => "x1" }, message.metadata["support_desk"])
    assert_equal :in_app, ticket.requester_channel
  end

  test "with no via: the metadata's own stamp stands" do
    ticket = ticket_for(@alice, message: "Hola")

    message = travel(1.minute) do
      ticket.post_requester_message!("por correo", metadata: { support_desk: { via: "email" } })
    end

    assert_equal "email", message.metadata.dig("support_desk", "via")
    assert_equal :email, ticket.requester_channel
  end

  test "open! by the assistant into the case she already has keeps message_at:" do
    rose = configure_assistant!(:rose, autonomy: :reply, may_open_conversations: true)
    bob = create_user(name: "Bob")
    ticket = SupportDesk::Ticket.open!(requester: bob, message: "Seguimos con lo tuyo", by: rose)
    ask_again(ticket, "¿y entonces?")
    sent = 10.minutes.from_now.change(usec: 0)

    again = SupportDesk::Ticket.open!(requester: bob, message: "Ya está", by: rose, message_at: sent)

    assert_equal ticket, again
    assert_equal sent, ticket.conversation.messages.where(body: "Ya está").sole.created_at
  end

  test "external_id is provenance: posting the same one twice is two messages" do
    ticket = ticket_for(@alice, message: "Hola")

    2.times { ticket.post_requester_message!("otra vez", via: :chat, external_id: "f-1") }

    assert_equal 2, ticket.messages.where(body: "otra vez").count
  end
end
