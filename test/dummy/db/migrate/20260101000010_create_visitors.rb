# frozen_string_literal: true

# The dummy host's GUEST: somebody who asks for help without an account. A
# second requester class next to User, with nothing a User has to have — no
# name, and an address only if they left one.
class CreateVisitors < ActiveRecord::Migration[7.2]
  def change
    create_table :visitors do |t|
      t.string :name
      t.string :email
      t.string :locale
      t.timestamps
    end
  end
end
