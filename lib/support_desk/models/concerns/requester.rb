# frozen_string_literal: true

module SupportDesk
  # Included by `has_support_tickets`. The whole requester side of the gem:
  #
  #   alice.ask_support!("El viaje no aparece verificado", about: ride)
  #   alice.support_tickets.open.about(ride)
  #   alice.support_requester?
  #   alice.support_desk
  #   alice.awaiting_support_reply?
  #   alice.unread_support_count
  #
  #   class User < ApplicationRecord
  #     has_support_tickets
  #
  #     def support_context = { "Plan" => plan.name, "Viajes" => rides.count }
  #   end
  module Requester
    extend ActiveSupport::Concern

    # What `has_support_tickets dependent:` takes. A case is the desk's
    # record of work done — who answered, how fast, what was said — so the
    # default refuses to delete somebody who has any. `:destroy` is erasure,
    # for a guest class whose rows are pruned: the cases, their timelines and
    # their conversations go with the record.
    DEPENDENT_MODES = %i[restrict_with_error restrict_with_exception destroy].freeze

    included do
      dependent = instance_variable_get(:@support_tickets_dependent) || :restrict_with_error

      class_attribute :support_desk_requester_options,
                      instance_writer: false,
                      default: { desk: :default, as: nil, if: nil, dependent: :restrict_with_error }.freeze

      # `:destroy` is ours rather than the association's: a case takes its
      # conversation with it, which `Ticket#destroy` alone does not.
      has_many :support_tickets,
               class_name: "SupportDesk::Ticket",
               as: :requester,
               inverse_of: :requester,
               dependent: (dependent unless dependent == :destroy)

      before_destroy :destroy_support_tickets!, prepend: true if dependent == :destroy
    end

    class_methods do
      def support_desk_key = support_desk_requester_options[:desk]
    end

    # Whether this record may ask for help — or be written to — right now:
    # the `if:` condition from `has_support_tickets`, honoured. A closed
    # account answers false and can do neither, while its history stays
    # readable (see Ticket#chat_locked?).
    def support_requester?
      SupportDesk.eligible?(self, self.class.support_desk_requester_options[:if])
    end

    # The desk this requester writes to (`has_support_tickets desk:`), as a
    # record. Raises ConfigurationError naming the fix when that desk isn't
    # configured — its tickets would otherwise silently land on the default
    # desk.
    def support_desk
      key = self.class.support_desk_key
      SupportDesk.desk(key) ||
        raise(SupportDesk::ConfigurationError,
              "#{self.class} writes to desk #{key.inspect}, which isn't configured — " \
              "its tickets would silently land on the default desk")
    end

    # Open a ticket and say the first thing. Returns the SupportDesk::Ticket
    # — the existing open one when this requester already has a ticket about
    # the same record (or, for free-form tickets, the same topic).
    #
    #   alice.ask_support!("No me han pagado", about: withdrawal)
    #   alice.ask_support!("¿Cómo borro mi cuenta?", topic: :account)
    #
    # Raises NotARequester, NotSupportable, UnknownTopic, NotAllowed,
    # RateLimited, TooManyOpenTickets.
    def ask_support!(message, about: nil, topic: nil, files: [], via: :in_app)
      SupportDesk::Ticket.open!(
        requester: self,
        message: message,
        about: about,
        topic: topic,
        files: files,
        via: via,
        desk: support_desk,
        requester_role: self.class.support_desk_requester_options[:as]
      )
    end

    # Key/value pairs about the PERSON, the way `Supportable#support_context`
    # is key/value pairs about the thing they are asking about: their plan,
    # how long they have been here, whatever your agents always look up
    # anyway. Rendered in the console's context card, and included in
    # `Ticket#brief`.
    #
    # Empty by default, and it stays empty until you fill it — everything
    # in here is read by whoever answers the case, and by whatever model a
    # harness hands the brief to. Put what an agent needs to help; leave out
    # what they don't.
    def support_context = {}

    # Give every case this record has to +other+: the guest who signed up,
    # the visitor who turned out to be a customer you already know.
    #
    #   visitor.transfer_support_tickets_to!(user)
    #
    # Each case goes through `Ticket#change_requester!` — its seat in the
    # conversation, what they wrote, and one `requester_changed` event — in
    # one transaction: all of them move, or none. Open cases stay open and
    # closed ones closed; nothing is merged into a case +other+ already has.
    # `by:` is who is doing it (`:system` unless you say). Returns the cases.
    def transfer_support_tickets_to!(other, by: :system)
      moved = SupportDesk::Ticket.transaction do
        support_tickets.oldest_first.to_a.each { |ticket| ticket.change_requester!(to: other, by: by) }
      end
      support_tickets.reset
      moved
    end

    # True when any of this requester's open tickets is waiting on the desk
    # — on the current owner's desks, like everything a requester sees.
    def awaiting_support_reply?
      support_tickets.on_current_desks.not_closed.awaiting_reply.exists?
    end

    # Unread messages across every support conversation this requester has,
    # counted against the chats read horizon — the number for a nav badge
    # and the launcher's. Counted through the cases they can open
    # (Ticket.conversations_of: their seat still there, the same scope the
    # case page and chats' lookup use), so the badge never counts a case that
    # would 404.
    def unread_support_count
      conversation_ids = SupportDesk::Ticket.conversations_of(self).reorder(nil).distinct.pluck(:id)
      return 0 if conversation_ids.empty?

      Chats::Conversation.unread_counts_for(self, conversation_ids).values.sum
    end

    private

    # `has_support_tickets dependent: :destroy`: every case this record
    # has, with its timeline, its assignments, its proposals — and the
    # conversation behind it, which is the part that holds what they said.
    def destroy_support_tickets!
      support_tickets.find_each do |ticket|
        conversation = ticket.conversation
        ticket.destroy!
        conversation&.destroy!
      end
    end
  end
end
