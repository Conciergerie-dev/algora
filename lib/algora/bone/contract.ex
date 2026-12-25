defmodule Algora.Bone.Contract do
  @moduledoc """
  A task and the approaches proposed for it, read from the state sent by Jarvis (pure).

  Jarvis holds the tasks and decides their states; nothing is worked out here. An approach is chosen
  once it is ready to be done, delivered when done, rejected when canceled.
  """

  defstruct [
    :id,
    :message_id,
    :project,
    :title,
    :text,
    :status,
    :state,
    :created_at,
    :release_url,
    approaches: [],
    series: []
  ]

  @states ~w(DRAFT REFINING TODO WAITING IN_PROGRESS IN_REVIEW DONE CANCELED)
  # Column of `tickets.title`.
  @title_max 250

  @doc "Every task of the document, most recent first. One wrong task refuses them all."
  def from_state(%{"tasks" => [_ | _] = tasks}) do
    contracts = Enum.map(tasks, &contract/1)

    if Enum.any?(contracts, &(&1 == :error)) or duplicates?(contracts),
      do: {:error, :invalid},
      else: {:ok, Enum.sort_by(contracts, & &1.created_at, :desc)}
  end

  # An empty list would erase every page: a Jarvis that found nothing is a failure, not a state.
  def from_state(_document), do: {:error, :invalid}

  @doc "Points of a delivered approach: its quote minus what it really cost; `nil` when either is unknown."
  def points(%{status: :delivered, quote: %Decimal{} = quote, cost: %Decimal{} = cost}), do: Decimal.sub(quote, cost)
  def points(_approach), do: nil

  defp contract(%{"project" => project, "title" => title} = task) when is_binary(project) and is_binary(title) do
    with {:ok, common} <- common(task),
         approaches when is_list(approaches) <- task["approaches"] || [],
         approaches = Enum.map(approaches, &approach/1),
         false <- Enum.any?(approaches, &(&1 == :error)),
         series when is_list(series) <- task["series"] || [] do
      struct!(
        __MODULE__,
        Map.merge(common, %{
          project: project,
          title: title |> clean() |> String.slice(0, @title_max),
          status: status(common.state, Enum.map(approaches, & &1.status)),
          release_url: https(task["release_url"]),
          approaches: Enum.sort_by(approaches, & &1.key),
          series:
            for(
              %{"message_id" => id, "version" => v} = one when is_binary(id) and is_integer(v) <- series,
              do: {v, normalize(id), for(mail <- List.wrap(one["mails"]), is_binary(mail), do: normalize(mail))}
            )
        })
      )
    else
      _ -> :error
    end
  end

  defp contract(_task), do: :error

  defp approach(%{"key" => key} = approach) when is_binary(key) do
    with {:ok, common} <- common(approach),
         {:ok, quote} <- money(approach["quote"]),
         {:ok, cost} <- money(approach["cost"]) do
      Map.merge(common, %{
        key: String.upcase(key),
        status: approach_status(common.state),
        quote: quote,
        cost: cost,
        author: text(approach["author"]) || "Auteur inconnu",
        reason: text(approach["reason"])
      })
    else
      _ -> :error
    end
  end

  defp approach(_approach), do: :error

  defp common(%{"message_id" => id, "state" => state, "created_at" => at} = item)
       when is_binary(id) and id != "" and state in @states and is_binary(at) do
    with {:ok, _, _} <- DateTime.from_iso8601(at) do
      id = normalize(id)
      {:ok, %{id: id(id), message_id: id, state: state, created_at: at, text: text(item["description"]) || ""}}
    end
  end

  defp common(_item), do: :error

  # A wrong address costs the link, never the whole state.
  defp https(url) when is_binary(url) do
    case URI.new(url) do
      {:ok, %URI{scheme: "https", host: host}} when is_binary(host) and host != "" -> url
      _ -> nil
    end
  end

  defp https(_url), do: nil

  defp duplicates?(contracts) do
    ids = Enum.flat_map(contracts, &[&1.id | Enum.map(&1.approaches, fn a -> a.id end)])
    length(ids) != length(Enum.uniq(ids))
  end

  defp status("CANCELED", _approaches), do: :abandoned

  defp status(_state, approaches) do
    cond do
      :delivered in approaches -> :delivered
      :chosen in approaches -> :chosen
      approaches == [] or :open in approaches -> :open
      true -> :abandoned
    end
  end

  defp approach_status("DONE"), do: :delivered
  defp approach_status("CANCELED"), do: :rejected
  defp approach_status(state) when state in ~w(DRAFT REFINING), do: :open
  defp approach_status(_state), do: :chosen

  defp money(nil), do: {:ok, nil}

  defp money(amount) when is_binary(amount) do
    case Decimal.parse(amount) do
      {%Decimal{coef: coef} = amount, ""} when is_integer(coef) -> {:ok, amount}
      _ -> :error
    end
  end

  defp money(_amount), do: :error

  defp text(text) when is_binary(text) do
    case text |> clean() |> String.trim() do
      "" -> nil
      text -> text
    end
  end

  defp text(_text), do: nil

  # PostgreSQL refuses this one byte in a text.
  defp clean(text), do: String.replace(text, <<0>>, "")

  @doc "A Message-ID as it is kept. The addresses of the pages come from it: never change it."
  def normalize(id), do: id |> String.trim() |> String.trim("<") |> String.trim(">") |> String.downcase()

  defp id(message_id), do: :sha256 |> :crypto.hash(message_id) |> Base.encode16(case: :lower) |> binary_part(0, 16)
end
