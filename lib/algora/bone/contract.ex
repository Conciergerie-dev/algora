defmodule Algora.Bone.Contract do
  @moduledoc """
  A task and the approaches proposed for it, read from BONE's export (pure).

  BONE is the only truth: an approach is a request titled `<task> · approche <key>`, related to its
  task. `!Approved.` keeps it, `!Canceled.` rejects it, `!Applied.` delivers it.
  Money lines: `Devis: 40` in an approach is its quote, `Cout: 31.20` next to `!Applied.` the real cost.
  A description is rewritten by a reply holding `Spec v<n>`: the highest number is the current one.
  """

  alias Algora.Bone.Mail

  defstruct [:id, :message_id, :project, :title, :text, :status, :state, :created_at, approaches: []]

  @tag ~r/\A\s*\[(?:TODO|BUG) ([^\]\s]+)\]\s*(.*)\z/su
  @spec_line ~r/^Spec v(\d{1,4})[ \t]*(?:\n|\z)/m
  @approach ~r/\A(.*\S)\s+·\s+approche\s+(\S+)\z/su

  @doc "Every task of an export, most recent first."
  def from_reports(reports, mails) do
    requests = for %{"type" => type} = r when type in ["request", "bug"] <- reports, item = item(r), do: item
    {approaches, tasks} = Enum.split_with(requests, & &1.key)
    by_task = Enum.group_by(approaches, & &1.task)
    replies = Enum.group_by(Map.values(mails), & &1.in_reply_to)

    tasks
    |> Enum.map(&contract(&1, by_task[&1.message_id] || [], mails, replies))
    |> Enum.sort_by(& &1.created_at, :desc)
  end

  @doc "Points of a delivered approach: its quote minus what it really cost; `nil` when either is unknown."
  def points(%{status: :delivered, quote: %Decimal{} = quote, cost: %Decimal{} = cost}), do: Decimal.sub(quote, cost)
  def points(_approach), do: nil

  defp item(%{"subject" => subject, "message-id" => message_id} = report) do
    with [_, project, title] <- Regex.run(@tag, subject) do
      {title, key} =
        case Regex.run(@approach, title) do
          [_, title, key] -> {title, String.upcase(key)}
          nil -> {title, nil}
        end

      %{
        message_id: Mail.normalize(message_id),
        project: project,
        title: title,
        key: key,
        task: key && task_of(report, project),
        status: status(report),
        state: state(report),
        deciders: [report["acked"], report["closed"]],
        series:
          for(
            %{"type" => "patch", "message-id" => id, "subject" => subject} <- report["related-to"] || [],
            do: {Mail.normalize(id), subject}
          ),
        created_at: report["date-raw"]
      }
    end
  end

  defp item(_report), do: nil

  defp task_of(report, project) do
    Enum.find_value(report["related-to"] || [], fn %{"subject" => subject, "message-id" => id} ->
      case Regex.run(@tag, subject) do
        [_, ^project, title] -> if !Regex.match?(@approach, title), do: Mail.normalize(id)
        _ -> nil
      end
    end)
  end

  defp status(%{"closed" => _, "close-reason" => "resolved", "acked" => _}), do: :delivered
  defp status(%{"closed" => _}), do: :rejected
  defp status(%{"acked" => _}), do: :chosen
  defp status(_report), do: :open

  # Where the task itself stands, approaches or not. Every field is absent when empty.
  defp state(%{"closed" => _, "close-reason" => "resolved"}), do: "done"
  defp state(%{"closed" => _}), do: "canceled"
  defp state(%{"owned" => _}), do: "started"
  defp state(%{"acked" => _}), do: "ready"
  defp state(_report), do: "draft"

  defp contract(task, approaches, mails, replies) do
    status = contract_status(task.status, Enum.map(approaches, & &1.status))

    %__MODULE__{
      id: id(task.message_id),
      message_id: task.message_id,
      project: task.project,
      title: task.title,
      text: current_text(mails[task.message_id], replies),
      status: status,
      state: task.state,
      created_at: task.created_at,
      approaches: approaches |> Enum.sort_by(& &1.key) |> Enum.map(&approach(&1, mails, replies))
    }
  end

  defp contract_status(task_status, statuses) do
    cond do
      task_status == :rejected -> :abandoned
      :delivered in statuses -> :delivered
      :chosen in statuses -> :chosen
      :open in statuses -> :open
      statuses == [] and task_status != :rejected -> :open
      true -> :abandoned
    end
  end

  defp approach(approach, mails, replies) do
    mail = mails[approach.message_id]

    %{
      id: id(approach.message_id),
      message_id: approach.message_id,
      key: approach.key,
      status: approach.status,
      text: current_text(mail, replies),
      quote: money(mail, "Devis"),
      cost: cost(approach, replies),
      author: (mail && mail.name) || "Auteur inconnu",
      reason: reason(approach, replies[approach.message_id] || []),
      series: Enum.map(approach.series, &elem(&1, 1)),
      created_at: approach.created_at
    }
  end

  # Written by whoever closed the approach, next to `!Applied.` on one of its series or on itself.
  defp cost(approach, replies) do
    [approach.message_id | Enum.map(approach.series, &elem(&1, 0))]
    |> Enum.flat_map(&(replies[&1] || []))
    |> Enum.find_value(&(&1.address in approach.deciders and &1.text =~ ~r/^!Applied\./m and money(&1, "Cout")))
    |> case do
      %Decimal{} = cost -> cost
      _ -> nil
    end
  end

  defp money(nil, _label), do: nil

  defp money(mail, label) do
    with [_, amount] <- Regex.run(~r/^#{label}: *(\d{1,7}(?:[.,]\d{1,4})?) *(?:\$|USD)?\s*$/m, mail.text) do
      amount |> String.replace(",", ".") |> Decimal.new()
    end
  end

  # Only the maintainer's own command counts: anyone else may write the same word, BONE ignores it.
  defp reason(approach, replies) do
    Enum.find_value(replies, fn mail ->
      with true <- mail.address in approach.deciders,
           [_, reason] <- Regex.run(~r/\A!(?:Approved|Canceled)\.\s*\n(.*)\z/su, mail.text),
           reason when reason != "" <- reason |> String.split(@spec_line) |> hd() |> String.trim() do
        reason
      else
        _ -> nil
      end
    end)
  end

  # Only Jarvis rewrites a description: anyone else may write the same words in the thread.
  defp current_text(mail, replies) do
    specs =
      for %{jarvis?: true, text: text} <- (mail && replies[mail.message_id]) || [],
          [line, number] <- [Regex.run(@spec_line, text)],
          do: {String.to_integer(number), text |> String.split(line, parts: 2) |> List.last()}

    case Enum.max_by(specs, &elem(&1, 0), fn -> nil end) do
      {_number, text} -> text(%{text: text})
      nil -> text(mail)
    end
  end

  # Command and quote lines are not part of what the agent proposes.
  defp text(nil), do: ""
  defp text(mail), do: mail.text |> String.replace(~r/^(?:!|Devis:).*$/m, "") |> String.trim()

  defp id(message_id), do: :sha256 |> :crypto.hash(message_id) |> Base.encode16(case: :lower) |> binary_part(0, 16)
end
