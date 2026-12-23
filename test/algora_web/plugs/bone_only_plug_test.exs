defmodule AlgoraWeb.Plugs.BoneOnlyPlugTest do
  use AlgoraWeb.ConnCase, async: false

  setup do
    Application.put_env(:algora, :bone_only, true)
    on_exit(fn -> Application.put_env(:algora, :bone_only, false) end)
  end

  test "serves the BONE pages", %{conn: conn} do
    for path <- ["/", "/contrats", "/classement", "/health"], do: assert(get(conn, path).status == 200)
  end

  test "closes everything else, webhooks and unknown routes included", %{conn: conn} do
    for path <- ~w(/auth/login /auth/signup /hire /bounties /leaderboard /preview /acme /acme/home /callbacks/github/oauth
                   /set_context/personal /og/x /api/shields/acme/bounties /contrats/a/b /asset/x /storage/x) do
      assert get(conn, path).status == 404, path
    end

    for path <- ~w(/ /contrats /webhooks/github /webhooks/stripe /api/store_session) do
      assert post(conn, path, %{}).status == 404, path
    end
  end

  test "changes nothing when it is off", %{conn: conn} do
    Application.put_env(:algora, :bone_only, false)
    assert get(conn, "/auth/login").status == 200
  end
end
