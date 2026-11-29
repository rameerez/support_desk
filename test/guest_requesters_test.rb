# frozen_string_literal: true

require "test_helper"

# A requester class that is NOT `config.requester_class`: the registry has
# always been plural, and this is the contract written down. What a guest has
# to be (a chats messager with `has_support_tickets`), what it does not have
# to have (a name, an address, a locale), what deleting one means, and what
# happens when one signs up.
class GuestRequestersTest < ActiveSupport::TestCase
  setup do
    Chats.register_messager(Visitor)
    @lucia = create_agent(name: "Lucía")
    @visitor = Visitor.create!
  end

  # --- The contract ---------------------------------------------------------------

  test "a second requester class is registered next to the configured one" do
    assert_equal "User", SupportDesk.config.requester_class
    assert SupportDesk.requester_class?(Visitor)
    assert_includes SupportDesk.requester_classes, Visitor
    assert_includes SupportDesk.requester_classes, User
    assert SupportDesk.config.validate_classes!, "a guest class changes nothing about boot validation"
  end

  test "a guest with no name, no address and no locale asks, is answered and reads the case" do
    ticket = @visitor.ask_support!("Do you ship to Portugal?", via: :chat)
    ticket.reply!("We do", by: @lucia)

    assert_equal @visitor, ticket.requester
    assert_predicate ticket.reload, :awaiting_requester?
    assert_equal [ ticket ], @visitor.support_tickets.to_a
    assert_predicate @visitor.unread_support_count, :positive?
    assert_not @visitor.awaiting_support_reply?
    assert_includes SupportDesk::Ticket.conversations_of(@visitor), ticket.conversation
  end

  test "every presenter names a nameless guest without raising" do
    ticket = @visitor.ask_support!("Hi", via: :chat)
    name = "Visitor #{@visitor.id}"

    assert_equal name, ticket.summary.requester_name
    assert_equal name, ticket.context_card.requester_name
    assert_includes ticket.summary.to_s, name
    assert_kind_of Hash, ticket.context_card.to_h
    assert_equal({}, @visitor.support_context)
    assert_equal "you", ticket.export[:messages].last[:from]
    assert_match(/Hi/, ticket.brief.to_text)
    assert_equal :requester, ticket.transcript.to_a.last.role
    assert_match(/#{ticket.reference}/, ticket.inspect)
  end

  test "the desk can write first to a guest" do
    ticket = @lucia.open_support_conversation_with!(@visitor, "We saw you were stuck on checkout")

    assert_predicate ticket, :opened_by_support?
    assert_equal @visitor, ticket.requester
    assert_equal @lucia, ticket.assignee
  end

  test "a guest's limits are their own" do
    with_support_config(max_open_tickets: 1) do
      @visitor.ask_support!("one")
      assert_raises(SupportDesk::TooManyOpenTickets) { @visitor.ask_support!("two", topic: :billing) }
      assert_nothing_raised { Visitor.create!.ask_support!("another visitor") }
    end
  end

  test "a user and a guest who share an id never share a case" do
    user = create_user(name: "Alice")
    visitor = Visitor.create!(id: user.id)

    ours = visitor.ask_support!("the visitor's")
    theirs = user.ask_support!("the user's")

    assert_not_equal ours, theirs
    assert_equal [ ours ], visitor.support_tickets.to_a
    assert_equal [ theirs ], user.support_tickets.to_a
    assert_empty SupportDesk::Ticket.conversations_of(user).where(id: ours.conversation_id)
  end

  test "the console finds a guest by GlobalID like any requester" do
    assert_includes SupportDesk.requester_classes, GlobalID::Locator.locate(@visitor.to_global_id).class
  end

  # --- No address, no mail ---------------------------------------------------------

  test "a guest with no address is never to be mailed, whatever the desk says" do
    ticket = @visitor.ask_support!("Hi", via: :chat)

    assert_nil ticket.requester_email
    %i[always when_away never].each do |mode|
      with_support_config(mirror_replies_by_email: mode) { assert_equal :never, ticket.mirror_replies_by_email }
    end
    with_support_config(mirror_replies_by_email: ->(_ticket) { flunk "nobody to mail: the desk is not even asked" }) do
      assert_equal :never, ticket.mirror_replies_by_email
    end
  end

  test "a guest who left an address gets the desk's rule" do
    @visitor.update!(email: "ana@example.com")
    ticket = @visitor.ask_support!("Hi", via: :chat)

    assert_equal "ana@example.com", ticket.requester_email
    assert_equal :when_away, ticket.mirror_replies_by_email
    with_support_config(mirror_replies_by_email: :always) { assert_equal :always, ticket.mirror_replies_by_email }
  end

  test "a requester class with no email column at all is never to be mailed" do
    ticket = @visitor.ask_support!("Hi")
    ticket.stub(:requester, Struct.new(:id).new(1)) do
      assert_nil ticket.requester_email
      assert_equal :never, ticket.mirror_replies_by_email
    end
  end

  # --- Deleting a guest --------------------------------------------------------------

  test "the default still refuses to delete a requester who has cases" do
    alice = create_user(name: "Alice")
    alice.ask_support!("hola")

    assert_not alice.destroy
    assert_predicate alice.errors[:base], :any?
    assert User.exists?(alice.id)
    assert_equal :restrict_with_error, User.support_desk_requester_options[:dependent]
  end

  test "dependent: :destroy erases a guest's cases, timelines and transcripts with them" do
    ticket = @visitor.ask_support!("Do you ship to Portugal?", via: :chat)
    ticket.reply!("We do", by: @lucia)
    ticket.note!("asked from the pricing page", by: @lucia)
    conversation_id = ticket.conversation_id
    other = create_user(name: "Alice").ask_support!("untouched")

    assert @visitor.destroy

    assert_not SupportDesk::Ticket.exists?(ticket.id)
    assert_empty SupportDesk::Event.where(ticket_id: ticket.id)
    assert_empty SupportDesk::Assignment.where(ticket_id: ticket.id)
    assert_empty SupportDesk::MessageRegistration.where(ticket_id: ticket.id)
    assert_not Chats::Conversation.exists?(conversation_id)
    assert_empty Chats::Message.where(conversation_id: conversation_id)
    assert SupportDesk::Ticket.exists?(other.id), "nobody else's case goes with them"
    assert_predicate other.conversation.messages, :any?
  end

  test "dependent: :destroy on a guest with no cases just deletes them" do
    assert @visitor.destroy
    assert_not Visitor.exists?(@visitor.id)
  end

  test "an unknown dependent: is a boot failure that names the choices" do
    error = assert_raises(SupportDesk::ConfigurationError) do
      Class.new(ApplicationRecord) do
        self.table_name = "visitors"
        has_support_tickets dependent: :nullify
      end
    end

    assert_match(/restrict_with_error.*restrict_with_exception.*destroy/, error.message)
    assert_match(/blank the row/, error.message)
  end

  test "dependent: :restrict_with_exception raises" do
    strict = Class.new(ApplicationRecord) do
      self.table_name = "visitors"
      def self.name = "Visitor"
      def self.polymorphic_name = "Visitor"
      acts_as_messager notifications: false
      has_support_tickets dependent: :restrict_with_exception
    end
    @visitor.ask_support!("hola")

    assert_raises(ActiveRecord::DeleteRestrictionError) { strict.find(@visitor.id).destroy }
  ensure
    Chats.reset!
    SupportDesk.requester_class_names.delete_if { |name| name.blank? }
  end

  test "keeping the cases and forgetting the person is the row itself, blanked, with if: saying no" do
    alice = create_user(name: "Alice", email: "alice@example.com")
    ticket = alice.ask_support!("hola")
    ticket.reply!("dime", by: @lucia)

    alice.update!(name: "Deleted user", email: nil, support_blocked: true)

    ticket.reload
    assert_predicate ticket, :requester_unavailable?
    assert_predicate ticket, :chat_locked?
    assert_equal :never, ticket.mirror_replies_by_email
    assert_equal %w[hola dime], ticket.conversation.messages.where(kind: "text").oldest_first.pluck(:body),
                 "the transcript is still the desk's record"
    assert_equal "you", ticket.export[:messages].first[:from]
    assert_raises(SupportDesk::Locked) { ticket.reply!("¿sigues ahí?", by: @lucia) }
    assert_nothing_raised { ticket.close!(by: @lucia) }
  end

  # --- A guest who signs up ------------------------------------------------------------

  test "a guest's cases become the user's, transcript and seat included" do
    ticket = @visitor.ask_support!("Do you ship to Portugal?", via: :chat)
    ticket.reply!("We do", by: @lucia)
    closed = @visitor.ask_support!("An older question", topic: :billing)
    closed.close!(by: @lucia)
    alice = create_user(name: "Alice")

    moved = nil
    events = capture_support_events(:requester_changed) do
      moved = @visitor.transfer_support_tickets_to!(alice)
    end

    assert_equal [ ticket, closed ].sort_by(&:id), moved.sort_by(&:id)
    assert_empty @visitor.support_tickets.reload
    assert_equal 2, alice.support_tickets.count
    assert_equal 2, events.size

    ticket.reload
    assert_equal alice, ticket.requester
    assert_equal alice, ticket.opened_by
    assert_predicate ticket, :opened_by_requester?
    assert_predicate ticket, :awaiting_requester?
    assert ticket.conversation.participant?(alice)
    assert_not ticket.conversation.participant?(@visitor)
    assert_equal alice, ticket.conversation.messages.where(kind: "text").first.sender
    assert_equal %w[you support], ticket.export[:messages].pluck(:from).values_at(0, -1)
    assert_includes SupportDesk::Ticket.conversations_of(alice), ticket.conversation
    assert_predicate closed.reload, :closed?

    event = ticket.events.find_by(kind: "requester_changed")
    assert_equal "Visitor:#{@visitor.id}", event.payload["from"]
    assert_equal SupportDesk.actor_key(alice), event.payload["to"]
    assert_empty ticket.events.requester_visible.where(kind: "requester_changed")
  end

  test "the case goes on as the user's: they write, it is theirs to the clocks" do
    ticket = @visitor.ask_support!("Hi", via: :chat)
    ticket.reply!("Hello", by: @lucia)
    alice = create_user(name: "Alice")
    @visitor.transfer_support_tickets_to!(alice)

    alice.message!(ticket.conversation, "It's me, with an account now")

    assert_awaiting_reply ticket
    assert_equal :in_app, ticket.requester_channel
  end

  test "a guest who can now be deleted takes nothing with them" do
    ticket = @visitor.ask_support!("Hi", via: :chat)
    alice = create_user(name: "Alice")
    @visitor.transfer_support_tickets_to!(alice)

    assert @visitor.reload.destroy
    assert SupportDesk::Ticket.exists?(ticket.id)
    assert_equal alice, ticket.reload.conversation.messages.where(kind: "text").first.sender
  end

  test "an open case about the same thing stays a case of its own" do
    alice = create_user(name: "Alice")
    theirs = alice.ask_support!("my own question")
    ours = @visitor.ask_support!("the visitor's question")

    @visitor.transfer_support_tickets_to!(alice)

    assert_equal [ theirs, ours ].map(&:id).sort, alice.support_tickets.not_closed.pluck(:id).sort
    assert_equal "transferred:#{ours.id}", ours.reload.cardinality_key
    assert_includes [ theirs, ours ], alice.ask_support!("and another thing"), "a new question reuses an open case"
    assert_equal 2, alice.support_tickets.count
  end

  test "giving a case to its own requester does nothing" do
    ticket = @visitor.ask_support!("Hi")

    assert_no_difference -> { ticket.events.count } do
      assert_equal ticket, ticket.change_requester!(to: @visitor, by: :system)
    end
  end

  test "a case can't be given to somebody who can't ask" do
    ticket = @visitor.ask_support!("Hi")
    blocked = create_user(name: "Blocked", support_blocked: true)

    assert_raises(SupportDesk::NotARequester) { ticket.change_requester!(to: blocked, by: :system) }
    assert_raises(SupportDesk::NotARequester) { ticket.change_requester!(to: Order.new, by: :system) }
    assert_equal @visitor, ticket.reload.requester
  end

  test "all of a guest's cases move, or none" do
    one = @visitor.ask_support!("one")
    two = @visitor.ask_support!("two", topic: :billing)
    alice = create_user(name: "Alice")
    # Alice is already in the second conversation: chats refuses that seat.
    two.conversation.participants.create!(messager: alice)

    assert_raises(SupportDesk::NotAllowed) { @visitor.transfer_support_tickets_to!(alice) }

    assert_equal @visitor, one.reload.requester
    assert_equal @visitor, two.reload.requester
    assert_empty alice.support_tickets
  end

  test "the assistant may not say whose case it is, and a transfer needs somebody to answer for it" do
    rose = configure_assistant!(:rose, autonomy: :reply)
    ticket = @visitor.ask_support!("Hi")
    alice = create_user(name: "Alice")

    assert_raises(SupportDesk::AssistantNotAllowed) { ticket.change_requester!(to: alice, by: rose) }
    assert_raises(SupportDesk::ActorMissing) { ticket.change_requester!(to: alice) }
    assert_raises(SupportDesk::NotAnAgent) { ticket.change_requester!(to: alice, by: alice) }
    assert_nothing_raised { ticket.change_requester!(to: alice, by: @lucia) }
    assert_equal alice, ticket.reload.requester
  end

  test "a case whose requester row is already gone can still be given to somebody" do
    ticket = @visitor.ask_support!("Hi", via: :chat)
    Visitor.where(id: @visitor.id).delete_all
    Chats::Participant.where(messager_type: "Visitor", messager_id: @visitor.id).delete_all
    alice = create_user(name: "Alice")

    ticket.reload.change_requester!(to: alice, by: :system)

    assert_equal alice, ticket.reload.requester
    assert ticket.conversation.participant?(alice)
    assert_equal alice, ticket.conversation.messages.where(kind: "text").first.sender
  end
end
