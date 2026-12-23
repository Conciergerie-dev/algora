defmodule Algora.Bone do
  @moduledoc """
  Read-only view of the tasks kept in BONE: `BONE_EXPORTS` (its `reports/all.json` files, separated
  by commas) and `BONE_MAILDIR` (the mails, for the texts, the authors and the reasons).
  Nothing here writes to BONE nor decides anything.
  """

  alias Algora.Bone.Contract
  alias Algora.Bone.Mail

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

  @doc "Changes when an export does."
  def stamp do
    for path <- Application.get_env(:algora, __MODULE__, [])[:exports] || [] do
      case File.stat(path, time: :posix) do
        {:ok, stat} -> {stat.mtime, stat.size}
        error -> error
      end
    end
  end

  @doc """
  Every task, then the mails read, to give back as `known` next time.
  An unreadable export is an error, never a partial list: a missing contract would look closed.
  """
  def list_contracts(known \\ %{}) do
    config = Application.get_env(:algora, __MODULE__, [])

    with [_ | _] = exports <- config[:exports] || [],
         {:ok, reports} <- read_exports(exports),
         {:ok, mails} <- read_mails(config[:maildir], known) do
      {:ok, Contract.from_reports(reports, Map.new(mails, fn {_file, mail} -> {mail.message_id, mail} end)), mails}
    else
      [] -> {:error, :not_configured}
      {:error, _reason} -> {:error, :unreadable}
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

  # A mail never changes: only the new files are read. The flags after `:` in a Maildir name do.
  defp read_mails(dir, known) do
    if is_binary(dir) and File.dir?(dir) do
      mails =
        for path <- Path.wildcard(Path.join(dir, "{new,cur}/*")), reduce: %{} do
          acc ->
            file = path |> Path.basename() |> String.split(":") |> hd()

            case known[file] || read_mail(path) do
              nil -> acc
              mail -> Map.put(acc, file, mail)
            end
        end

      {:ok, mails}
    else
      {:error, :maildir}
    end
  end

  # The text of a patch is useless here and would fill the memory.
  defp read_mail(path) do
    case File.read(path) do
      {:ok, raw} ->
        mail = Mail.parse(raw)
        if String.contains?(mail.text, "diff --git a/"), do: %{mail | text: ""}, else: mail

      _ ->
        nil
    end
  end
end
