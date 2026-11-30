# frozen_string_literal: true

# The dummy host's guest requester: a website visitor. Not
# `config.requester_class` (that is User, whom the engine's screens are for)
# and not somebody with an inbox, so chats neither notifies nor lets anybody
# block them. Their cases are erased with them — a visitor row is pruned,
# and what an anonymous person said goes when they do.
class Visitor < ApplicationRecord
  acts_as_messager notifications: false, blockable: false
  has_support_tickets dependent: :destroy

  # What the desk calls them: the name or the address they left, or nothing
  # (chats then falls back to "Visitor 42").
  def display_name = name.presence || email.presence
end
