defmodule Algora.Bone.ImporterTest do
  use AlgoraWeb.ConnCase, async: false

  import Algora.BoneFixtures
  import Algora.Factory
  import Phoenix.LiveViewTest

  alias Algora.Accounts
  alias Algora.Accounts.User
  alias Algora.Bone.Contract
  alias Algora.Bone.Importer
  alias Algora.Bounties.Bounty
  alias Algora.Bounties.Claim
  alias Algora.Chat.Message
  alias Algora.Payments.Transaction
  alias Algora.Repo
  alias Algora.Workspace.Ticket

  defp bounty(title) do
    ticket = Repo.get_by!(Ticket, title: title)
    Repo.get_by(Bounty, ticket_id: ticket.id)
  end

  defp dump, do: for(schema <- [Ticket, Bounty, Message, Transaction], do: schema |> Repo.all() |> Enum.sort_by(& &1.id))

  test "the whole journey shows in Algora's own pages", %{conn: conn} do
    assert {:ok, 4} = send_state()

    {:ok, _view, html} = live(conn, "/projects")
    assert html =~ "Site web"

    {:ok, _view, html} = live(conn, "/projet-9/home")
    assert html =~ "Choisir la langue"

    # Nothing chosen: the lowest quote; chosen: its own quote, even when it is the highest.
    assert Money.equal?(bounty("Choisir la langue").amount, Money.new!(:USD, "9"))
    assert %{status: :open, amount: amount} = bounty("Prévenir quand un import échoue")
    assert Money.equal?(amount, Money.new!(:USD, "18"))
    assert bounty("Corriger une faute") == nil

    delivered = bounty("Exporter la liste")
    assert delivered.status == :paid
    {:ok, _view, html} = live(conn, "/site-web/bounties/#{delivered.id}")

    for text <- [
          "$40",
          "agent-1",
          "agent-2",
          "Approche B écartée",
          "Limité à la page affichée.",
          "coût réel 31.20 $ · 8.80 points"
        ],
        do: assert(html =~ text, text)

    refute html =~ "github.com/site-web"

    for path <- ["/leaderboard", "/site-web/leaderboard"] do
      {:ok, _view, html} = live(conn, path)
      assert html =~ "$8.80", path
    end

    for path <- ["/bounties", "/site-web/home", "/site-web/bounties", "/site-web/team", "/agent-1/profile"] do
      assert {:ok, _view, _html} = live(conn, path)
    end
  end

  test "a task without a quote has its page, at the address it keeps, and weighs nothing", %{conn: conn} do
    {:ok, _} = send_state()
    ticket = Repo.get_by!(Ticket, title: "Corriger une faute")
    assert bounty("Corriger une faute") == nil

    {:ok, view, html} = live(conn, ticket.url)
    assert has_element?(view, "#no-quote", "Pas encore de devis")
    assert has_element?(view, "#task-state", "à préciser")
    assert has_element?(view, "#task-series", "séries v1, v2")
    assert has_element?(view, "#no-approach", "pour l'instant")
    assert html =~ "Corriger une faute"
    refute html =~ "$0"
    # A tag in a task is text, not HTML.
    Repo.update!(Ecto.Changeset.change(ticket, description: "Lire `/<a>` et /<projet>/x <script>alert(1)</script>"))
    {:ok, _view, html} = live(conn, ticket.url)
    assert html =~ "/&lt;projet&gt;/x"
    refute html =~ "<script>alert"

    Repo.update!(Ecto.Changeset.change(ticket, state: :closed))
    {:ok, closed, _html} = live(conn, ticket.url)
    assert has_element?(closed, "#no-approach", "Aucune approche chiffrée pour cette tâche")
    refute has_element?(closed, "#no-approach", "pour l'instant")

    # Nothing to do on it, even with a forged event.
    render_hook(view, "reward", %{})
    render_hook(view, "choose", %{"choice" => %{"approach" => "x"}})

    for path <- ["/bounties", "/projet-9/bounties", "/projet-9/home"] do
      {:ok, _view, html} = live(conn, path)
      refute html =~ "Corriger une faute", path
    end

    # Another project's address, or an unknown task.
    "/projet-9/" <> rest = ticket.url
    assert_raise Ecto.NoResultsError, fn -> live(conn, "/site-web/" <> rest) end
    assert_raise Ecto.NoResultsError, fn -> live(conn, "/projet-9/bounties/bone-bounty-0000000000000000") end
  end

  test "a published task links to its release page, with or without a quote; others do not", %{conn: conn} do
    with_url = fn url -> %{"tasks" => Enum.map(state()["tasks"], &Map.put(&1, "release_url", url))} end
    pages = for title <- ["Corriger une faute", "Exporter la liste"], do: fn -> Repo.get_by!(Ticket, title: title).url end

    {:ok, _} = send_state(with_url.("https://releases.example.org/torrents/ab12"))

    for url <- pages do
      {:ok, view, _html} = live(conn, url.())
      assert has_element?(view, ~s(#release-link[href="https://releases.example.org/torrents/ab12"]))
    end

    # Missing or wrong: no link, and the rest of the state still goes through.
    for wrong <- [nil, "", "http://x.org/a", "javascript:alert(1)", "https://", "https://x y", 12] do
      assert {:ok, 4} = send_state(with_url.(wrong))

      for url <- pages do
        {:ok, view, _html} = live(conn, url.())
        refute has_element?(view, "#release-link"), inspect(wrong)
      end
    end
  end

  test "a quote that comes later keeps the address" do
    task = %Contract{
      id: "t",
      message_id: "t@x",
      project: "9",
      title: "T",
      text: "",
      status: :open,
      state: "DRAFT",
      created_at: "2026-12-22T08:00:00Z",
      approaches: []
    }

    approach = %{
      id: "a",
      message_id: "a@x",
      key: "A",
      status: :open,
      text: "",
      quote: Decimal.new(10),
      cost: nil,
      author: "agent-1",
      reason: nil,
      created_at: "2026-12-22T09:00:00Z"
    }

    before = Importer.rows([task])
    quoted = Importer.rows([%{task | approaches: [approach]}])
    assert before[Bounty] == nil
    assert [%{url: url}] = before[Ticket]
    assert [%{url: ^url}] = quoted[Ticket]
    assert [%{id: id}] = quoted[Bounty]
    assert url == "/projet-9/bounties/#{id}"
  end

  test "a project named as an agent keeps its address, and the import goes through" do
    # The agents hold these addresses until the projects get their names.
    assert {:ok, 4} = send_state()
    assert %{type: :individual} = Repo.get_by!(User, handle: "jarvis")
    assert {:ok, 4} = send_state(%{"projects" => %{"7" => "Jarvis", "9" => "Agent 1"}})
    assert %{type: :organization} = Repo.get_by!(User, handle: "jarvis")
    assert %{type: :organization} = Repo.get_by!(User, handle: "agent-1")
    assert %{type: :individual, display_name: "Jarvis"} = Repo.get_by!(User, handle: "jarvis-agent")
  end

  test "the state of a task is the one Jarvis gives, and a closed one is no longer open" do
    for {state, ticket} <- [
          {"REFINING", :open},
          {"WAITING", :open},
          {"IN_REVIEW", :open},
          {"DONE", :closed},
          {"CANCELED", :closed}
        ] do
      item = %{"message_id" => "t@x", "project" => "9", "title" => "T", "created_at" => "2026-12-22T08:00:00Z"}
      assert {:ok, [task]} = Contract.from_state(%{"tasks" => [Map.put(item, "state", state)]})
      assert [%{state: ^ticket, provider_meta: %{"state" => ^state}}] = Importer.rows([task])[Ticket]
    end
  end

  test "importing twice changes nothing" do
    {:ok, _} = send_state()
    before = dump()
    {:ok, _} = send_state()
    assert dump() == before
  end

  test "what Jarvis no longer sends goes away, what is not from it stays" do
    other = insert(:organization)
    {:ok, _} = send_state()
    {:ok, 1} = send_state(%{"tasks" => Enum.filter(state()["tasks"], &(&1["title"] == "Corriger une faute"))})
    assert [%{title: "Corriger une faute"}] = Repo.all(Ticket)
    assert Repo.all(Transaction) == []
    assert Repo.reload(other)
  end

  test "an agent over its quote loses points and still shows; one agent may hold both approaches" do
    approach = fn key, status, cost ->
      %{
        id: key,
        message_id: key,
        key: key,
        status: status,
        text: "",
        quote: Decimal.new(10),
        cost: cost,
        author: "agent-3",
        reason: nil,
        created_at: "2026-12-22T08:00:00Z"
      }
    end

    task = %Contract{
      id: "t",
      message_id: "t@x",
      project: "9",
      title: "T",
      text: "",
      status: :delivered,
      created_at: "2026-12-22T08:00:00Z",
      approaches: [approach.("A", :rejected, nil), approach.("B", :delivered, Decimal.new("12.5"))]
    }

    rows = Importer.rows([task])
    assert [%{status: :active}] = rows[Algora.Bounties.Attempt]

    for schema <- [User, Ticket, Bounty], do: Repo.insert_all(schema, rows[schema])
    Repo.insert_all(Claim, rows[Claim])
    Repo.insert_all(Transaction, rows[Transaction])

    assert [%{name: "agent-3", total_earned: total}] = Accounts.list_developers(earnings_gt: Algora.Bone.lowest_points())
    assert Money.equal?(total, Money.new!(:USD, "-2.5"))
  end
end
