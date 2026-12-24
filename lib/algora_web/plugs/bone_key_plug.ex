defmodule AlgoraWeb.Plugs.BoneKeyPlug do
  @moduledoc """
  The addresses of Jarvis, outside the sign-in proxy: `Authorization: Bearer <BONE_TOKEN>`, checked
  before the body is read. 404 while no key of 32 characters or more is set.
  """
  @behaviour Plug

  import Plug.Conn

  def init(opts), do: opts

  def call(conn, _opts) do
    case Application.get_env(:algora, Algora.Bone, [])[:token] do
      <<_::binary-size(32), _::binary>> = token -> if allowed?(conn, token), do: conn, else: refuse(conn, 401)
      _not_set -> refuse(conn, 404)
    end
  end

  # Hashes have the same length: the comparison tells nothing about the token.
  defp allowed?(conn, token) do
    case get_req_header(conn, "authorization") do
      ["Bearer " <> given] -> Plug.Crypto.secure_compare(:crypto.hash(:sha256, given), :crypto.hash(:sha256, token))
      _ -> false
    end
  end

  defp refuse(conn, status),
    do: conn |> send_resp(status, if(status == 401, do: "Unauthorized", else: "Not found")) |> halt()
end
