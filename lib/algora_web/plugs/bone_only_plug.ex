defmodule AlgoraWeb.Plugs.BoneOnlyPlug do
  @moduledoc """
  With `BONE_ONLY=true`, answers 404 to everything but the pages read from BONE. An allowlist, so
  that a route added upstream stays closed.
  """
  @behaviour Plug

  import Plug.Conn

  def init(opts), do: opts

  def call(conn, _opts) do
    if Algora.Bone.only?() and not allowed?(conn), do: conn |> send_resp(404, "Not found") |> halt(), else: conn
  end

  defp allowed?(%{method: method, path_info: path}) when method in ["GET", "HEAD"], do: page?(path)
  defp allowed?(_conn), do: false

  defp page?([]), do: true
  defp page?(["contrats"]), do: true
  defp page?(["contrats", _id]), do: true
  defp page?(["classement"]), do: true
  defp page?(["health"]), do: true
  defp page?(_path), do: false
end
