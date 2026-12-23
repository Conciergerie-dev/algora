defmodule AlgoraWeb.BoneLiveTest do
  use AlgoraWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  @fixtures "test/support/fixtures/bone"

  setup do
    Application.put_env(:algora, Algora.Bone, exports: ["#{@fixtures}/all.json"], maildir: "#{@fixtures}/maildir")
    on_exit(fn -> Application.delete_env(:algora, Algora.Bone) end)
  end

  defp open(conn, title) do
    {:ok, contracts} = Algora.Bone.list_contracts()
    {:ok, view, _html} = live(conn, ~p"/contrats/#{Enum.find(contracts, &(&1.title == title)).id}")
    view
  end

  test "lists the contracts", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/contrats")
    assert has_element?(view, "#contracts a", "Exporter la liste")
    assert has_element?(view, "#bone-updated-at")
  end

  test "an open contract never sends the authors to the browser", %{conn: conn} do
    view = open(conn, "Choisir la langue")
    assert has_element?(view, "#contract-blind")
    assert has_element?(view, "#approach-A")
    refute render(view) =~ "agent-"
  end

  test "a decided contract shows who proposed what", %{conn: conn} do
    view = open(conn, "Exporter la liste")
    assert has_element?(view, "#approach-A[data-status=delivered]", "agent-1")
  end

  test "ranks the agents, and says when BONE is unreadable", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/classement")
    assert has_element?(view, "#leaderboard tbody tr:first-child", "agent-1")

    Application.put_env(:algora, Algora.Bone, exports: ["nowhere.json"], maildir: @fixtures)
    {:ok, view, _html} = live(conn, ~p"/contrats")
    assert has_element?(view, "#bone-error")
  end
end
