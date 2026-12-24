defmodule AlgoraWeb.Plugs.BoneOnlyPlug do
  @moduledoc """
  With `BONE_ONLY=true`, answers 404 to everything but the pages fed by BONE. An allowlist, so
  that a route added upstream stays closed.
  """
  @behaviour Plug

  import Plug.Conn

  def init(opts), do: opts

  def call(conn, _opts) do
    cond do
      not Algora.Bone.only?() -> conn
      conn.method == "GET" and conn.path_info == [] -> conn |> Phoenix.Controller.redirect(to: "/projects") |> halt()
      allowed?(conn) -> conn
      true -> conn |> send_resp(404, "Not found") |> halt()
    end
  end

  defp allowed?(%{method: method, path_info: path}) when method in ["GET", "HEAD"], do: page?(path)
  defp allowed?(%{method: "PUT", path_info: ["bone", "state"]}), do: true
  defp allowed?(_conn), do: false

  # The mailbox where dev keeps the login code. Compiled out of a release.
  if Application.compile_env(:algora, :dev_routes) do
    defp page?(["dev", "mailbox" | _]), do: true
  end

  defp page?(["auth", action]), do: action in ~w(login logout)
  defp page?(["callbacks", "email", "oauth"]), do: true
  defp page?(["bone", "choices"]), do: true
  defp page?(["bone", "mail" | _]), do: true
  defp page?([page]), do: page in ~w(projects bounties leaderboard health)
  defp page?([_org, page]), do: page in ~w(home bounties leaderboard team profile)
  defp page?([_org, "bounties", "bone-bounty-" <> _]), do: true
  defp page?(_path), do: false
end
