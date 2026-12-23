defmodule Algora.Bone.Choice do
  @moduledoc """
  The approach picked on a bounty page, kept until Jarvis writes it in BONE. BONE decides: once it
  holds a choice for the task, this one no longer counts.
  """
  use Algora.Schema

  alias Algora.Repo
  alias Algora.Workspace.Ticket

  typed_schema "bone_choices" do
    field :task_message_id, :string
    field :approach_message_id, :string
    field :reason, :string, default: ""

    timestamps()
  end

  @doc "The approaches still to choose from; none once BONE holds a choice."
  def approaches(%Ticket{provider: "bone", provider_meta: %{"approaches" => approaches}}), do: approaches
  def approaches(_ticket), do: []

  @doc "The choice waiting to be sent."
  def get(ticket) do
    if approaches(ticket) != [], do: Repo.get_by(__MODULE__, task_message_id: ticket.provider_id)
  end

  @doc "Every choice BONE does not hold yet, oldest first, for Jarvis to write there."
  def pending do
    from(c in __MODULE__,
      join: t in Ticket,
      on: t.provider_id == c.task_message_id and t.provider == "bone",
      order_by: c.updated_at,
      select: {c, t}
    )
    |> Repo.all()
    |> Enum.filter(fn {choice, ticket} -> key(ticket, choice) != nil end)
    |> Enum.map(fn {choice, _ticket} -> choice end)
  end

  @doc "The ticket is read again: BONE may have changed since the page was opened."
  def save(ticket_id, approach_id, reason) do
    ticket = Repo.get(Ticket, ticket_id)

    if Enum.any?(approaches(ticket), &(&1["id"] == approach_id)) do
      %__MODULE__{}
      |> change(task_message_id: ticket.provider_id, approach_message_id: approach_id, reason: clean(reason))
      |> validate_length(:reason, max: 2000)
      |> generate_id()
      |> Repo.insert(
        on_conflict: {:replace, [:approach_message_id, :reason, :updated_at]},
        conflict_target: :task_message_id,
        returning: true
      )
    else
      {:error, :closed}
    end
  end

  # The reason goes into a mail that BONE reads: a line starting with `!` would be a command.
  defp clean(reason), do: reason |> String.replace(~r/\R/u, "\n") |> String.replace(~r/^[ \t]*!+/m, "") |> String.trim()

  def key(ticket, choice) do
    Enum.find_value(approaches(ticket), &(&1["id"] == choice.approach_message_id and &1["key"]))
  end
end
