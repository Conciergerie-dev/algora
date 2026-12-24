defmodule AlgoraWeb.BoneController do
  @moduledoc """
  What Jarvis calls: it sends the state of its tasks, and reads the choices made here that it has not
  written yet (ids and reasons, no task text). And where a line of BONE leads: the page of its task.
  """
  use AlgoraWeb, :controller

  alias Algora.Bone
  alias Algora.Bone.Choice
  alias Algora.Bone.Importer

  def receive_state(conn, document) do
    case Bone.receive_state(document) do
      {:ok, count} -> json(conn, %{tasks: count})
      {:error, :stale} -> conn |> put_status(409) |> json(%{error: "stale"})
      {:error, :invalid} -> conn |> put_status(422) |> json(%{error: "invalid"})
    end
  end

  def choices(conn, _params) do
    conn |> put_resp_header("cache-control", "no-store") |> json(%{choices: Enum.map(Choice.pending(), &view/1)})
  end

  # A Message-ID may hold a `/`: the rest of the path is one id.
  def mail(conn, %{"id" => id}) do
    case id |> Enum.join("/") |> Importer.url_of_mail() do
      nil -> conn |> put_status(404) |> text("Mail inconnu")
      url -> redirect(conn, to: url)
    end
  end

  defp view(choice) do
    %{
      task: choice.task_message_id,
      approach: choice.approach_message_id,
      reason: choice.reason,
      chosen_at: choice.updated_at
    }
  end
end
