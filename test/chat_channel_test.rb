# frozen_string_literal: true

require "test_helper"

# A website chat is a channel of its own: a case can be opened through it,
# found by it and named by it, and each message says where it came from.
class ChatChannelTest < ActiveSupport::TestCase
  setup do
    @alice = create_user(name: "Alice")
  end

  test "a case opens through the chat channel and says so" do
    ticket = SupportDesk::Ticket.open!(requester: @alice, message: "Hi, is anybody there?", via: :chat)

    assert_equal :chat, ticket.opened_via
    assert_equal [ :chat ], ticket.channels
    assert_equal "chat", ticket.channels_summary
    assert_equal "chat", ticket.events.find_by(kind: "opened").payload["via"]
    assert_includes SupportDesk::Ticket.opened_via(:chat), ticket
    assert_equal [ "chat" ], ticket.export[:channels]
  end

  test "the first chat message is stamped, like any channel that is not the app" do
    ticket = SupportDesk::Ticket.open!(requester: @alice, message: "Hi", via: :chat)

    first = ticket.conversation.messages.where(kind: "text").first
    assert_equal "chat", first.metadata.dig("support_desk", "via")
  end

  test "ask_support! takes it too" do
    assert_equal :chat, @alice.ask_support!("Hi", via: :chat).opened_via
  end

  test "the channel has a name in every locale the gem ships" do
    %i[en es].each do |locale|
      I18n.with_locale(locale) do
        assert_equal "chat", I18n.t("support_desk.channels.chat")
      end
    end
  end

  test "in_app is still the default, and still the first channel" do
    assert_equal :in_app, SupportDesk::Ticket::CHANNELS.first
    assert_equal :in_app, @alice.ask_support!("Hola").opened_via
  end

  test "an unknown channel is still refused" do
    assert_raises(ActiveRecord::RecordInvalid) do
      SupportDesk::Ticket.open!(requester: @alice, message: "Hi", via: :carrier_pigeon)
    end
  end

  # --- Where the requester is writing from ------------------------------------

  test "requester_channel is the channel the case opened through until they write" do
    ticket = SupportDesk::Ticket.open!(requester: @alice, via: :chat)

    assert_equal :chat, ticket.requester_channel
  end

  test "requester_channel follows the requester's latest message" do
    ticket = SupportDesk::Ticket.open!(requester: @alice, message: "Hi", via: :chat)
    assert_equal :chat, ticket.requester_channel

    travel 1.second do
      ticket.post_requester_message!("Answering from my inbox", via: :email, external_id: "<1@mail>")
    end
    assert_equal :email, ticket.requester_channel

    travel 2.seconds do
      ticket.post_requester_message!("Back in the app")
    end
    assert_equal :in_app, ticket.requester_channel, "a message with no stamp came in through the app"
  end

  test "requester_channel ignores what the desk wrote" do
    lucia = create_agent(name: "Lucía")
    ticket = SupportDesk::Ticket.open!(requester: @alice, message: "Hi", via: :chat)

    travel 1.second do
      ticket.post_agent_message!("Sent from the mailbox", by: lucia,
                                 metadata: { "support_desk" => { "via" => "email" } })
    end

    assert_equal :chat, ticket.requester_channel
  end
end
