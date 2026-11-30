# frozen_string_literal: true

require "test_helper"

# Replay, one owner at a time: a reader per customer pages through its own
# desks' rows, decided in the query. On real PostgreSQL, like the rest of the
# replay contract (see replay_test.rb for why none of it can run inside the
# suite's test transaction).
if ActiveRecord::Base.connection.adapter_name.match?(/\Apostg/i)
  class ReplayOwnerTest < ActiveSupport::TestCase
    self.use_transactional_tests = false

    setup do
      @acme = create_user(name: "Acme")
      @globex = create_user(name: "Globex")
      @alice = create_user(name: "Alice")
      @theirs = SupportDesk::Current.set(owner: @acme) { ticket_for(@alice, message: "Hola, Acme") }
      @others = SupportDesk::Current.set(owner: @globex) { ticket_for(@alice, message: "Hola, Globex") }
      @ownerless = ticket_for(@alice, message: "Hola")
    end

    teardown do
      tables = ActiveRecord::Base.connection.tables - %w[schema_migrations ar_internal_metadata]
      ActiveRecord::Base.connection.execute("TRUNCATE #{tables.map { |t| %("#{t}") }.join(", ")} CASCADE")
    end

    # As in replay_test.rb: the horizon is the server's, so poll until it
    # has passed our own rows.
    def replay_past(xid, **options)
      rows = []
      horizon = 0
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 20
      loop do
        horizon = SupportDesk::Events.replay(horizon: horizon, **options) { |row| rows << row }
        return [ rows, horizon ] if horizon > xid

        flunk "the horizon stayed at #{horizon}, below #{xid}, for 20s" if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
        sleep 0.05
      end
    end

    def newest_xid
      [ SupportDesk::Event.maximum(:xact_id), SupportDesk::MessageRegistration.maximum(:xact_id) ].compact.max
    end

    test "owner: reads that owner's desks only, from both tables" do
      rows, horizon = replay_past(newest_xid, owner: @acme)

      assert_equal [ @theirs.id ], rows.map(&:ticket_id).uniq
      assert_includes rows.map(&:class), SupportDesk::Event
      assert_includes rows.map(&:class), SupportDesk::MessageRegistration
      assert_operator horizon, :>, newest_xid, "the horizon is the same transaction id, whoever is reading"
    end

    test "owner: nil reads the ownerless desks, and saying nothing reads everybody's" do
      ownerless, = replay_past(newest_xid, owner: nil)
      everybody, = replay_past(newest_xid)

      assert_equal [ @ownerless.id ], ownerless.map(&:ticket_id).uniq
      assert_equal [ @theirs.id, @others.id, @ownerless.id ].sort, everybody.map(&:ticket_id).uniq.sort
    end

    test "a resumed range stays the owner's" do
      rows, = replay_past(newest_xid, owner: @globex, batch_size: 1)

      assert_operator rows.size, :>, 1
      assert_equal [ @others.id ], rows.map(&:ticket_id).uniq
      assert_equal rows.sort_by { |row| [ row.xact_id, row.position ] }, rows
    end
  end
else
  class ReplayOwnerTest < ActiveSupport::TestCase
    test "owner: is accepted and still says plainly that replay needs PostgreSQL" do
      error = assert_raises(SupportDesk::ConfigurationError) do
        SupportDesk::Events.replay(horizon: 0, owner: create_user) { nil }
      end
      assert_match(/PostgreSQL 13/, error.message)
    end
  end
end
