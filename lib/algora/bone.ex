defmodule Algora.Bone do
  @moduledoc """
  The tasks kept in BONE, as Jarvis sends them: one document, which replaces the one before.
  Nothing here writes to BONE nor decides anything.
  """

  import Ecto.Query

  alias Algora.Bone.Contract
  alias Algora.Bone.Importer
  alias Algora.Repo

  @doc "`BONE_ONLY=true`: only the pages fed by BONE are open, without GitHub nor Stripe."
  def only?, do: Application.get_env(:algora, :bone_only, false)

  @doc "The one address that may sign in and choose (`BONE_CHOOSER`). Nobody when it is not set."
  def chooser?(%{email: email}), do: chooser?(email)

  def chooser?(email) when is_binary(email) do
    chooser = Application.get_env(:algora, __MODULE__, [])[:chooser] || ""
    chooser != "" and String.downcase(String.trim(email)) == String.downcase(chooser)
  end

  def chooser?(_), do: false

  @doc "Points can be negative: the leaderboards show those agents too."
  def lowest_points, do: Money.new!(:USD, -1_000_000)

  @doc """
  Takes the state sent by Jarvis: `sent_at`, `projects` (id => name) and `tasks`. A document that is
  empty, invalid, or older than the last one changes nothing.
  """
  def receive_state(%{"sent_at" => sent_at, "projects" => names} = document) when is_binary(sent_at) and is_map(names) do
    with {:ok, at, _} <- DateTime.from_iso8601(sent_at),
         {:ok, contracts} <- Contract.from_state(document) do
      names = for {id, name} <- names, is_binary(name), into: %{}, do: {id, name}

      Repo.transaction(
        fn ->
          if !newer?(%{at | microsecond: {elem(at.microsecond, 0), 6}}), do: Repo.rollback(:stale)
          Importer.write(contracts, names)
          length(contracts)
        end,
        timeout: 60_000
      )
    else
      _ -> {:error, :invalid}
    end
  end

  def receive_state(_document), do: {:error, :invalid}

  # The row is locked until the end: two documents at once are taken one after the other.
  defp newer?(at) do
    replace = from(r in "bone_receipts", where: r.sent_at < ^at, update: [set: [sent_at: ^at]])

    {count, _} =
      Repo.insert_all("bone_receipts", [%{id: "last", sent_at: at}], on_conflict: replace, conflict_target: :id)

    count == 1
  end

  @doc "When Jarvis sent what is shown, in Paris time; `nil` before the first time."
  def sent_at do
    at = Repo.one(from r in "bone_receipts", where: r.id == "last", select: type(r.sent_at, :utc_datetime_usec))
    at && DateTime.shift_zone!(at, "Europe/Paris")
  end
end
