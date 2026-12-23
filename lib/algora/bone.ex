defmodule Algora.Bone do
  @moduledoc """
  Read-only view of the tasks kept in BONE: `BONE_EXPORTS` (its `reports/all.json` files, separated
  by commas) and `BONE_MAILDIR` (the mails, for the texts, the authors and the reasons).
  Nothing here writes to BONE nor decides anything.
  """

  alias Algora.Bone.Contract
  alias Algora.Bone.Mail

  @doc "`BONE_ONLY=true`: only the BONE pages run, without database, GitHub nor Stripe."
  def only?, do: Application.get_env(:algora, :bone_only, false)

  @doc "When the oldest export was written, `nil` when one is missing."
  def updated_at do
    paths = Application.get_env(:algora, __MODULE__, [])[:exports] || []
    times = Enum.map(paths, &File.stat(&1, time: :posix))

    if times != [] and Enum.all?(times, &match?({:ok, _}, &1)) do
      times |> Enum.map(fn {:ok, stat} -> stat.mtime end) |> Enum.min() |> DateTime.from_unix!()
    end
  end

  @doc "An unreadable export is an error, never a partial list: a missing contract would look closed."
  def list_contracts do
    config = Application.get_env(:algora, __MODULE__, [])

    with [_ | _] = exports <- config[:exports] || [],
         {:ok, reports} <- read_exports(exports),
         {:ok, mails} <- read_mails(config[:maildir]) do
      {:ok, Contract.from_reports(reports, mails)}
    else
      [] -> {:error, :not_configured}
      {:error, _reason} -> {:error, :unreadable}
    end
  end

  def get_contract(id) do
    with {:ok, contracts} <- list_contracts() do
      case Enum.find(contracts, &(&1.id == id)) do
        nil -> {:error, :not_found}
        contract -> {:ok, contract}
      end
    end
  end

  defp read_exports(paths) do
    Enum.reduce_while(paths, {:ok, []}, fn path, {:ok, acc} ->
      with {:ok, json} <- File.read(path), {:ok, %{"reports" => reports}} when is_list(reports) <- Jason.decode(json) do
        {:cont, {:ok, acc ++ reports}}
      else
        _ -> {:halt, {:error, :export}}
      end
    end)
  end

  # shortcut: reads the whole mail copy on every page, index it once pages get slow.
  defp read_mails(dir) do
    if is_binary(dir) and File.dir?(dir) do
      mails =
        for path <- Path.wildcard(Path.join(dir, "{new,cur}/*")), {:ok, raw} <- [File.read(path)], into: %{} do
          mail = Mail.parse(raw)
          {mail.message_id, mail}
        end

      {:ok, mails}
    else
      {:error, :maildir}
    end
  end
end
