defmodule Algora.Bone.ImporterTest do
  use AlgoraWeb.ConnCase, async: false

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

  @fixtures "test/support/fixtures/bone"

  setup do
    Application.put_env(:algora, Algora.Bone,
      exports: ["#{@fixtures}/all.json"],
      maildir: "#{@fixtures}/maildir",
      projects: %{"7" => "Site web"}
    )

    on_exit(fn -> Application.delete_env(:algora, Algora.Bone) end)
  end

  defp bounty(title) do
    ticket = Repo.get_by!(Ticket, title: title)
    Repo.get_by(Bounty, ticket_id: ticket.id)
  end

  defp dump, do: for(schema <- [Ticket, Bounty, Message, Transaction], do: schema |> Repo.all() |> Enum.sort_by(& &1.id))

  test "the whole journey shows in Algora's own pages", %{conn: conn} do
    assert {:ok, 4, _mails} = Importer.run()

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
    {:ok, _, _} = Importer.run()
    ticket = Repo.get_by!(Ticket, title: "Corriger une faute")
    assert bounty("Corriger une faute") == nil

    {:ok, view, html} = live(conn, ticket.url)
    assert has_element?(view, "#no-quote", "Pas encore de devis")
    assert has_element?(view, "#task-state", "à préciser")
    assert html =~ "Corriger une faute"
    refute html =~ "$0"
    # A tag in a task is text, not HTML.
    Repo.update!(Ecto.Changeset.change(ticket, description: "Lire `/<a>` et /<projet>/x <script>alert(1)</script>"))
    {:ok, _view, html} = live(conn, ticket.url)
    assert html =~ "/&lt;projet&gt;/x"
    refute html =~ "<script>alert"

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

  test "a quote that comes later keeps the address" do
    task = %Contract{
      id: "t",
      message_id: "t@x",
      project: "9",
      title: "T",
      text: "",
      status: :open,
      state: "draft",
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
      series: [],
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
    assert {:ok, 4, _} = Importer.run()
    assert %{type: :individual} = Repo.get_by!(User, handle: "jarvis")
    config = Application.get_env(:algora, Algora.Bone)
    Application.put_env(:algora, Algora.Bone, Keyword.put(config, :projects, %{"7" => "Jarvis", "9" => "Agent 1"}))
    assert {:ok, 4, _} = Importer.run()
    assert %{type: :organization} = Repo.get_by!(User, handle: "jarvis")
    assert %{type: :organization} = Repo.get_by!(User, handle: "agent-1")
    assert %{type: :individual, display_name: "Jarvis"} = Repo.get_by!(User, handle: "jarvis-agent")
  end

  test "the state of a task is BONE's, and a closed one is no longer open" do
    report = &Map.merge(%{"type" => "request", "subject" => "[TODO 9] T", "message-id" => "<t@x>"}, &1)

    for {fields, state, ticket} <- [
          {%{}, "draft", :open},
          {%{"acked" => "j@x"}, "ready", :open},
          {%{"acked" => "j@x", "owned" => "j@x"}, "started", :open},
          {%{"acked" => "j@x", "closed" => "j@x", "close-reason" => "resolved"}, "done", :closed},
          {%{"closed" => "j@x", "close-reason" => "resolved"}, "done", :closed},
          {%{"closed" => "j@x", "close-reason" => "canceled"}, "canceled", :closed}
        ] do
      assert [%{state: ^state} = task] = Contract.from_reports([report.(fields)], %{})
      assert [%{state: ^ticket, provider_meta: %{"state" => ^state}}] = Importer.rows([task])[Ticket]
    end
  end

  test "importing twice changes nothing" do
    {:ok, _, _} = Importer.run()
    before = dump()
    {:ok, _, _} = Importer.run()
    assert dump() == before
  end

  test "what BONE no longer says goes away, what is not from BONE stays" do
    other = insert(:organization)
    {:ok, _, _} = Importer.run()
    Application.put_env(:algora, Algora.Bone, exports: [empty_export()], maildir: "#{@fixtures}/maildir")
    {:ok, 0, _} = Importer.run()
    assert Repo.all(Ticket) == []
    assert Repo.all(Transaction) == []
    assert Repo.reload(other)
  end

  test "an unreadable export leaves everything in place" do
    {:ok, _, _} = Importer.run()
    before = dump()
    Application.put_env(:algora, Algora.Bone, exports: ["nowhere.json"], maildir: "#{@fixtures}/maildir")
    assert {:error, :unreadable} = Importer.run()
    assert dump() == before
  end

  test "an agent over its quote loses points and still shows; one agent may hold both approaches" do
    approach = fn key, status, cost ->
      %{
        id: key,
        key: key,
        status: status,
        text: "",
        quote: Decimal.new(10),
        cost: cost,
        author: "agent-3",
        reason: nil,
        series: [],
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

  defp empty_export do
    path = Path.join(System.tmp_dir!(), "bone-empty-#{System.pid()}-#{System.unique_integer([:positive])}.json")
    File.write!(path, ~s({"reports": []}))
    on_exit(fn -> File.rm(path) end)
    path
  end
end
