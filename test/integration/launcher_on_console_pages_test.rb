# frozen_string_literal: true

require "test_helper"

# One layout for the app and for the console is the ordinary host, and the
# launcher lives in that layout. On a console page the view also carries the
# console's own `support_desk_record` (the desk being worked, no arguments),
# which shadowed the engine helper of the same name (a desk by key) that the
# launcher read its desk through: every console page with a launcher raised
# "wrong number of arguments (given 1, expected 0)". No browser needed.
class LauncherOnConsolePagesTest < ActionDispatch::IntegrationTest
  setup do
    @lucia = create_agent(name: "Lucía")
    SupportDesk.desk
  end

  test "the launcher renders on a console page for the signed-in agent" do
    login_as @lucia
    cookies[:launcher] = "standalone"

    without_exception_handling { get "/admin/support/new" }

    assert_response :success
    assert_select "summary.chats-tray__launcher"
    assert_no_missing_translations
  end

  test "and inside the dock, on the queue" do
    login_as @lucia
    cookies[:launcher] = "dock"

    without_exception_handling { get "/admin/support" }

    assert_response :success
    assert_select "summary.chats-tray__launcher"
  end

  test "the launcher renders for a signed-out visitor and for a signed-in requester" do
    cookies[:launcher] = "standalone"
    without_exception_handling { get "/" }
    assert_response :success

    login_as create_user(name: "Alice")
    without_exception_handling { get "/messages/support" }
    assert_response :success
    assert_select "summary.chats-tray__launcher"
  end

  test "the console's own support_desk_record is still the desk being worked" do
    login_as @lucia
    without_exception_handling { get "/admin/support/new" }

    assert_response :success
    assert_equal SupportDesk.desk, controller.send(:support_desk_record)
  end
end
