defmodule Algora.Bone.ImporterTest do
  use AlgoraWeb.ConnCase, async: false

  import Algora.Factory
  import Phoenix.LiveViewTest

  alias Algora.Accounts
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

    for schema <- [Algora.Accounts.User, Ticket, Bounty], do: Repo.insert_all(schema, rows[schema])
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
