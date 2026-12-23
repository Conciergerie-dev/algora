defmodule AlgoraWeb.BoneChoicesController do
  @moduledoc """
  The choices BONE does not hold yet, read by Jarvis (`Authorization: Bearer <BONE_CHOICES_TOKEN>`),
  which writes them there. The only page outside the sign-in proxy: ids and reasons, no task text.
  """
  use AlgoraWeb, :controller

  alias Algora.Bone.Choice

  def index(conn, _params) do
    case Application.get_env(:algora, Algora.Bone, [])[:choices_token] do
      <<_::binary-size(32), _::binary>> = token ->
        if allowed?(conn, token) do
          conn |> put_resp_header("cache-control", "no-store") |> json(%{choices: Enum.map(Choice.pending(), &view/1)})
        else
          send_resp(conn, 401, "Unauthorized")
        end

      _not_set ->
        send_resp(conn, 404, "Not found")
    end
  end

  # Hashes have the same length: the comparison tells nothing about the token.
  defp allowed?(conn, token) do
    case get_req_header(conn, "authorization") do
      ["Bearer " <> given] -> Plug.Crypto.secure_compare(:crypto.hash(:sha256, given), :crypto.hash(:sha256, token))
      _ -> false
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
