# frozen_string_literal: true

require "test_helper"

# What a connector or an importer knows about a message besides its words:
# anything the channel says (`metadata:`), when it was really written (`at:`)
# and who wrote it on the requester's side (`author:`). On the two posting
# verbs, and on the message `open!` posts.
class MessageProvenanceOptionsTest < ActiveSupport::TestCase
  setup do
    @alice = create_user(name: "Alice")
    @lucia = create_agent(name: "Lucía")
    @ticket = ticket_for(@alice, message: "Hola")
  end

  # --- post_requester_message! --------------------------------------------------

  test "metadata rides on a requester message, next to the gem's own stamp" do
    message = @ticket.post_requester_message!("Sigue sin llegar", via: :email, external_id: "<abc@mail>",
                                                                   metadata: { connector: { thread: "t1" } })

    assert_equal({ "via" => "email", "external_id" => "<abc@mail>" }, message.metadata["support_desk"])
    assert_equal({ "thread" => "t1" }, message.metadata["connector"])
    assert_equal @alice, message.sender
  end

  test "metadata alone is enough, and via: and external_id: win inside support_desk" do
    plain = @ticket.post_requester_message!("uno", metadata: { "connector" => { "id" => 1 } })
    assert_equal({ "connector" => { "id" => 1 } }, plain.metadata)

    merged = @ticket.post_requester_message!("dos", via: :chat, external_id: "f-2", metadata: {
      "support_desk" => { "via" => "email", "from_name" => "Alice A." }
    })
    assert_equal({ "via" => "chat", "from_name" => "Alice A.", "external_id" => "f-2" }, merged.metadata["support_desk"])
  end

  test "blank metadata leaves an in-app message exactly as it was" do
    message = @ticket.post_requester_message!("Hola otra vez", metadata: { "support_desk" => {} })

    assert_nil message.metadata&.dig("support_desk")
    assert_predicate message.metadata.to_h, :empty?
  end

  test "at: dates a requester message, and the clocks read that date" do
    sent = 3.days.ago.change(usec: 0)
    message = @ticket.post_requester_message!("de la semana pasada", via: :email, at: sent)

    assert_equal sent, message.created_at
    assert_equal sent, message.updated_at
    # An older message never rewinds the clock the opening message set.
    assert_operator @ticket.reload.last_requester_message_at, :>, sent
  end

  test "at: later than the clocks moves them to that moment" do
    later = 2.hours.from_now.change(usec: 0)
    message = @ticket.post_requester_message!("más tarde", at: later)

    assert_equal later, @ticket.reload.last_requester_message_at
    assert_equal message.id, @ticket.last_requester_message_id
  end

  test "author: signs a message somebody else wrote on the requester's side" do
    colleague = create_user(name: "Bob")
    message = @ticket.post_requester_message!("Soy su compañero", via: :email, author: colleague)

    assert_equal @alice, message.sender, "the requester stays the sender"
    assert_equal colleague, message.author
    assert_predicate message, :signed?
    assert_equal message.id, @ticket.reload.last_requester_message_id, "and it is the requester's word to the clocks"
    assert_awaiting_reply @ticket
  end

  # --- post_agent_message! --------------------------------------------------------

  test "at: dates the desk's message" do
    sent = 1.hour.from_now.change(usec: 0)
    message = @ticket.post_agent_message!("Ya está", by: @lucia, at: sent,
                                                    metadata: { "support_desk" => { "via" => "email", "external_id" => "<r@mail>" } })
    @ticket.register!(message)

    assert_equal sent, message.created_at
    assert_equal @lucia, message.author
    assert_equal "email", message.metadata.dig("support_desk", "via")
    assert_equal sent, @ticket.reload.last_agent_message_at
    assert_awaiting_requester @ticket
  end

  test "without at: or metadata the desk's message is what it always was" do
    message = @ticket.post_agent_message!("Hola", by: @lucia)

    assert_predicate message.metadata.to_h, :empty?
    assert_in_delta Time.current, message.created_at, 5
  end

  # --- open! -----------------------------------------------------------------------

  test "open! gives the requester's first message its metadata and its time" do
    sent = 2.days.ago.change(usec: 0)
    ticket = SupportDesk::Ticket.open!(requester: create_user, message: "por correo", via: :email,
                                       message_metadata: { "support_desk" => { "external_id" => "<first@mail>" } },
                                       message_at: sent)

    first = ticket.conversation.messages.where(kind: "text").first
    assert_equal({ "external_id" => "<first@mail>", "via" => "email" }, first.metadata["support_desk"].except("received_at"))
    assert_predicate first.metadata.dig("support_desk", "received_at"), :present?
    assert_equal sent, first.created_at
    assert_equal first.id, ticket.last_requester_message_id
  end

  test "open! by an agent gives the desk's first message its metadata and its time" do
    sent = 2.days.ago.change(usec: 0)
    stamp = { "support_desk" => { "via" => "email", "external_id" => "<out@mail>" }, "connector" => { "id" => 7 } }
    ticket = SupportDesk::Ticket.open!(requester: create_user, message: "Te escribimos", by: @lucia, via: :email,
                                       message_metadata: stamp, message_at: sent)

    first = ticket.conversation.messages.where(kind: "text").first
    assert_equal stamp, first.metadata
    assert_equal sent, first.created_at
    assert_equal @lucia, first.author
  end

  test "a second open! about the same thing posts its message with the provenance too" do
    bob = create_user(name: "Bob")
    ticket = SupportDesk::Ticket.open!(requester: bob, message: "uno", via: :email)

    again = SupportDesk::Ticket.open!(requester: bob, message: "dos", via: :email,
                                      message_metadata: { "support_desk" => { "external_id" => "<2@mail>" } })
    assert_equal ticket, again
    assert_equal "<2@mail>", ticket.conversation.messages.where(body: "dos").sole.metadata.dig("support_desk", "external_id")

    # …and the desk writing into the case it already has.
    SupportDesk::Ticket.open!(requester: bob, message: "tres", by: @lucia, via: :email,
                              message_metadata: { "connector" => { "id" => 3 } })
    assert_equal({ "id" => 3 }, ticket.conversation.messages.where(body: "tres").sole.metadata["connector"])
  end

  test "the assistant's first message nests a host's metadata under host, as respond! does" do
    rose = configure_assistant!(:rose, autonomy: :reply, may_open_conversations: true)
    ticket = SupportDesk::Ticket.open!(requester: create_user, message: "Seguimos con lo tuyo", by: rose,
                                       message_metadata: { "connector" => { "effect" => "e1" } })

    first = ticket.conversation.messages.where(kind: "text").first
    assert_equal "rose", first.metadata.dig("support_desk", "assistant")
    assert_equal({ "connector" => { "effect" => "e1" } }, first.metadata["host"])
  end

  test "open! without the options stamps nothing more than it did" do
    ticket = SupportDesk::Ticket.open!(requester: create_user, message: "hola")

    assert_predicate ticket.conversation.messages.where(kind: "text").first.metadata.to_h, :empty?
  end
end
