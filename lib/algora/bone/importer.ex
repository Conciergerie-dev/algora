defmodule Algora.Bone.Importer do
  @moduledoc """
  Writes BONE's tasks into Algora's own tables, in place of GitHub's webhooks: project -> organization,
  task -> ticket, best quote -> bounty, agent -> developer, approach -> attempt and chat message,
  series -> claim, points -> transaction. A task without a quote has no bounty, so no weight in the
  lists, the totals nor the points: `AlgoraWeb.BountyLive` shows its ticket at the same address.

  BONE stays the only truth: every id derives from it, so two servers build the same rows, and the
  database can be emptied at any time. Runs again when an export changes.
  """
  use GenServer

  import Ecto.Query

  alias Algora.Accounts.User
  alias Algora.Bone
  alias Algora.Bone.Contract
  alias Algora.Bounties.Attempt
  alias Algora.Bounties.Bounty
  alias Algora.Bounties.Claim
  alias Algora.Chat.Message
  alias Algora.Chat.Participant
  alias Algora.Chat.Thread
  alias Algora.Payments.Transaction
  alias Algora.Repo
  alias Algora.Workspace.Ticket

  require Logger

  @every 15_000
  @decider "Jarvis"

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts), do: {:ok, %{seen: nil, mails: %{}}, {:continue, :import}}

  @impl true
  def handle_continue(:import, state), do: {:noreply, pass(state)}

  @impl true
  def handle_info(:import, state), do: {:noreply, pass(state)}

  # Nothing of a mail in a crash report.
  @impl true
  def format_status(status), do: Map.replace(status, :state, :hidden)

  defp pass(state) do
    Process.send_after(self(), :import, @every)
    stamp = Bone.stamp()

    if stamp == state.seen do
      state
    else
      case run(state.mails) do
        {:ok, count, mails} ->
          Logger.info("BONE: #{count} tasks imported")
          %{state | seen: stamp, mails: mails}

        {:error, reason} ->
          Logger.warning("BONE: not imported (#{reason})")
          state
      end
    end
  rescue
    error ->
      Logger.error("BONE: import failed (#{inspect(error.__struct__)})")
      state
  end

  @doc "One pass, in one transaction: a reader never sees half an import."
  def run(mails \\ %{}) do
    with {:ok, contracts, mails} <- Bone.list_contracts(mails),
         {:ok, _} <- Repo.transaction(fn -> write(rows(contracts, names())) end, timeout: 60_000) do
      {:ok, length(contracts), mails}
    end
  end

  defp names, do: Application.get_env(:algora, Bone, [])[:projects] || %{}

  # Foreign keys: parents first.
  @order [User, Ticket, Bounty, Thread, Participant, Message, Attempt, Claim, Transaction]

  defp write(rows) do
    # A new project name may be an address held until now by an agent: all are given back first.
    Repo.update_all(from(u in ours(User), update: [set: [handle: u.id]]), [])

    # `Enum.chunk_every`: PostgreSQL allows 65,535 values per query.
    for schema <- @order, chunk <- Enum.chunk_every(rows[schema] || [], 500) do
      fields = chunk |> Enum.flat_map(&Map.keys/1) |> Enum.uniq()
      Repo.insert_all(schema, chunk, on_conflict: {:replace, fields -- [:id]}, conflict_target: :id)
    end

    # What BONE no longer says (a payment after a correction, a renamed author) goes away.
    for schema <- Enum.reverse(@order) do
      ids = Enum.map(rows[schema] || [], & &1.id)
      Repo.delete_all(stale(schema, ids))
    end
  end

  # Only rows of ours: the id prefix says so.
  defp stale(schema, ids), do: from(r in ours(schema), where: r.id not in ^ids)
  defp ours(schema), do: from(r in schema, where: like(r.id, "bone-%"))

  @doc "Rows by schema, from the tasks (pure)."
  def rows(contracts, names \\ %{}) do
    numbered =
      contracts
      |> Enum.sort_by(&{&1.created_at, &1.id})
      |> Enum.group_by(& &1.project)
      |> Enum.flat_map(fn {_project, tasks} -> Enum.with_index(tasks, 1) end)

    projects = contracts |> Enum.map(& &1.project) |> Enum.uniq() |> Enum.flat_map(&project(&1, names))
    authors = for c <- contracts, a <- c.approaches, uniq: true, do: a.author
    # Projects and people share one space of addresses: a project keeps its name.
    taken = for {User, org} <- projects, do: org.handle
    people = for name <- Enum.uniq([@decider | authors]), do: {User, person(name, taken)}

    (projects ++ people ++ Enum.flat_map(numbered, fn {task, number} -> task(task, number, names) end))
    |> Enum.uniq_by(fn {schema, row} -> {schema, row.id} end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  defp project(project, names) do
    handle = handle(project, names)
    org = key("org", project)
    name = names[project] || "Projet #{project}"

    [
      {User,
       stamped(~U[2026-01-01 00:00:00.000000Z], %{
         id: org,
         type: :organization,
         provider: "bone",
         provider_id: "project:#{project}",
         handle: handle,
         display_name: name,
         avatar_url: avatar(name),
         featured: true,
         activated: true
       })}
    ]
  end

  defp person(name, taken) do
    slug = slug(name)

    stamped(~U[2026-01-01 00:00:00.000000Z], %{
      id: person_id(name),
      type: :individual,
      provider: "bone",
      provider_id: "person:#{slug}",
      handle: if(slug in taken, do: slug <> "-agent", else: slug),
      display_name: name,
      avatar_url: avatar(name)
    })
  end

  # Drawn here: no picture is asked from another site.
  defp avatar(name) do
    hue = :erlang.phash2(name, 360)
    letter = name |> String.first() |> String.upcase() |> Plug.HTML.html_escape()

    svg =
      ~s{<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64"><rect width="64" height="64" fill="hsl(#{hue},45%,35%)"/>} <>
        ~s{<text x="32" y="43" font-family="sans-serif" font-size="32" fill="#fff" text-anchor="middle">#{letter}</text></svg>}

    "data:image/svg+xml;base64," <> Base.encode64(svg)
  end

  defp task(task, number, names) do
    at = time(task.created_at)
    handle = handle(task.project, names)
    ids = %{org: key("org", task.project), ticket: key("ticket", task.id), bounty: key("bounty", task.id)}
    url = "/#{handle}/bounties/#{ids.bounty}"

    ticket =
      stamped(at, %{
        id: ids.ticket,
        provider: "bone",
        provider_id: task.message_id,
        provider_meta: Map.put(meta(task), "state", task.state),
        type: :issue,
        title: task.title,
        description: task.text,
        number: number,
        url: url,
        state: if(task.status in [:open, :chosen] and task.state not in ~w(done canceled), do: :open, else: :closed)
      })

    [{Ticket, ticket} | bounty(task, amount(task.approaches), ids, url, at)]
  end

  @doc "The ticket shown at a bounty's address while the task has no quote."
  def ticket_without_bounty("bone-bounty-" <> id, org) do
    ticket = Repo.get(Ticket, "bone-ticket-" <> id)
    if ticket && ticket.url == "/#{org.handle}/bounties/bone-bounty-#{id}", do: ticket
  end

  def ticket_without_bounty(_id, _org), do: nil

  # What the page needs to offer the choice, while BONE has none.
  defp meta(%{status: :open, approaches: [_, _ | _] = approaches}) do
    %{
      "approaches" =>
        for a <- approaches do
          %{
            "id" => a.message_id,
            "key" => a.key,
            "author" => a.author,
            "quote" => a.quote && to_string(a.quote),
            "text" => a.text
          }
        end
    }
  end

  defp meta(_task), do: %{}

  # The chosen quote, or the lowest one while nothing is chosen. No quote, no bounty.
  defp amount(approaches) do
    chosen = Enum.find(approaches, &(&1.status in [:chosen, :delivered]))
    quotes = for %{quote: %Decimal{} = q} <- if(chosen, do: [chosen], else: approaches), Decimal.gt?(q, 0), do: q
    Enum.min(quotes, Decimal, fn -> nil end)
  end

  defp bounty(_task, nil, _ids, _url, _at), do: []

  defp bounty(task, amount, ids, url, at) do
    thread = key("thread", task.id)
    # shortcut: the export has no date for a decision; the mail's own Date, when the hours matter.
    after_all = task.approaches |> Enum.map(&time(&1.created_at)) |> Enum.max(DateTime)

    [
      {Bounty,
       stamped(at, %{
         id: ids.bounty,
         ticket_id: ids.ticket,
         owner_id: ids.org,
         creator_id: ids.org,
         amount: usd(amount),
         status: %{open: :open, chosen: :open, delivered: :paid, abandoned: :cancelled}[task.status],
         number: 0,
         visibility: :public
       })},
      {Thread, stamped(at, %{id: thread, title: "Approches", bounty_id: ids.bounty})}
    ] ++
      (task.approaches
       |> Enum.sort_by(&(&1.status == :rejected))
       |> Enum.flat_map(&approach(&1, thread, ids, url, after_all)))
  end

  defp approach(a, thread, ids, url, after_all) do
    at = time(a.created_at)
    user = person_id(a.author)
    say = fn who, step, at, text -> message(thread, who, "#{a.id}-#{step}", DateTime.add(at, step), text) end

    [
      # Algora keeps one attempt per person and ticket: the one still standing comes first.
      {Attempt,
       stamped(at, %{
         id: key("attempt", ids.ticket <> user),
         ticket_id: ids.ticket,
         user_id: user,
         status: if(a.status == :rejected, do: :inactive, else: :active)
       })},
      {Participant, stamped(at, %{id: key("part", thread <> user), thread_id: thread, user_id: user, last_read_at: at})},
      say.(user, 0, at, "Approche #{a.key}#{if a.quote, do: " · devis #{a.quote} $"}\n\n#{a.text}")
    ] ++
      if(a.status == :open, do: [], else: [say.(person_id(@decider), 1, after_all, decision(a))]) ++
      if(a.status == :delivered, do: [say.(user, 2, after_all, delivered(a))], else: []) ++
      delivery(a, user, ids, url, at)
  end

  defp decision(a) do
    word = if a.status == :rejected, do: "écartée", else: "retenue"
    Enum.join(["Approche #{a.key} #{word}." | List.wrap(a.reason)], "\n\n")
  end

  defp delivered(a) do
    money = [a.cost && "coût réel #{a.cost} $", Contract.points(a) && "#{Contract.points(a)} points"]
    Enum.join([Enum.join(["Livrée" | Enum.filter(money, & &1)], " · ") | a.series], "\n")
  end

  defp delivery(%{status: :delivered} = a, user, ids, url, at) do
    claim = key("claim", a.id)

    [
      {Claim,
       stamped(at, %{
         id: claim,
         status: :approved,
         type: :pull_request,
         url: url,
         group_id: claim,
         target_id: ids.ticket,
         user_id: user
       })}
    ] ++ points(Contract.points(a), a, claim, user, ids, at)
  end

  defp delivery(_approach, _user, _ids, _url, _at), do: []

  # Quote or cost unknown: no points, rather than wrong ones.
  defp points(nil, _a, _claim, _user, _ids, _at), do: []

  defp points(points, a, claim, user, ids, at) do
    credit = key("credit", a.id)
    debit = key("debit", a.id)

    row = %{
      status: :succeeded,
      succeeded_at: at,
      gross_amount: usd(points),
      net_amount: usd(points),
      total_fee: usd(Decimal.new(0)),
      provider: "bone",
      group_id: claim,
      bounty_id: ids.bounty,
      claim_id: claim
    }

    [
      {Transaction,
       stamped(at, Map.merge(row, %{id: debit, type: :debit, user_id: ids.org, linked_transaction_id: credit}))},
      {Transaction,
       stamped(at, Map.merge(row, %{id: credit, type: :credit, user_id: user, linked_transaction_id: debit}))}
    ]
  end

  defp message(thread, sender, id, at, content),
    do: {Message, stamped(at, %{id: key("msg", id), thread_id: thread, sender_id: sender, content: String.trim(content)})}

  defp stamped(at, row), do: Map.merge(row, %{inserted_at: at, updated_at: at})
  defp usd(amount), do: Money.new!(:USD, amount)
  defp person_id(name), do: key("user", slug(name))

  defp key(kind, value),
    do: "bone-#{kind}-" <> (:sha256 |> :crypto.hash(value) |> Base.encode16(case: :lower) |> binary_part(0, 16))

  defp handle(project, names), do: slug(names[project] || "projet-#{project}")

  defp slug(name) do
    slug =
      name
      |> String.normalize(:nfd)
      |> String.replace(~r/\p{Mn}/u, "")
      |> String.downcase()
      |> String.replace(~r/[^a-z0-9]+/, "-")
      |> String.trim("-")

    if slug == "", do: "inconnu", else: slug
  end

  defp time(text) do
    case DateTime.from_iso8601(text || "") do
      {:ok, at, _} -> %{at | microsecond: {0, 6}}
      _ -> ~U[2026-01-01 00:00:00.000000Z]
    end
  end
end
