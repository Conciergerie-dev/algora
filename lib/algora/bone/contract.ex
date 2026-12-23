defmodule Algora.Bone.Contract do
  @moduledoc """
  A task and the approaches competing for it, read from BONE's export (pure).

  BONE is the only truth: an approach is a request titled `<task> · approche <key>`, related to its
  task. `!Approved.` keeps it, `!Canceled.` rejects it, `!Applied.` on its series delivers it.
  """

  alias Algora.Bone.Mail

  defstruct [:id, :project, :title, :text, :status, :created_at, approaches: []]

  @tag ~r/\A\s*\[(?:TODO|BUG) ([^\]\s]+)\]\s*(.*)\z/su
  @approach ~r/\A(.*\S)\s+·\s+approche\s+(\S+)\z/su

  @doc "Contracts of an export, most recent first. A task with fewer than two approaches is not a contest."
  def from_reports(reports, mails) do
    requests = for %{"type" => type} = r when type in ["request", "bug"] <- reports, item = item(r), do: item
    {approaches, tasks} = Enum.split_with(requests, & &1.key)
    by_task = Enum.group_by(approaches, & &1.task)
    replies = Enum.group_by(Map.values(mails), & &1.in_reply_to)

    tasks
    |> Enum.flat_map(fn task ->
      case by_task[task.message_id] do
        [_, _ | _] = competing -> [contract(task, competing, mails, replies)]
        _ -> []
      end
    end)
    |> Enum.sort_by(& &1.created_at, :desc)
  end

  @doc "Contests played, won and delivered by author. Open contests stay out: their authors are secret."
  def leaderboard(contracts) do
    contracts
    |> Enum.filter(&(&1.status in [:chosen, :delivered]))
    |> Enum.flat_map(& &1.approaches)
    |> Enum.group_by(& &1.author)
    |> Enum.map(fn {author, approaches} ->
      %{
        author: author,
        played: length(approaches),
        won: Enum.count(approaches, &(&1.status in [:chosen, :delivered])),
        delivered: Enum.count(approaches, &(&1.status == :delivered))
      }
    end)
    |> Enum.sort_by(&{-&1.delivered, -&1.won, &1.played, &1.author})
  end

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
        deciders: [report["acked"], report["closed"]],
        series: for(%{"subject" => subject} <- report["resolved-by"] || [], do: subject),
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

  defp contract(task, approaches, mails, replies) do
    status = contract_status(task.status, Enum.map(approaches, & &1.status))

    %__MODULE__{
      id: id(task.message_id),
      project: task.project,
      title: task.title,
      text: text(mails[task.message_id]),
      status: status,
      created_at: task.created_at,
      approaches: approaches |> Enum.sort_by(& &1.key) |> Enum.map(&approach(&1, status, mails, replies))
    }
  end

  defp contract_status(task_status, statuses) do
    cond do
      task_status == :rejected -> :abandoned
      :delivered in statuses -> :delivered
      :chosen in statuses -> :chosen
      :open in statuses -> :open
      true -> :abandoned
    end
  end

  # The author is dropped while the choice is open, so that no page can reveal it.
  defp approach(approach, contract_status, mails, replies) do
    mail = mails[approach.message_id]

    %{
      key: approach.key,
      status: approach.status,
      text: text(mail),
      author: if(contract_status != :open, do: (mail && mail.name) || "Auteur inconnu"),
      reason: reason(approach, replies[approach.message_id] || []),
      series: approach.series
    }
  end

  # Only the maintainer's own command counts: anyone else may write the same word, BONE ignores it.
  defp reason(approach, replies) do
    Enum.find_value(replies, fn mail ->
      with true <- mail.address in approach.deciders,
           [_, reason] <- Regex.run(~r/\A!(?:Approved|Canceled)\.\s*\n(.*)\z/su, mail.text),
           reason when reason != "" <- String.trim(reason) do
        reason
      else
        _ -> nil
      end
    end)
  end

  # BONE command lines are not part of what the agent proposes.
  defp text(nil), do: ""
  defp text(mail), do: mail.text |> String.replace(~r/^!.*$/m, "") |> String.trim()

  defp id(message_id), do: :sha256 |> :crypto.hash(message_id) |> Base.encode16(case: :lower) |> binary_part(0, 16)
end
